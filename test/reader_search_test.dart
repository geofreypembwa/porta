import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/office/office_text.dart';
import 'package:porta/features/office/word_reader_view.dart';
import 'package:porta/features/pdf/pdf_reader_screen.dart';
import 'package:porta/shared/reader_find.dart';

const _fixtures = 'test/fixtures/documents';

/// A long document: a heading every 50 paragraphs, and one very long
/// paragraph with a word only near its end.
final _paragraphs = [
  for (var i = 0; i < 400; i++)
    if (i % 50 == 0)
      WordParagraph('Chapter ${i ~/ 50 + 1}', heading: 1)
    else if (i == 320)
      WordParagraph('${'filler words here. ' * 400}Zebra at the end.')
    else if (i == 30 || i == 210)
      WordParagraph('Line $i mentions an Orchid.', listItem: i == 210)
    else
      WordParagraph('Line $i of plain text.'),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _openWord(
  WidgetTester tester, {
  double topInset = 0,
  ValueChanged<bool>? onFinding,
}) async {
  _phone(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: WordReaderView(
          paragraphs: _paragraphs,
          topInset: topInset,
          onFinding: onFinding,
        ),
      ),
    ),
  );
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pumpAndSettle();
}

/// Where the first place [word] appears is drawn on the screen.
Rect _wordRect(WidgetTester tester, String word) {
  for (final state in tester.stateList<EditableTextState>(
    find.byType(EditableText),
  )) {
    final at = state.textEditingValue.text.indexOf(word);
    if (at < 0) continue;
    final render = state.renderEditable;
    final box = render
        .getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + word.length),
        )
        .first
        .toRect();
    return box.shift(render.localToGlobal(Offset.zero));
  }
  fail('"$word" is not built');
}

void _expectOnScreen(WidgetTester tester, String word) {
  final rect = _wordRect(tester, word);
  expect(rect.top, greaterThan(40), reason: '$word is below the find bar');
  expect(rect.bottom, lessThan(800), reason: '$word is on the screen');
}

/// The texts drawn with a background behind them.
List<String> _marked(WidgetTester tester) {
  final marked = <String>[];
  for (final text in tester.widgetList<SelectableText>(
    find.byType(SelectableText),
  )) {
    text.textSpan!.visitChildren((span) {
      if (span is TextSpan && span.style?.backgroundColor != null) {
        marked.add(span.text!);
      }
      return true;
    });
  }
  return marked;
}

double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text, findRichText: true)).dy;

Future<void> _chooseHeading(WidgetTester tester, String heading) async {
  await tester.tap(find.byTooltip('Contents'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, heading));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Back closes the find bar before the document', (tester) async {
    var finding = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: StatefulBuilder(
                    builder: (context, setState) => Column(
                      children: [
                        const Text('page'),
                        if (finding)
                          ReaderFindBar(
                            status: '',
                            onChanged: (_) {},
                            onPrevious: null,
                            onNext: null,
                            onClose: () => setState(() => finding = false),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ReaderFindBar), findsNothing);
    expect(find.text('page'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('page'), findsNothing);
  });

  testWidgets('the find field takes the focus from whatever holds it', (
    tester,
  ) async {
    final holder = FocusNode();
    addTearDown(holder.dispose);
    Widget screen(bool finding) => MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            Focus(
              focusNode: holder,
              autofocus: true,
              child: const Text('page'),
            ),
            if (finding)
              ReaderFindBar(
                status: '',
                onChanged: (_) {},
                onPrevious: null,
                onNext: null,
                onClose: () {},
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(screen(false));
    await tester.pump();
    expect(holder.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(screen(true));
    await tester.pump();
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
  });

  testWidgets('Word find counts, marks and steps through the matches', (
    tester,
  ) async {
    await _openWord(tester);
    await tester.tap(find.byTooltip('Find in text'));
    await tester.pump();
    await _type(tester, 'orchid');
    expect(find.text('1 of 2'), findsOneWidget);
    expect(_marked(tester), contains('Orchid'));
    _expectOnScreen(tester, 'Orchid');
    expect(find.textContaining('Line 30 '), findsOneWidget);

    await tester.tap(find.byTooltip('Next match'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.textContaining('•  Line 210 '), findsOneWidget);
    _expectOnScreen(tester, 'Orchid');

    await tester.tap(find.byTooltip('Next match'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget, reason: 'wraps around');
    await tester.tap(find.byTooltip('Previous match'));
    await tester.pumpAndSettle();
    expect(find.text('2 of 2'), findsOneWidget);

    // Every match is marked, not only the one that is current.
    await _type(tester, 'plain');
    expect(_marked(tester).length, greaterThan(1));

    await _type(tester, 'nowhere');
    expect(find.text('No matches'), findsOneWidget);
    await tester.tap(find.byTooltip('Close find'));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
    expect(_marked(tester), isEmpty);
  });

  testWidgets('Word find shows a word deep inside a long paragraph', (
    tester,
  ) async {
    await _openWord(tester);
    await tester.tap(find.byTooltip('Find in text'));
    await tester.pump();
    await _type(tester, 'zebra');
    _expectOnScreen(tester, 'Zebra');
  });

  testWidgets('Word contents jumps to a heading and back up', (tester) async {
    await _openWord(tester);
    await _chooseHeading(tester, 'Chapter 7');
    expect(_top(tester, 'Chapter 7'), inInclusiveRange(48, 100));
    // The paragraphs before the heading can still be scrolled to.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.textContaining('Line 299 '), findsOneWidget);
  });

  testWidgets('Word reader keeps clear of bars laid over its top', (
    tester,
  ) async {
    final finding = <bool>[];
    await _openWord(tester, topInset: 100, onFinding: finding.add);
    expect(_top(tester, 'Chapter 1'), greaterThanOrEqualTo(148));
    expect(
      tester.getTopLeft(find.byTooltip('Contents')).dy,
      inInclusiveRange(100, 110),
    );
    await _chooseHeading(tester, 'Chapter 7');
    expect(_top(tester, 'Chapter 7'), inInclusiveRange(148, 200));
    // Back at the very start, the first line is still clear of the bars.
    final position = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    for (var i = 0; i < 100; i++) {
      position.jumpTo(position.position.minScrollExtent);
      await tester.pump();
    }
    expect(_top(tester, 'Chapter 1'), greaterThanOrEqualTo(148));

    await tester.tap(find.byTooltip('Find in text'));
    await tester.pump();
    expect(tester.getTopLeft(find.byType(TextField)).dy, greaterThan(99));
    await tester.tap(find.byTooltip('Close find'));
    await tester.pump();
    expect(finding, [true, false]);

    // Leaving the view with the find bar open also says it closed.
    await tester.tap(find.byTooltip('Find in text'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(finding, [true, false, true, false]);
  });

  testWidgets('PDF find reads the pages and goes to the match', (tester) async {
    _phone(tester);
    final document = (await tester.runAsync(
      () => PdfDocument.openFile('$_fixtures/sample.pdf'),
    ))!;
    addTearDown(() => document.dispose());
    await tester.pumpWidget(
      MaterialApp(home: PdfReaderScreen(document: document, startPage: 2)),
    );
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(finder, findsWidgets);
    }

    await tester.tap(find.byTooltip('Find in text'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'orchid');
    await waitFor(find.text('1 of 1'));
    await tester.pumpAndSettle();
    expect(_marked(tester), ['Orchid']);
    _expectOnScreen(tester, 'Orchid');

    // Back to a page before the one the reader opened on.
    await tester.enterText(find.byType(TextField), 'first page');
    await waitFor(find.text('1 of 1'));
    await tester.pumpAndSettle();
    expect(find.text('Page 1 of 2'), findsOneWidget);
    _expectOnScreen(tester, 'First page');

    await tester.enterText(find.byType(TextField), 'nowhere');
    await waitFor(find.text('No matches'));
    await tester.tap(find.byTooltip('Close find'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(_marked(tester), isEmpty);
  });
}
