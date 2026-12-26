import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/presentation/documents_workspace.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/images/data/image_platform.dart';
import 'package:porta/features/images/data/image_store.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/pdf/pdf_arrange_screen.dart';
import 'package:porta/features/pdf/pdf_page_tools.dart';
import 'package:porta/features/pdf/pdf_pictures.dart';
import 'package:porta/features/pdf/pdf_tools_sheet.dart';

const _sample = 'test/fixtures/documents/sample.pdf';
const _protected = 'test/fixtures/documents/protected.pdf';
const _photo = 'test/fixtures/images/sample.jpg';

/// Stands in for Android's JPEG writer and keeps what it was given.
class _Pictures extends ImagePlatform {
  _Pictures() : super(android: true);

  final calls = <({Uint8List rgba, int width, int height, Uri source})>[];

  @override
  Future<Uint8List?> encodeJpeg(
    Uint8List rgba, {
    required int width,
    required int height,
    required Uri source,
  }) async {
    calls.add((rgba: rgba, width: width, height: height, source: source));
    return File(_photo).readAsBytesSync();
  }

  @override
  Future<String?> thumbnail(Uri reference, {int size = 320}) async => null;
}

LibraryFile _file(String path) => LibraryFile(
  File(path).absolute.uri,
  FileDetails(name: path.split('/').last, byteLength: 1000),
);

/// `1` or `2` for the sample's pages, `picture` for a page without text.
Future<List<String>> _contents(String path) async {
  final document = await PdfDocument.openFile(path);
  try {
    return [
      for (final page in document.pages)
        switch ((await page.loadText())?.fullText.trim() ?? '') {
          '' => 'picture',
          final text when text.contains('Orchid') => '2',
          _ => '1',
        },
    ];
  } finally {
    await document.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
  });

  late Directory directory;
  late String report;
  late String other;
  late _Pictures pictures;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('porta-arrange');
    report = '${directory.path}/report.pdf';
    other = '${directory.path}/other.pdf';
    File(_sample).copySync(report);
    File(_sample).copySync(other);
    File(_photo).copySync('${directory.path}/a.jpg');
    File(_photo).copySync('${directory.path}/b.jpg');
    pictures = _Pictures();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  group('pictures on pages', () {
    test('a page has the picture’s shape and fits on A4', () {
      final wide = picturePageSize(4000, 3000);
      expect(wide.width, closeTo(793.3, 0.1));
      expect(wide.height, closeTo(595, 0.1));
      final tall = picturePageSize(1000, 4000);
      expect(tall.height, closeTo(842, 0.1));
      expect(tall.width, closeTo(210.5, 0.1));
    });

    test('PDF pages and pictures go together in the order given', () async {
      PdfPictureChoice picture({int turns = 0}) => PdfPictureChoice(
        () async =>
            PdfPicture(File(_photo).readAsBytesSync(), width: 300, height: 200),
        quarterTurns: turns,
      );
      final bytes = await PdfPageTools.build([
        picture(),
        PdfPageChoice(report, 2),
        picture(turns: 1),
      ]);
      final result = File('${directory.path}/result.pdf')
        ..writeAsBytesSync(bytes);
      expect(await _contents(result.path), ['picture', '2', 'picture']);
      final document = await PdfDocument.openFile(result.path);
      addTearDown(document.dispose);
      expect(document.pages[0].width, closeTo(300, 0.5));
      expect(document.pages[0].height, closeTo(200, 0.5));
      expect(document.pages[2].rotation, PdfPageRotation.clockwise90);
      // The picture itself is on the page, not only an empty sheet.
      final drawn = (await document.pages[0].render(
        fullWidth: 96,
        fullHeight: 64,
        backgroundColor: 0xFFFFFFFF,
      ))!;
      expect(drawn.pixels.any((value) => value < 200), isTrue);
      drawn.dispose();
    });

    test('too many pictures are refused before any is read', () async {
      var read = 0;
      await expectLater(
        PdfPageTools.build([
          for (var i = 0; i <= PdfPageTools.maxPicturePages; i++)
            PdfPictureChoice(() async {
              read++;
              return PdfPicture(Uint8List(0), width: 1, height: 1);
            }),
        ]),
        throwsA(isA<PdfToolException>()),
      );
      expect(read, 0);
    });

    test('a picture is reduced, put on white and named to no source', () async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 1500, 1000),
        Paint()..color = const Color(0xFFFF0000),
      );
      final drawing = recorder.endRecording();
      final image = await drawing.toImage(3000, 1000);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      drawing.dispose();
      final path = '${directory.path}/half.png';
      File(path).writeAsBytesSync(png!.buffer.asUint8List());

      final page = await pictureForPdf(_file(path), pictures);
      final call = pictures.calls.single;
      expect((call.width, call.height), (2000, 667));
      expect(call.source.toString(), isEmpty);
      expect(call.rgba.sublist(0, 4), [255, 0, 0, 255]);
      expect(call.rgba.sublist(1990 * 4, 1990 * 4 + 4), [255, 255, 255, 255]);
      expect(page.width, closeTo(842, 0.1));
    });

    test('a damaged or missing picture is named in the reason', () async {
      final bad = File('${directory.path}/bad.jpg')..writeAsBytesSync([1, 2]);
      for (final path in [bad.path, '${directory.path}/bad.jpg.gone']) {
        await expectLater(
          pictureForPdf(_file(path), pictures),
          throwsA(
            isA<PdfToolException>().having(
              (e) => e.message,
              'message',
              contains('bad.jpg'),
            ),
          ),
        );
      }
      expect(pictures.calls, isEmpty);
    });
  });

  group('Arrange pages', () {
    late DocumentServices documents;
    late ImageServices images;

    Future<void> settle(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsWidgets);
    }

    Future<void> show(
      WidgetTester tester,
      Widget home, {
      Size size = const Size(412, 915),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      documents = DocumentServices.inMemory();
      images = ImageServices(store: ImageStore(), platform: pictures);
      await tester.runAsync(() async {
        final known = LocalLibrary();
        for (final name in ['report.pdf', 'other.pdf', 'a.jpg', 'b.jpg']) {
          await known.record(_file('${directory.path}/$name'));
        }
        await documents.library(library: known).reload();
        await images.library(library: known).reload();
      });
      await tester.pumpWidget(
        DocumentScope(
          services: documents,
          child: ImageScope(
            services: images,
            child: MaterialApp(home: home),
          ),
        ),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
      });
    }

    Widget opener({String? path}) => Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => openPdfArrange(
            context,
            reference: path == null ? null : Uri.file(path),
            name: path?.split('/').last,
          ),
          child: const Text('Open'),
        ),
      ),
    );

    Future<void> openReport(
      WidgetTester tester, {
      Size size = const Size(412, 915),
    }) async {
      await show(tester, opener(path: report), size: size);
      await tester.tap(find.text('Open'));
      await settle(tester, find.text('Page 2 · report.pdf'));
      await tester.pumpAndSettle();
    }

    Future<void> act(WidgetTester tester, int row, String action) async {
      await tester.tap(find.byTooltip('Options for page $row'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester, String expected) async {
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(tester, find.text('Saved as $expected'));
      expect(find.widgetWithText(SnackBarAction, 'Open'), findsWidgets);
    }

    bool saveEnabled(WidgetTester tester) =>
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
            .onPressed !=
        null;

    testWidgets('dragging a page saves the new order as a new file', (
      tester,
    ) async {
      final before = File(report).readAsBytesSync();
      await openReport(tester);
      expect(saveEnabled(tester), isFalse, reason: 'nothing changed yet');
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle).first),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 25));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      await save(tester, 'report (arranged).pdf');
      expect(
        await tester.runAsync(
          () => _contents('${directory.path}/report (arranged).pdf'),
        ),
        ['2', '1'],
      );
      expect(File(report).readAsBytesSync(), before);
    });

    testWidgets('move to a place, turn, remove and undo', (tester) async {
      await openReport(tester);
      await act(tester, 2, 'Move to…');
      await tester.enterText(find.byType(TextField), '9');
      await tester.tap(find.widgetWithText(FilledButton, 'Move'));
      await tester.pumpAndSettle();
      expect(find.text('Type a number from 1 to 2.'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);

      await act(tester, 2, 'Move to…');
      await tester.enterText(find.byType(TextField), '1');
      await tester.tap(find.widgetWithText(FilledButton, 'Move'));
      await tester.pumpAndSettle();
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Page 2 · report.pdf'), lessThan(top('Page 1 · report.pdf')));

      await act(tester, 1, 'Remove');
      expect(find.text('Page 2 · report.pdf'), findsNothing);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 · report.pdf'), findsOneWidget);

      await act(tester, 1, 'Rotate right');
      await save(tester, 'report (arranged).pdf');
      final path = '${directory.path}/report (arranged).pdf';
      expect(await tester.runAsync(() => _contents(path)), ['2', '1']);
      final document = (await tester.runAsync(
        () => PdfDocument.openFile(path),
      ))!;
      expect(document.pages[0].rotation, PdfPageRotation.clockwise90);
      expect(document.pages[1].rotation, PdfPageRotation.none);
      await tester.runAsync(document.dispose);
    });

    testWidgets('adds chosen pages of another PDF, and pictures as tapped', (
      tester,
    ) async {
      await openReport(tester);
      await tester.tap(find.text('Add from a PDF'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('other.pdf'));
      await settle(tester, find.text('Which pages?'));
      await tester.enterText(find.byType(TextField).last, '3');
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only 2 pages'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '2');
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 · other.pdf'), findsOneWidget);

      await tester.tap(find.text('Add pictures'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('b.jpg'));
      await tester.tap(find.bySemanticsLabel('a.jpg'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Add'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('b.jpg')).dy,
        lessThan(tester.getTopLeft(find.text('a.jpg')).dy),
      );
      await save(tester, 'report (arranged).pdf');
      expect(
        await tester.runAsync(
          () => _contents('${directory.path}/report (arranged).pdf'),
        ),
        ['1', '2', '2', 'picture', 'picture'],
      );
    });

    testWidgets('pictures alone become a new PDF beside the first one', (
      tester,
    ) async {
      await show(tester, opener());
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No pages yet'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
      await tester.tap(find.text('Add pictures'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('a.jpg'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Add'));
      await tester.pumpAndSettle();
      await save(tester, 'a.pdf');
      expect(
        await tester.runAsync(() => _contents('${directory.path}/a.pdf')),
        ['picture'],
      );
    });

    testWidgets('leaving with changes asks first', (tester) async {
      await openReport(tester);
      await act(tester, 1, 'Remove');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard your changes?'), findsOneWidget);
      await tester.tap(find.text('Keep arranging'));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 · report.pdf'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(
        directory.listSync().where((file) => file.path.endsWith('.pdf')),
        hasLength(2),
      );
    });

    testWidgets('a protected PDF says why it cannot be arranged', (
      tester,
    ) async {
      await show(tester, opener(path: File(_protected).absolute.path));
      await tester.tap(find.text('Open'));
      await settle(tester, find.textContaining('protected PDF'));
      expect(saveEnabled(tester), isFalse);
    });

    testWidgets('fits a phone on its side with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openReport(tester, size: const Size(915, 412));
      expect(tester.takeException(), isNull);
      expect(find.byType(ReorderableListView), findsOneWidget);
    });

    testWidgets('PDF tools opens it', (tester) async {
      await show(
        tester,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPdfTools(
                context,
                reference: Uri.file(report),
                name: 'report.pdf',
              ),
              child: const Text('Tools'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Tools'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arrange pages…'));
      await settle(tester, find.text('Page 1 · report.pdf'));
    });

    testWidgets('the Documents menu starts an empty one', (tester) async {
      await show(tester, DocumentsWorkspaceScreen(onOpen: (_) {}));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('New PDF…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No pages yet'), findsOneWidget);
    });
  });
}
