import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/documents/data/document_notes.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_printing.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/pdf/pdf_reader_screen.dart';
import 'package:porta/features/pdf/pdf_screen.dart';

import 'support/test_file_access.dart';

const _fixtures = 'test/fixtures/documents';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
  });

  test(
    'a real PDF signature takes precedence over extension and MIME',
    () async {
      final route = await routeFile(
        const SelectedFile(
          details: FileDetails(name: 'renamed.png', mimeType: 'image/png'),
          access: LocalFileAccess('$_fixtures/sample.pdf'),
        ),
      );
      expect(route, isA<PdfRoute>());
      expect(
        await routeFile(memorySelection('broken.pdf', 'not PDF'.codeUnits)),
        isA<MetadataRoute>().having(
          (route) => route.issue,
          'issue',
          FileIssue.invalidPdf,
        ),
      );
      expect(
        await routeFile(memorySelection('empty.pdf', [])),
        isA<MetadataRoute>().having(
          (route) => route.issue,
          'issue',
          FileIssue.empty,
        ),
      );
    },
  );

  test('PDFium renders real page pixels and extracts local text', () async {
    await pdfrxFlutterInitialize();
    final document = await PdfDocument.openFile('$_fixtures/sample.pdf');
    try {
      expect(document.pages, hasLength(2));
      final page = document.pages[1];
      expect(
        (await page.loadText())?.fullText,
        contains('Orchid search phrase'),
      );
      final raster = await page.render(
        width: 320,
        height: 420,
        fullWidth: 320,
        fullHeight: 420,
      );
      expect(raster, isNotNull);
      try {
        final pixels = raster!.pixels;
        var colored = 0;
        for (var index = 0; index < pixels.length; index += 4) {
          if (pixels[index] > pixels[index + 2] + 35) colored++;
        }
        expect(colored, greaterThan(100));
      } finally {
        raster?.dispose();
      }
    } finally {
      await document.dispose();
    }
  });

  test(
    'PDFium rejects corrupt bytes and requires the supplied password',
    () async {
      await pdfrxFlutterInitialize();
      await expectLater(
        PdfDocument.openFile('$_fixtures/corrupt.pdf'),
        throwsA(isA<PdfException>()),
      );
      await expectLater(
        PdfDocument.openFile('$_fixtures/protected.pdf'),
        throwsA(isA<PdfPasswordException>()),
      );
      final document = await PdfDocument.openFile(
        '$_fixtures/protected.pdf',
        passwordProvider: createSimplePasswordProvider('porta-test'),
      );
      try {
        expect(document.pages, hasLength(2));
        expect(document.permissions, isNotNull);
        expect(document.permissions!.permissions & 0x10, 0);
      } finally {
        await document.dispose();
      }
    },
  );

  testWidgets('PDF viewer navigates, searches, fits, and releases its lease', (
    tester,
  ) async {
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    // The first page opens below the top bar, not under it.
    final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
    final page = viewer.layout.pageLayouts.first;
    expect(
      viewer.documentToGlobal(page.topLeft)!.dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy),
    );
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 2'), findsOneWidget);
    for (final control in ['Fit to width', 'Fit to page', 'Zoom in']) {
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(control));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Search PDF'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Orchid');
    await _waitFor(tester, find.text('1 of 1'));
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    // The bottom bar makes room for the find field.
    expect(find.byTooltip('Page thumbnails'), findsNothing);
    // Back closes the search and keeps the document.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(PdfViewer), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('reading options tint the pages, switch direction and are kept', (
    tester,
  ) async {
    final services = DocumentServices.inMemory();
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      DocumentScope(
        services: services,
        child: MaterialApp(home: PdfScreen(file: _selected(access))),
      ),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    expect(
      tester
          .widget<PdfViewer>(find.byType(PdfViewer))
          .params
          .pageImageColorFilter,
      isNull,
    );
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Night'));
    await tester.pumpAndSettle();
    expect(services.store.pageTone, PageTone.night);
    await tester.tap(find.text('Horizontal'));
    await tester.pumpAndSettle();
    expect(services.store.pagesHorizontal, isTrue);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    // The viewer is still on the same page and now drawn through the filter.
    expect(find.text('Page 1 of 2'), findsOneWidget);
    final params = tester.widget<PdfViewer>(find.byType(PdfViewer)).params;
    expect(params.pageImageColorFilter, isNotNull);
    expect(
      params.layoutStrategy,
      isA<SequentialPagesLayout>().having(
        (layout) => layout.scrollDirection,
        'scrollDirection',
        Axis.horizontal,
      ),
    );
    expect(params.paging, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('PDF page-by-page paging is chosen and kept for PDFs', (
    tester,
  ) async {
    final services = DocumentServices.inMemory();
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      DocumentScope(
        services: services,
        child: MaterialApp(home: PdfScreen(file: _selected(access))),
      ),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    expect(
      tester.widget<PdfViewer>(find.byType(PdfViewer)).params.paging,
      isNull,
      reason: 'PDF starts continuous',
    );
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Page by page'));
    await tester.pumpAndSettle();
    expect(services.store.pagingFor('pdf'), PagingMode.page);
    expect(services.store.pagingFor('word'), PagingMode.page);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PdfViewer>(find.byType(PdfViewer)).params.paging,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets(
    'marks and notes are listed in Contents, can be added and removed',
    (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final services = DocumentServices.inMemory();
      await services.notes.add(_reference, [
        DocumentMark(
          kind: MarkKind.highlight,
          page: 2,
          rects: const [MarkRect(10, 20, 60, 10)],
          excerpt: 'Orchid search phrase',
        ),
      ]);
      final access = _LeaseAccess('$_fixtures/sample.pdf');
      await tester.pumpWidget(
        DocumentScope(
          services: services,
          child: MaterialApp(
            home: PdfScreen(file: _selectedWithReference(access)),
          ),
        ),
      );
      await _waitFor(tester, find.text('Page 1 of 2'));
      await tester.tap(find.byTooltip('Contents and bookmarks'));
      await tester.pumpAndSettle();
      expect(find.text('Highlights and notes'), findsOneWidget);
      expect(find.text('Orchid search phrase'), findsOneWidget);
      expect(find.text('Page 2 · Highlight'), findsOneWidget);

      // A page note is added from the same sheet.
      await tester.tap(find.text('Add a note to page 1'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Check the totals');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(services.notes.marksFor(_reference), hasLength(2));
      expect(services.notes.marksFor(_reference).last.note, 'Check the totals');
      expect(services.notes.marksFor(_reference).last.page, 1);

      // And a mark is removed again.
      await tester.tap(find.byTooltip('Contents and bookmarks'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove highlight'));
      await tester.pumpAndSettle();
      expect(services.notes.marksFor(_reference), hasLength(1));
      expect(services.notes.marksFor(_reference).single.kind, MarkKind.note);
      await tester.pumpWidget(const SizedBox());
      await _waitForRelease(tester, access);
    },
  );

  testWidgets('without a stored reference there is nothing to mark', (
    tester,
  ) async {
    final services = DocumentServices.inMemory();
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      DocumentScope(
        services: services,
        child: MaterialApp(home: PdfScreen(file: _selected(access))),
      ),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Contents and bookmarks'));
    await tester.pumpAndSettle();
    expect(find.text('Highlights and notes'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('reader view shows the text from the current page and resizes', (
    tester,
  ) async {
    final services = DocumentServices.inMemory();
    final document = (await tester.runAsync(
      () => PdfDocument.openFile('$_fixtures/sample.pdf'),
    ))!;
    addTearDown(() => document.dispose());
    await tester.pumpWidget(
      DocumentScope(
        services: services,
        child: MaterialApp(
          home: PdfReaderScreen(document: document, startPage: 2),
        ),
      ),
    );
    await _waitFor(tester, find.textContaining('Orchid search phrase'));
    expect(find.text('Page 2 of 2'), findsOneWidget);
    expect(find.text('Page 1 of 2'), findsNothing, reason: 'starts at page 2');
    final before = tester
        .widget<SelectableText>(find.byType(SelectableText).first)
        .style!
        .fontSize!;
    await tester.tap(find.byTooltip('Larger text'));
    await tester.pump();
    expect(services.store.readerScale, closeTo(1.2, 0.001));
    expect(
      tester
          .widget<SelectableText>(find.byType(SelectableText).first)
          .style!
          .fontSize!,
      closeTo(before * 1.2, 0.01),
    );
    await tester.tap(find.text('Show earlier pages (1–1)'));
    await _waitFor(tester, find.textContaining('First page'));
    expect(find.text('Page 1 of 2'), findsOneWidget);
  });

  testWidgets('the Reading options sheet opens the reader view', (
    tester,
  ) async {
    final services = DocumentServices.inMemory();
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      DocumentScope(
        services: services,
        child: MaterialApp(home: PdfScreen(file: _selected(access))),
      ),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reader view'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reader view'));
    await _waitFor(tester, find.byType(PdfReaderScreen));
    await _waitFor(tester, find.textContaining('First page'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('the progress slider moves through the pages on release', (
    tester,
  ) async {
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    expect(tester.widget<Slider>(find.byType(Slider)).value, 1);
    await tester.drag(find.byType(Slider), const Offset(600, 0));
    await tester.pumpAndSettle();
    await _waitFor(tester, find.text('Page 2 of 2'));
    expect(tester.widget<Slider>(find.byType(Slider)).value, 2);
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('selected pages are saved as a new PDF and the original stays', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('porta-pages'),
    ))!;
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/report.pdf';
    final before = (await tester.runAsync(() async {
      await File('$_fixtures/sample.pdf').copy(path);
      return File(path).readAsBytes();
    }))!;
    final access = _LeaseAccess(path);
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Page thumbnails'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    // Back ends the choosing and leaves the sheet open.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Pages (2)'), findsOneWidget);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Extract'),
          )
          .onPressed,
      isNull,
      reason: 'nothing chosen yet',
    );
    await tester.tap(
      find.descendant(of: find.byType(GridView), matching: find.text('2')),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Delete'))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.text('Extract'));
    final made = File('${directory.path}/test (page 2).pdf');
    for (var attempt = 0; attempt < 80 && !made.existsSync(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 35)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(made.existsSync(), isTrue);
    await _waitFor(tester, find.text('Saved as test (page 2).pdf'));
    expect(find.widgetWithText(SnackBarAction, 'Open'), findsOneWidget);
    expect(await tester.runAsync(() => File(path).readAsBytes()), before);
    final result = await tester.runAsync(() => PdfDocument.openFile(made.path));
    expect(result!.pages, hasLength(1));
    await tester.runAsync(result.dispose);
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('Delete and Rotate save copies with the right pages', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('porta-pages2'),
    ))!;
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/report.pdf';
    await tester.runAsync(() => File('$_fixtures/sample.pdf').copy(path));
    final access = _LeaseAccess(path);
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));

    Future<File> choose(String number, String action, String name) async {
      await tester.tap(find.byTooltip('Page thumbnails'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byType(GridView), matching: find.text(number)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      final made = File('${directory.path}/$name');
      for (var attempt = 0; attempt < 80 && !made.existsSync(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 35)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await _waitFor(tester, find.text('Saved as $name'));
      return made;
    }

    final deleted = await choose('1', 'Delete', 'test (without page 1).pdf');
    final rotated = await choose('2', 'Rotate', 'test (rotated page 2).pdf');
    final withoutFirst = (await tester.runAsync(
      () => PdfDocument.openFile(deleted.path),
    ))!;
    expect(withoutFirst.pages, hasLength(1));
    final text = await tester.runAsync(
      () => withoutFirst.pages.first.loadText(),
    );
    expect(text?.fullText, contains('Orchid search phrase'));
    await tester.runAsync(withoutFirst.dispose);
    final turned = (await tester.runAsync(
      () => PdfDocument.openFile(rotated.path),
    ))!;
    expect(turned.pages, hasLength(2));
    expect(turned.pages[0].rotation, PdfPageRotation.none);
    expect(turned.pages[1].rotation, PdfPageRotation.clockwise90);
    await tester.runAsync(turned.dispose);
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('the page actions fit large text on a narrow phone', (
    tester,
  ) async {
    // Page actions are offered for a file on disk, by its whole path.
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('porta-pages-large'),
    ))!;
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/report.pdf';
    await tester.runAsync(() => File('$_fixtures/sample.pdf').copy(path));
    final access = _LeaseAccess(path);
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Page thumbnails'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    // Shrunk only now: this is about the actions, not the reader behind.
    final overflowed = <String>[];
    final report = FlutterError.onError;
    FlutterError.onError = (details) =>
        details.toString().contains('pdf_reading_options.dart')
        ? overflowed.add(details.exceptionAsString())
        : report?.call(details);
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    FlutterError.onError = report;
    tester.takeException();
    expect(overflowed, isEmpty);
    for (final action in ['Delete', 'Rotate']) {
      final rect = tester.getRect(find.text(action));
      expect(rect.left >= 0 && rect.right <= 320, isTrue, reason: action);
    }
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('the pages grid shows every page and jumps to the one tapped', (
    tester,
  ) async {
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Page thumbnails'));
    await tester.pumpAndSettle();
    expect(find.text('Pages (2)'), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(GridView), matching: find.text('2')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pages (2)'), findsNothing);
    await _waitFor(tester, find.text('Page 2 of 2'));
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets(
    'protected PDF asks for a password and keeps text controls disabled',
    (tester) async {
      final access = _LeaseAccess('$_fixtures/protected.pdf');
      await tester.pumpWidget(
        MaterialApp(home: PdfScreen(file: _selected(access))),
      );
      await _waitFor(tester, find.text('Enter PDF password'));
      await tester.enterText(find.byType(TextField), 'porta-test');
      await tester.tap(find.text('Unlock'));
      await _waitFor(tester, find.text('Page 1 of 2'));
      expect(find.byTooltip('Search PDF'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _waitForRelease(tester, access);
    },
  );

  testWidgets('the bar is small, and a progress line stays without it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      DocumentScope(
        services: DocumentServices.inMemory(),
        child: MaterialApp(
          home: PdfScreen(file: _selectedWithReference(access)),
        ),
      ),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    // One row of actions under the line, not two.
    expect(
      tester.getCenter(find.byTooltip('Bookmark this page')).dy,
      tester.getCenter(find.byTooltip('Page thumbnails')).dy,
    );
    final top = tester.getTopLeft(find.byType(Slider)).dy;
    expect(800 - top, lessThanOrEqualTo(96));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets('corrupt PDF shows a useful failure and releases its lease', (
    tester,
  ) async {
    final access = _LeaseAccess('$_fixtures/corrupt.pdf');
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.textContaining('may be damaged'));
    await _waitForRelease(tester, access);
  });

  group('Print and PDF tools in the viewer', () {
    const channel = MethodChannel('porta/file_picker');
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      debugPrintAvailable = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'printFile' ? true : null;
          });
    });
    tearDown(() {
      debugPrintAvailable = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<_LeaseAccess> open(WidgetTester tester) async {
      // A real absolute path, so PORTA can save new files beside it.
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('porta-viewer-menu'),
      ))!;
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/menu.pdf';
      await tester.runAsync(() => File('$_fixtures/sample.pdf').copy(path));
      final access = _LeaseAccess(path);
      await tester.pumpWidget(
        DocumentScope(
          services: DocumentServices.inMemory(),
          child: MaterialApp(
            home: PdfScreen(file: _selectedWithReference(access)),
          ),
        ),
      );
      await _waitFor(tester, find.text('Page 1 of 2'));
      return access;
    }

    testWidgets('the menu prints the PDF through the system dialog', (
      tester,
    ) async {
      final access = await open(tester);
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Print'));
      await tester.pumpAndSettle();
      final call = calls.singleWhere((c) => c.method == 'printFile');
      final arguments = call.arguments as Map;
      expect(arguments['uri'], _reference.toString());
      expect(arguments['kind'], 'pdf');
      expect(arguments['name'], 'test.pdf');
      await tester.pumpWidget(const SizedBox());
      await _waitForRelease(tester, access);
    });

    testWidgets('the menu opens the PDF tools for a file PORTA can reach', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final access = await open(tester);
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PDF tools…'));
      await tester.pumpAndSettle();
      expect(
        find.text('PDF tools. Each one saves a new file.'),
        findsOneWidget,
      );
      for (final tool in [
        'Split…',
        'Make smaller…',
        'Save pages as pictures…',
        'Extract text',
      ]) {
        expect(find.widgetWithText(ListTile, tool), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
      await _waitForRelease(tester, access);
    });

    testWidgets('a picked document can be printed but not split or saved', (
      tester,
    ) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('porta-viewer-picked'),
      ))!;
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/picked.pdf';
      await tester.runAsync(() => File('$_fixtures/sample.pdf').copy(path));
      final picked = Uri.parse('content://documents/picked/1');
      await tester.pumpWidget(
        DocumentScope(
          services: DocumentServices.inMemory(),
          child: MaterialApp(
            home: PdfScreen(
              file: SelectedFile(
                details: const FileDetails(name: 'picked.pdf'),
                access: _PickedAccess(path),
                reference: picked,
              ),
            ),
          ),
        ),
      );
      await _waitFor(tester, find.text('Page 1 of 2'));
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      expect(find.text('Print'), findsOneWidget);
      expect(
        find.text('PDF tools…'),
        findsNothing,
        reason: 'PORTA cannot save new files beside a picked document',
      );
      await tester.tap(find.text('Print'));
      await tester.pumpAndSettle();
      final call = calls.singleWhere((c) => c.method == 'printFile');
      expect((call.arguments as Map)['uri'], picked.toString());
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets(
      'a PDF opened from the lists by its file address gets the tools',
      (tester) async {
        // On the phone the lists open files through the system, so the access is
        // not a plain local file; the file's own address is what shows that PORTA
        // can save beside it.
        final directory = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('porta-viewer-listed'),
        ))!;
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/listed.pdf';
        await tester.runAsync(() => File('$_fixtures/sample.pdf').copy(path));
        await tester.pumpWidget(
          DocumentScope(
            services: DocumentServices.inMemory(),
            child: MaterialApp(
              home: PdfScreen(
                file: SelectedFile(
                  details: const FileDetails(name: 'listed.pdf'),
                  access: _PickedAccess(path),
                  reference: Uri.file(path),
                ),
              ),
            ),
          ),
        );
        await _waitFor(tester, find.text('Page 1 of 2'));
        await tester.tap(find.byTooltip('More options'));
        await tester.pumpAndSettle();
        expect(find.text('PDF tools…'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 200));
      },
    );

    testWidgets('Print is not offered where the system cannot print', (
      tester,
    ) async {
      debugPrintAvailable = false;
      final access = await open(tester);
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      expect(find.text('Print'), findsNothing);
      expect(find.text('PDF tools…'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _waitForRelease(tester, access);
    });
  });
}

SelectedFile _selected(LocalFileAccess access) => SelectedFile(
  details: const FileDetails(name: 'test.pdf'),
  access: access,
);

final _reference = Uri.parse('file:///books/test.pdf');

SelectedFile _selectedWithReference(LocalFileAccess access) => SelectedFile(
  details: const FileDetails(name: 'test.pdf'),
  access: access,
  reference: _reference,
);

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 35)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(finder, findsOneWidget);
}

Future<void> _waitForRelease(WidgetTester tester, _LeaseAccess access) async {
  for (
    var attempt = 0;
    attempt < 80 && !access.released.isCompleted;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 35)),
    );
    await tester.pump();
  }
  expect(access.released.isCompleted, isTrue);
  // pdfrx checks for an unmounted viewer after its progressive-load delay.
  await tester.pump(const Duration(milliseconds: 120));
}

class _LeaseAccess extends LocalFileAccess {
  _LeaseAccess(super.path);

  final released = Completer<void>();

  @override
  Future<DocumentPathLease> openDocumentPath() async {
    final source = await super.openDocumentPath();
    return DocumentPathLease(
      source.path,
      release: () async => released.complete(),
    );
  }
}

/// A document the system picker handed over: readable by path, but not a plain
/// file PORTA may save beside.
class _PickedAccess implements FileAccess, DocumentPathAccess {
  _PickedAccess(String path) : _inner = LocalFileAccess(path);

  final LocalFileAccess _inner;

  @override
  Future<Uint8List> readPrefix(int length) => _inner.readPrefix(length);

  @override
  Future<Uint8List> readAll({required int maxBytes}) =>
      _inner.readAll(maxBytes: maxBytes);

  @override
  Future<DocumentPathLease> openDocumentPath() => _inner.openDocumentPath();
}
