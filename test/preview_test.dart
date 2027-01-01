import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_preview_cards.dart';
import 'package:porta/features/documents/presentation/document_thumbnails.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/preview/document_preview.dart';
import 'package:porta/features/preview/preview.dart';
import 'package:porta/features/preview/preview_card.dart';

/// A file of [pages] places, which records that it was let go of.
class _Fake extends PreviewSource {
  _Fake(this.name, this.pages, this.disposed, {this.fails});

  final String name;
  final int pages;
  final List<String> disposed;
  final String? fails;

  @override
  Future<void> load() async {
    if (fails case final reason?) throw PreviewUnavailable(reason);
  }

  @override
  int get steps => pages;

  @override
  String label(int step) => 'Page ${step + 1} of $pages';

  @override
  Widget build(BuildContext context, int step) =>
      Text('$name shows ${step + 1}');

  @override
  void dispose() => disposed.add(name);
}

DocumentItem _item(String name, int bytes) => DocumentItem(
  reference: Uri.file('/documents/$name'),
  details: FileDetails(name: name, byteLength: bytes),
);

void main() {
  late List<String> disposed;
  late List<String> did;
  setUp(() {
    disposed = [];
    did = [];
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const names = ['one.pdf', 'two.pdf'];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showFilePreview(
                context,
                count: 2,
                index: 0,
                entry: (i) => PreviewEntry(
                  name: names[i],
                  icon: Icons.description,
                  bytes: 2048,
                  source: () => _Fake(
                    names[i],
                    3,
                    disposed,
                    fails: i == 1 ? 'This PDF is protected.' : null,
                  ),
                  open: () => did.add('open ${names[i]}'),
                  select: () => did.add('select ${names[i]}'),
                  menu: () => did.add('menu ${names[i]}'),
                ),
              ),
              child: const Text('list'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
  }

  testWidgets('the card steps through a file and lets go of it', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('one.pdf'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.text('one.pdf shows 1'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('one.pdf shows 2'), findsOneWidget);
    expect(find.text('Page 2 of 3'), findsOneWidget);
    await tester.drag(find.byType(Slider), const Offset(400, 0));
    await tester.pump();
    expect(find.text('Page 3 of 3'), findsOneWidget);

    // A tap outside closes it, and nothing else happened.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(PreviewCard), findsNothing);
    expect(disposed, ['one.pdf']);
    expect(did, isEmpty);
  });

  testWidgets('pulling the top down and Back close it', (tester) async {
    await open(tester);
    await tester.fling(find.text('one.pdf'), const Offset(0, 200), 1000);
    await tester.pumpAndSettle();
    expect(find.byType(PreviewCard), findsNothing);

    await tester.tap(find.text('list'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PreviewCard), findsNothing);
    expect(find.text('list'), findsOneWidget);
  });

  testWidgets('the next file takes its place, with its own reason', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('two.pdf'), findsOneWidget);
    expect(find.text('This PDF is protected.'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
    expect(disposed, ['one.pdf']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PreviewCard), findsNothing);
  });

  for (final (button, done) in [
    ('Open', 'open one.pdf'),
    ('Select', 'select one.pdf'),
    ('More actions', 'menu one.pdf'),
  ]) {
    testWidgets('$button closes the card and does its work', (tester) async {
      await open(tester);
      await tester.tap(
        button == 'More actions' ? find.byTooltip(button) : find.text(button),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PreviewCard), findsNothing);
      expect(did, [done]);
    });
  }

  Future<void> openFrom(
    WidgetTester tester,
    Widget Function(VoidCallback) from,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: from(
            () => showFilePreview(
              context,
              count: 1,
              index: 0,
              entry: (i) => PreviewEntry(
                name: 'one.pdf',
                icon: Icons.description,
                bytes: 2048,
                source: () => _Fake('one.pdf', 3, disposed),
                open: () {},
                select: () => did.add('select'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('Select from a search does not bring the keyboard back', (
    tester,
  ) async {
    await openFrom(
      tester,
      (preview) => Column(
        children: [
          const TextField(autofocus: true),
          TextButton(onPressed: preview, child: const Text('result')),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.text('result'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(did, ['select']);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('a row that had the focus has it again afterwards', (
    tester,
  ) async {
    final row = FocusNode();
    addTearDown(row.dispose);
    late VoidCallback open;
    await openFrom(tester, (preview) {
      open = preview;
      return Focus(focusNode: row, child: const Text('result'));
    });
    row.requestFocus();
    await tester.pump();
    open();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(row.hasPrimaryFocus, isTrue);
  });

  test('a file that is too large or not on the device says so', () async {
    for (final source in [
      documentPreview(_item('a.pdf', previewPdfBytes + 1)),
      documentPreview(_item('a.docx', previewOfficeBytes + 1)),
      documentPreview(_item('a.zip', 1)),
    ]) {
      await expectLater(source.load(), throwsA(isA<PreviewUnavailable>()));
    }
  });

  test('a page of absurd shape is drawn no larger than the card', () {
    for (final size in [const Size(1, 1000000), const Size(1000000, 1)]) {
      final scale = DocumentThumbnails.pageScale(size, 1000);
      expect(size.width * scale, lessThanOrEqualTo(1000));
      expect(size.height * scale, lessThanOrEqualTo(3000));
    }
  });

  test('markup that never closes is read in one pass', () {
    expect(
      htmlToPreviewText('<head><t>x</head><p>One</p><br>two <!-- no -->'),
      'One\ntwo',
    );
    final watch = Stopwatch()..start();
    htmlToPreviewText('<script ' * 20000);
    htmlToPreviewText('<script>' * 20000);
    htmlToPreviewText('<!--' * 40000);
    htmlToPreviewText('<' * 80000);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('text and CSV are read from their start', () async {
    final folder = Directory.systemTemp.createTempSync('porta-preview');
    addTearDown(() => folder.deleteSync(recursive: true));
    final text = File('${folder.path}/a.txt')..writeAsStringSync('hello');
    await TextPreview(text.path, html: false).load();
    final empty = File('${folder.path}/b.txt')..createSync();
    await expectLater(
      TextPreview(empty.path, html: false).load(),
      throwsA(isA<PreviewUnavailable>()),
    );
    final csv = File('${folder.path}/c.csv')..writeAsStringSync('a,b\n1,2\n');
    await DelimitedPreview(csv.path).load();
  });
}
