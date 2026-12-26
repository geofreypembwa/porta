import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/convert/pdf_plan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/data/document_notes.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_file_actions.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_printing.dart';
import 'package:porta/features/files/file_sharing.dart';
import 'package:porta/features/library/local_library.dart';

DocumentItem _item(File file) => DocumentItem(
  reference: Uri.file(file.path),
  details: FileDetails(
    name: file.path.split('/').last,
    byteLength: file.lengthSync(),
  ),
  folder: file.parent.path,
);

ReadingPosition _position(String name) => ReadingPosition(
  unit: PositionUnit.page,
  index: 4,
  total: 10,
  updated: DateTime(2026, 1, 1),
  name: name,
);

void main() {
  group('what PORTA keeps about a document follows the file', () {
    final from = Uri.file('/docs/old.pdf');
    final to = Uri.file('/docs/new.pdf');

    test('position, bookmarks, history and first-seen date move', () async {
      final services = DocumentServices.inMemory();
      addTearDown(services.dispose);
      final store = services.store;
      await store.setSavePositions(true);
      await store.savePosition(from, _position('old.pdf'));
      await store.addBookmark(
        from,
        DocumentBookmark(
          unit: PositionUnit.page,
          index: 2,
          label: 'Page 3',
          created: DateTime(2026, 1, 1),
        ),
      );
      await store.recordOpened(from, 'old.pdf', byteLength: 10);
      store.markSeen([from]);
      final seen = store.firstSeen(from);

      await store.replaceReference(from, to, name: 'new.pdf');

      expect(store.position(from), isNull);
      expect(store.position(to)?.index, 4);
      expect(store.position(to)?.name, 'new.pdf');
      expect(store.bookmarks(from), isEmpty);
      expect(store.bookmarks(to).single.label, 'Page 3');
      expect(store.history.single.reference, to);
      expect(store.history.single.name, 'new.pdf');
      expect(store.firstSeen(to), seen);
      expect(store.firstSeen(from), isNull);
    });

    test('moving onto a path already in history leaves one entry', () async {
      final services = DocumentServices.inMemory();
      addTearDown(services.dispose);
      await services.store.recordOpened(from, 'old.pdf');
      await services.store.recordOpened(to, 'new.pdf');
      await services.store.replaceReference(from, to, name: 'new.pdf');
      expect(services.store.history.map((e) => e.reference), [to]);
    });

    test('forgetting a deleted document drops all of it', () async {
      final services = DocumentServices.inMemory();
      addTearDown(services.dispose);
      final store = services.store;
      await store.savePosition(from, _position('old.pdf'));
      await store.recordOpened(from, 'old.pdf');
      store.markSeen([from]);
      await store.forgetReference(from);
      expect(store.position(from), isNull);
      expect(store.history, isEmpty);
      expect(store.firstSeen(from), isNull);
    });

    test('marks and notes move with the file and go when it goes', () async {
      final notes = DocumentNotes();
      addTearDown(notes.dispose);
      await notes.add(from, [DocumentMark(kind: MarkKind.note, page: 1)]);
      await notes.replaceReference(from, to);
      expect(notes.marksFor(from), isEmpty);
      expect(notes.marksFor(to), hasLength(1));
      await notes.forgetReference(to);
      expect(notes.marksFor(to), isEmpty);
    });
  });

  test('every common document type has a MIME type for Open with', () {
    expect(documentMimeType('pdf'), 'application/pdf');
    expect(documentMimeType('docx'), contains('wordprocessingml'));
    expect(documentMimeType('xlsx'), contains('spreadsheetml'));
    expect(documentMimeType('pptx'), contains('presentationml'));
    expect(documentMimeType('csv'), 'text/csv');
    expect(documentMimeType('unknown'), 'application/octet-stream');
    expect(documentMimeType(null), 'application/octet-stream');
  });

  group('the document menu', () {
    late Directory directory;
    late Directory elsewhere;
    final channelCalls = <MethodCall>[];

    setUp(() {
      directory = Directory.systemTemp.createTempSync('porta-actions-');
      elsewhere = Directory.systemTemp.createTempSync('porta-actions-to-');
      channelCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('porta/file_picker'), (
            call,
          ) async {
            channelCalls.add(call);
            return call.method == 'composePdf'
                ? Uint8List.fromList([0x25, 0x50, 0x44, 0x46])
                : true;
          });
      debugShareAvailable = true;
      debugPrintAvailable = true;
      debugConvertAvailable = true;
    });

    tearDown(() {
      debugShareAvailable = null;
      debugPrintAvailable = null;
      debugConvertAvailable = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('porta/file_picker'),
            null,
          );
      directory.deleteSync(recursive: true);
      elsewhere.deleteSync(recursive: true);
    });

    Future<(DocumentServices, DocumentItem)> open(
      WidgetTester tester, {
      String name = 'report.pdf',
      Uri? reference,
      bool menu = true,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final file = File('${directory.path}/$name')
        ..writeAsStringSync('content of $name');
      final item = reference == null
          ? _item(file)
          : DocumentItem(
              reference: reference,
              details: FileDetails(name: name),
            );
      final services = DocumentServices.inMemory();
      addTearDown(services.dispose);
      services.library(library: LocalLibrary());
      services.folderChooser = (_) async => elsewhere.path;
      await tester.pumpWidget(
        DocumentScope(
          services: services,
          child: MaterialApp(
            home: Scaffold(
              body: DocumentListView(items: [item], onOpen: (_) {}),
            ),
          ),
        ),
      );
      await tester.pump();
      if (menu) {
        await tester.tap(find.byIcon(Icons.more_vert).first);
        await tester.pumpAndSettle();
      }
      return (services, item);
    }

    /// Real file IO only finishes outside the test's fake clock. Waits until
    /// [until] holds (at most about three seconds), then lets the screen settle.
    Future<void> settle(WidgetTester tester, [bool Function()? until]) async {
      for (var i = 0; i < 120; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (until == null ? i >= 2 : until()) break;
      }
      await tester.pumpAndSettle();
    }

    Future<void> pick(
      WidgetTester tester,
      String label, [
      bool Function()? until,
    ]) async {
      final tile = find.widgetWithText(ListTile, label);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await settle(tester, until);
    }

    testWidgets('lists every action a file manager would', (tester) async {
      await open(tester);
      for (final label in [
        'Add to Favorites',
        'Add to a collection',
        'Share',
        'Print',
        'Open with…',
        'Copy to…',
        'Move to…',
        'Rename file',
        'Delete…',
        'File information',
      ]) {
        final tile = find.widgetWithText(ListTile, label);
        await tester.ensureVisible(tile);
        expect(tile, findsOneWidget, reason: label);
      }
    });

    testWidgets('Rename changes the file name and keeps the reading place', (
      tester,
    ) async {
      final (services, item) = await open(tester);
      await services.store.setSavePositions(true);
      await services.store.savePosition(
        item.reference,
        _position('report.pdf'),
      );
      await pick(tester, 'Rename file');
      await tester.enterText(find.byType(TextField), 'final.pdf');
      await tester.tap(find.text('Rename').last);
      await settle(
        tester,
        () =>
            services.store.position(Uri.file('${directory.path}/final.pdf')) !=
            null,
      );

      expect(File('${directory.path}/report.pdf').existsSync(), isFalse);
      expect(File('${directory.path}/final.pdf').existsSync(), isTrue);
      final moved = Uri.file('${directory.path}/final.pdf');
      expect(services.store.position(item.reference), isNull);
      expect(services.store.position(moved)?.index, 4);
    });

    testWidgets('Rename never overwrites a file that has the name', (
      tester,
    ) async {
      final (_, item) = await open(tester);
      File('${directory.path}/taken.pdf').writeAsStringSync('keep me');
      await pick(tester, 'Rename file');
      await tester.enterText(find.byType(TextField), 'taken.pdf');
      await tester.tap(find.text('Rename').last);
      await settle(tester); // nothing changes, so there is nothing to wait for
      expect(File(item.reference.toFilePath()).existsSync(), isTrue);
      expect(File('${directory.path}/taken.pdf').readAsStringSync(), 'keep me');
    });

    testWidgets('Copy to puts a copy in the folder and keeps the original', (
      tester,
    ) async {
      final (_, item) = await open(tester);
      await pick(
        tester,
        'Copy to…',
        () =>
            File('${elsewhere.path}/report.pdf').existsSync() &&
            File('${elsewhere.path}/report.pdf').readAsStringSync().isNotEmpty,
      );
      expect(File(item.reference.toFilePath()).existsSync(), isTrue);
      expect(
        File('${elsewhere.path}/report.pdf').readAsStringSync(),
        'content of report.pdf',
      );
    });

    testWidgets('Move to carries the reading place to the new path', (
      tester,
    ) async {
      final (services, item) = await open(tester);
      await services.store.setSavePositions(true);
      await services.store.savePosition(
        item.reference,
        _position('report.pdf'),
      );
      await pick(
        tester,
        'Move to…',
        () => services.store.position(item.reference) == null,
      );
      expect(File(item.reference.toFilePath()).existsSync(), isFalse);
      expect(File('${elsewhere.path}/report.pdf').existsSync(), isTrue);
      expect(
        services.store.position(Uri.file('${elsewhere.path}/report.pdf')),
        isNotNull,
      );
    });

    testWidgets('Delete asks first, and Cancel keeps the file', (tester) async {
      final (_, item) = await open(tester);
      await pick(tester, 'Delete…');
      expect(find.text('Delete this file?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(File(item.reference.toFilePath()).existsSync(), isTrue);
    });

    testWidgets('Delete for good removes the file and what PORTA kept', (
      tester,
    ) async {
      final (services, item) = await open(tester);
      await services.store.setSavePositions(true);
      await services.store.savePosition(
        item.reference,
        _position('report.pdf'),
      );
      await pick(tester, 'Delete…');
      await tester.tap(find.text('Delete for good'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for good'));
      await settle(
        tester,
        () => services.store.position(item.reference) == null,
      );
      expect(File(item.reference.toFilePath()).existsSync(), isFalse);
      expect(services.store.position(item.reference), isNull);
    });

    testWidgets('Move to bin keeps the reading place, and Undo restores it', (
      tester,
    ) async {
      final (services, item) = await open(tester);
      await services.store.setSavePositions(true);
      await services.store.savePosition(
        item.reference,
        _position('report.pdf'),
      );
      await services.store.recordOpened(item.reference, 'report.pdf');
      await pick(tester, 'Delete…');
      await tester.tap(find.text('Move to bin'));
      await settle(
        tester,
        () => find.text('Moved 1 file to the bin.').evaluate().isNotEmpty,
      );
      final file = File(item.reference.toFilePath());
      expect(file.existsSync(), isFalse);
      expect(services.bin.items.single.name, 'report.pdf');
      expect(services.store.position(item.reference)?.index, 4);
      expect(services.store.continueReading, isEmpty, reason: 'not listed');
      expect(services.store.history, isEmpty, reason: 'not listed');

      await tester.tap(find.text('Undo'));
      await settle(tester, () => services.bin.items.isEmpty);
      expect(file.readAsStringSync(), 'content of report.pdf');
      expect(services.store.continueReading, hasLength(1));
      expect(services.store.history, hasLength(1));
    });

    testWidgets('Share sends the file to the share sheet', (tester) async {
      final (_, item) = await open(tester);
      await pick(tester, 'Share');
      final call = channelCalls.singleWhere((c) => c.method == 'shareFiles');
      expect(call.arguments.toString(), contains(item.reference.toString()));
    });

    testWidgets('Print hands the file to the print dialog as a PDF', (
      tester,
    ) async {
      final (_, item) = await open(tester);
      await pick(tester, 'Print');
      final call = channelCalls.singleWhere((c) => c.method == 'printFile');
      final arguments = call.arguments as Map;
      expect(arguments['uri'], item.reference.toString());
      expect(arguments['kind'], 'pdf');
      expect(arguments['name'], 'report.pdf');
    });

    testWidgets('Convert to PDF saves a new PDF beside the document', (
      tester,
    ) async {
      await open(tester, name: 'notes.txt');
      final converted = File('${directory.path}/notes.pdf');
      await pick(
        tester,
        'Convert to PDF',
        () => find.text('Saved as notes.pdf').evaluate().isNotEmpty,
      );
      expect(converted.readAsBytesSync(), [0x25, 0x50, 0x44, 0x46]);
      expect(
        File('${directory.path}/notes.txt').readAsStringSync(),
        'content of notes.txt',
        reason: 'the document itself is untouched',
      );
      expect(find.text('Saved as notes.pdf'), findsOneWidget);
    });

    testWidgets('PDF tools are offered for PDFs only', (tester) async {
      await open(tester);
      expect(find.widgetWithText(ListTile, 'PDF tools…'), findsOneWidget);
    });

    testWidgets('a text file has no PDF tools', (tester) async {
      await open(tester, name: 'notes.txt');
      expect(find.widgetWithText(ListTile, 'PDF tools…'), findsNothing);
    });

    testWidgets('PDF tools list what they can do and save new files', (
      tester,
    ) async {
      await tester.runAsync(() async {
        Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
        await pdfrxFlutterInitialize();
      });
      await open(tester, name: 'sample.pdf');
      File('${directory.path}/sample.pdf').writeAsBytesSync(
        File('test/fixtures/documents/sample.pdf').readAsBytesSync(),
      );
      await pick(tester, 'PDF tools…');
      for (final label in [
        'Split…',
        'Make smaller…',
        'Save pages as pictures…',
        'Extract text',
      ]) {
        expect(find.widgetWithText(ListTile, label), findsOneWidget);
      }
      await pick(
        tester,
        'Extract text',
        () => find.text('Saved sample.txt').evaluate().isNotEmpty,
      );
      expect(
        File('${directory.path}/sample.txt').readAsStringSync(),
        contains('Orchid search phrase'),
      );
    });

    testWidgets('Split by ranges saves a file for each range', (tester) async {
      await tester.runAsync(() async {
        Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
        await pdfrxFlutterInitialize();
      });
      await open(tester, name: 'sample.pdf');
      File('${directory.path}/sample.pdf').writeAsBytesSync(
        File('test/fixtures/documents/sample.pdf').readAsBytesSync(),
      );
      await pick(tester, 'PDF tools…');
      await pick(
        tester,
        'Split…',
        () => find.text('This PDF has 2 pages.').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Page ranges'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '1, 2');
      await tester.tap(find.widgetWithText(FilledButton, 'Split'));
      await settle(
        tester,
        () => find
            .textContaining('Saved sample (page 1).pdf')
            .evaluate()
            .isNotEmpty,
      );
      expect(
        File('${directory.path}/sample (page 1).pdf').existsSync(),
        isTrue,
      );
      expect(
        File('${directory.path}/sample (page 2).pdf').existsSync(),
        isTrue,
      );
    });

    testWidgets('Split says what is wrong with the pages typed', (
      tester,
    ) async {
      await tester.runAsync(() async {
        Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
        await pdfrxFlutterInitialize();
      });
      await open(tester, name: 'sample.pdf');
      File('${directory.path}/sample.pdf').writeAsBytesSync(
        File('test/fixtures/documents/sample.pdf').readAsBytesSync(),
      );
      await pick(tester, 'PDF tools…');
      await pick(
        tester,
        'Split…',
        () => find.text('This PDF has 2 pages.').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Page ranges'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '1-9');
      await tester.tap(find.widgetWithText(FilledButton, 'Split'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only 2 pages'), findsOneWidget);
      expect(directory.listSync().map((e) => e.path.split('/').last), [
        'sample.pdf',
      ], reason: 'nothing was saved');
    });

    // On a narrow phone a one-line hint was cut off ("or type 1…").
    Future<void> openToolOnNarrowPhone(WidgetTester tester, String tool) async {
      await tester.runAsync(() async {
        Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
        await pdfrxFlutterInitialize();
      });
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await open(tester, name: 'sample.pdf');
      File('${directory.path}/sample.pdf').writeAsBytesSync(
        File('test/fixtures/documents/sample.pdf').readAsBytesSync(),
      );
      await pick(tester, 'PDF tools…');
      await pick(
        tester,
        tool,
        () => find.text('This PDF has 2 pages.').evaluate().isNotEmpty,
      );
    }

    bool cutOff(WidgetTester tester, String hint) => tester
        .renderObject<RenderParagraph>(find.textContaining(hint))
        .didExceedMaxLines;

    testWidgets('the Save pages as pictures hint is not cut off', (
      tester,
    ) async {
      await openToolOnNarrowPhone(tester, 'Save pages as pictures…');
      expect(find.textContaining('Leave empty for all pages'), findsOneWidget);
      expect(cutOff(tester, 'Leave empty for all pages'), isFalse);
    });

    testWidgets('the Split by ranges hint is not cut off', (tester) async {
      await openToolOnNarrowPhone(tester, 'Split…');
      await tester.tap(find.text('Page ranges'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Each comma makes a file'), findsOneWidget);
      expect(cutOff(tester, 'Each comma makes a file'), isFalse);
    });

    testWidgets('Convert to PDF is not offered for a PDF', (tester) async {
      await open(tester);
      expect(find.widgetWithText(ListTile, 'Convert to PDF'), findsNothing);
    });

    testWidgets('Word documents can be printed and converted', (tester) async {
      await open(tester, name: 'letter.docx');
      expect(find.widgetWithText(ListTile, 'Print'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Convert to PDF'), findsOneWidget);
    });

    testWidgets('Print is not offered for a type PORTA cannot print yet', (
      tester,
    ) async {
      await open(tester, name: 'archive.zip');
      expect(find.widgetWithText(ListTile, 'Share'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Print'), findsNothing);
      expect(find.widgetWithText(ListTile, 'Convert to PDF'), findsNothing);
    });

    testWidgets('Open with names the document type', (tester) async {
      await open(tester);
      await pick(tester, 'Open with…');
      final call = channelCalls.singleWhere((c) => c.method == 'openWith');
      expect(
        (call.arguments as Map)['mimeType'],
        'application/pdf',
        reason: 'the native side would otherwise guess audio',
      );
    });

    testWidgets('selected documents get the same actions from the bar', (
      tester,
    ) async {
      final (_, item) = await open(tester, menu: false);
      await tester.longPress(find.text('report.pdf'));
      // The preview reads the file, which a test's clock does not wait for.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsNWidgets(2));
      for (final label in ['Share', 'Copy to…', 'Move to…', 'Delete…']) {
        expect(find.widgetWithText(ListTile, label), findsOneWidget);
      }
      await pick(
        tester,
        'Copy to…',
        () =>
            File('${elsewhere.path}/report.pdf').existsSync() &&
            File('${elsewhere.path}/report.pdf').readAsStringSync().isNotEmpty,
      );
      await settle(tester, () => find.text('Actions').evaluate().isEmpty);
      expect(File(item.reference.toFilePath()).existsSync(), isTrue);
      expect(find.text('Actions'), findsNothing, reason: 'cleared');
    });

    testWidgets('the bar selects and deselects all from its button', (
      tester,
    ) async {
      await open(tester, menu: false);
      await tester.longPress(find.text('report.pdf'));
      // The preview reads the file, which a test's clock does not wait for.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Select none'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
    });

    testWidgets('a file from the system picker cannot be changed', (
      tester,
    ) async {
      await open(tester, reference: Uri.parse('content://provider/doc/1'));
      expect(find.widgetWithText(ListTile, 'File information'), findsOneWidget);
      for (final label in ['Rename file', 'Copy to…', 'Move to…', 'Delete…']) {
        expect(find.widgetWithText(ListTile, label), findsNothing);
      }
    });
  });
}
