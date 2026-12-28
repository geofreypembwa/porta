import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:office_viewer/office_viewer.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/office/office_package.dart';
import 'package:porta/features/office/office_screen.dart';
import 'package:porta/features/office/office_text.dart';
import 'package:porta/features/viewers/reading_options.dart';

const _p = 'http://schemas.openxmlformats.org/presentationml/2006/main';
const _a = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const _notesType =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide';

Uint8List _fixture(String name) =>
    File('test/fixtures/office/$name').readAsBytesSync();

/// The two-slide fixture with speaker notes added to its second slide.
Uint8List _deckWithNotes() {
  final archive = ZipDecoder().decodeBytes(_fixture('complex.pptx'));
  const relsPath = 'ppt/slides/_rels/slide2.xml.rels';
  final rels = String.fromCharCodes(archive.findFile(relsPath)!.content);
  archive
    ..removeFile(archive.findFile(relsPath)!)
    ..addFile(
      ArchiveFile.string(
        relsPath,
        rels.replaceFirst(
          '</Relationships>',
          '<Relationship Id="rId90" Type="$_notesType" '
              'Target="../notesSlides/notesSlide1.xml"/></Relationships>',
        ),
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'ppt/notesSlides/notesSlide1.xml',
        '<p:notes xmlns:p="$_p" xmlns:a="$_a"><p:cSld><p:spTree>'
            '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Notes"/><p:cNvSpPr/>'
            '<p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr>'
            '<p:txBody><a:p><a:r><a:t>Mention the budget</a:t></a:r></a:p></p:txBody>'
            '</p:sp></p:spTree></p:cSld></p:notes>',
      ),
    );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(finder, findsWidgets);
}

Future<DocumentServices> _open(
  WidgetTester tester,
  String fixture, {
  Uint8List? bytes,
}) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final package = inspectOfficePackage(bytes ?? _fixture(fixture))!;
  final services = DocumentServices.inMemory();
  await tester.pumpWidget(
    DocumentScope(
      services: services,
      child: MaterialApp(
        home: OfficeScreen(
          file: FileDetails(name: fixture),
          document: package,
        ),
      ),
    ),
  );
  return services;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Word reader view shows the text and resizes it', (tester) async {
    final services = await _open(tester, 'simple.docx');
    await _pumpUntil(tester, find.byTooltip('Reader view'));
    final first = readWordParagraphs(_fixture('simple.docx')).first.text;
    await tester.tap(find.byTooltip('Reader view'));
    await _pumpUntil(tester, find.byType(SelectableText));
    expect(find.textContaining(first.split('\n').first), findsWidgets);
    Future<void> menu(Matcher zoom) async {
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      expect(find.text('Zoom in'), zoom);
      await tester.tapAt(const Offset(5, 300));
      await tester.pumpAndSettle();
    }

    await menu(findsNothing);
    expect(find.byTooltip('Next page'), findsNothing);
    expect(find.textContaining('Layout may differ'), findsNothing);
    // Not under the top bar.
    expect(find.byTooltip('Find in text').hitTestable(), findsOneWidget);
    final before = tester
        .widget<SelectableText>(find.byType(SelectableText).first)
        .style!
        .fontSize!;
    await tester.tap(find.byTooltip('Larger text'));
    await tester.pump();
    expect(services.store.readerScale, closeTo(1.2, 0.001));
    final after = tester
        .widget<SelectableText>(find.byType(SelectableText).first)
        .style!
        .fontSize!;
    expect(after, greaterThan(before));
    await tester.tap(find.byTooltip('Original layout'));
    await tester.pump();
    expect(find.byType(SelectableText), findsNothing);
    await menu(findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Word paging choice applies at once and is kept for Word only', (
    tester,
  ) async {
    final services = await _open(tester, 'mixed.docx');
    await _pumpUntil(tester, find.byTooltip('Reading options'));
    Finder inside(Finder finder) =>
        find.descendant(of: find.byType(OfficeDocumentView), matching: finder);
    expect(
      tester
          .widget<OfficeDocumentView>(find.byType(OfficeDocumentView))
          .controller
          .parts
          .length,
      greaterThan(1),
    );
    expect(inside(find.byType(PageView)), findsOneWidget);
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continuous'));
    await tester.pumpAndSettle();
    expect(services.store.pagingFor('word'), PagingMode.continuous);
    expect(services.store.pagingFor('slides'), PagingMode.page);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(inside(find.byType(ListView)), findsOneWidget);
    expect(inside(find.byType(PageView)), findsNothing);
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Page by page'));
    await tester.pumpAndSettle();
    expect(services.store.pagingFor('word'), PagingMode.page);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(inside(find.byType(PageView)), findsOneWidget);
    expect(inside(find.byType(ListView)), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('slides choose continuous paging apart from Word', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final services = await _open(tester, 'complex.pptx');
    await _pumpUntil(tester, find.text('Slide 1 of 2'));
    Finder inside(Finder finder) =>
        find.descendant(of: find.byType(OfficeDocumentView), matching: finder);
    expect(inside(find.byType(PageView)), findsOneWidget);
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continuous'));
    await tester.pumpAndSettle();
    expect(services.store.pagingFor('slides'), PagingMode.continuous);
    expect(services.store.pagingFor('word'), PagingMode.page);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(inside(find.byType(ListView)), findsOneWidget);
    expect(inside(find.byType(PageView)), findsNothing);
    // A slideshow always shows one slide at a time.
    await tester.tap(find.byTooltip('Present'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(inside(find.byType(PageView)), findsOneWidget);
    expect(inside(find.byType(ListView)), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Word pages take their own tone, apart from PDF and slides', (
    tester,
  ) async {
    final services = await _open(tester, 'simple.docx');
    await _pumpUntil(tester, find.byTooltip('Reading options'));
    expect(find.byType(ColorFiltered), findsNothing);
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Night'));
    await tester.pumpAndSettle();
    expect(services.store.toneFor('word'), PageTone.night);
    expect(services.store.toneFor('slides'), PageTone.original);
    expect(services.store.pageTone, PageTone.original);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    final filtered = tester.widget<ColorFiltered>(find.byType(ColorFiltered));
    expect(filtered.colorFilter, PageTone.night.filter);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Word Reader view opens from the Reading options sheet', (
    tester,
  ) async {
    await _open(tester, 'simple.docx');
    await _pumpUntil(tester, find.byTooltip('Reading options'));
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reader view'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reader view'));
    await _pumpUntil(tester, find.byType(SelectableText));
    expect(find.byTooltip('Original layout'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('slides offer fit in the Reading options sheet', (tester) async {
    await _open(tester, 'complex.pptx');
    await _pumpUntil(tester, find.text('Slide 1 of 2'));
    expect(find.byType(Slider), findsOneWidget);
    final before = tester.getSize(find.byType(OfficeDocumentView)).height;
    await tester.tap(find.byTooltip('Reading options'));
    await tester.pumpAndSettle();
    expect(find.text('Fit'), findsOneWidget);
    await tester.tap(find.text('Fit width'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(OfficeDocumentView)).height,
      greaterThan(before),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Find in a Word file jumps to the page with the match', (
    tester,
  ) async {
    await _open(tester, 'mixed.docx');
    await _pumpUntil(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Search document'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Second');
    await _pumpUntil(tester, find.text('1 of 1'));
    expect(find.text('Page 2 of 2'), findsOneWidget);
    // Back closes the search, not the document.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(OfficeDocumentView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Find in slides goes to the slide with the match', (
    tester,
  ) async {
    await _open(tester, 'complex.pptx');
    await _pumpUntil(tester, find.text('Slide 1 of 2'));
    await tester.tap(find.byTooltip('Search document'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Design');
    await _pumpUntil(tester, find.text('1 of 1'));
    expect(find.text('Slide 2 of 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a slideshow hides the toolbar, steps by tap and ends on Back', (
    tester,
  ) async {
    final modes = <SystemUiMode?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
          final name = (call.arguments as String?);
          modes.add(
            SystemUiMode.values
                .where((m) => 'SystemUiMode.${m.name}' == name)
                .firstOrNull,
          );
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _open(tester, 'complex.pptx', bytes: _deckWithNotes());
    await _pumpUntil(tester, find.text('Slide 1 of 2'));
    expect(
      find.byTooltip('Speaker notes'),
      findsNothing,
      reason: 'slide 1 has none',
    );

    await tester.tap(find.byTooltip('Present'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('Slide 1 of 2'), findsNothing, reason: 'controls hidden');

    // Tap the right part: next slide. Then the middle: controls appear.
    await tester.tapAt(const Offset(850, 800));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(const Offset(450, 800));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Slide 2 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Speaker notes'));
    await tester.pumpAndSettle();
    expect(find.text('Mention the budget'), findsOneWidget);
    await tester.tapAt(const Offset(450, 50));
    await tester.pumpAndSettle();

    // The left part goes back.
    await tester.tapAt(const Offset(50, 800));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Slide 1 of 2'), findsOneWidget);

    // Back ends the slideshow, not the screen.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byTooltip('Present'), findsOneWidget);
    expect(modes.contains(SystemUiMode.immersiveSticky), isTrue);
    expect(modes.last, SystemUiMode.edgeToEdge);
    await tester.pumpWidget(const SizedBox());
  });
}
