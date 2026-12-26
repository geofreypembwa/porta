import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/document_content.dart';
import 'package:porta/features/documents/text_document_view.dart';
import 'package:porta/features/documents/text_format.dart';

import 'support/test_file_access.dart';

void main() {
  test('pieces cover the whole text in order and stay small', () {
    final text = [
      for (var i = 0; i < 90; i++) 'line $i',
      'x,' * 4000,
      'after',
      '',
    ].join('\n');
    final pieces = textPieces(text);
    expect(pieces.every((p) => p.end - p.start <= 4000), isTrue);
    var rebuilt = '';
    var at = 0;
    for (final (:start, :end) in pieces) {
      // Only line breaks are ever left out.
      expect(text.substring(at, start).replaceAll('\n', ''), '');
      rebuilt += text.substring(start, end);
      at = end;
    }
    expect(rebuilt.replaceAll('\n', ''), text.replaceAll('\n', ''));
    expect(textPieces(''), [(start: 0, end: 0)]);
  });

  Future<DocumentContent> load(WidgetTester tester, String text) async =>
      (await tester.runAsync(
        () => DocumentContent.load(
          memorySelection('big.txt', text.codeUnits),
          TextFormat.plain,
        ),
      ))!;

  Widget view(
    DocumentContent content,
    TextReaderController reader,
    ValueChanged<int> onLine, {
    bool wrap = true,
    bool search = false,
  }) => MaterialApp(
    home: Scaffold(
      body: TextDocumentView(
        content: content,
        textSize: 16,
        wrap: wrap,
        showSearch: search,
        monospace: false,
        controller: reader,
        onLine: onLine,
      ),
    ),
  );

  testWidgets('a long file goes to a line, scrolls from it and is searched', (
    tester,
  ) async {
    final content = await load(
      tester,
      [for (var i = 0; i < 40000; i++) 'row number $i'].join('\n'),
    );
    expect(content.text.length, greaterThan(documentByteLimit ~/ 2));
    final reader = TextReaderController();
    int? line;
    await tester.pumpWidget(view(content, reader, (value) => line = value));
    await tester.pumpAndSettle();
    // Only what is near the screen is laid out.
    expect(find.byType(Text).evaluate().length, lessThan(10));

    reader.goToLine(30000);
    await tester.pumpAndSettle();
    expect(line, 30000);

    // What comes before is still there to scroll back to.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(line, lessThan(30000));
    expect(line, greaterThan(29960));

    await tester.pumpWidget(
      view(content, reader, (value) => line = value, search: true),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'row number 12345');
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
    expect(line, 12345);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all of a long file can be copied, not only what is drawn', (
    tester,
  ) async {
    final content = await load(
      tester,
      [for (var i = 0; i < 8000; i++) 'row number $i'].join('\n'),
    );
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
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
    await tester.pumpWidget(view(content, TextReaderController(), (_) {}));
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(Text).first);
    await tester.pumpAndSettle();
    expect(find.text('Select all'), findsNothing);
    await tester.tap(find.text('Copy all'));
    await tester.pumpAndSettle();
    expect(copied, [content.text]);
    expect(find.text('Copied the whole text.'), findsOneWidget);

    await tester.longPress(find.byType(Text).first);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(copied, [content.text, content.text]);
  });

  testWidgets('one enormous line is drawn a piece at a time', (tester) async {
    final content = await load(tester, '{"key":1,' * 33000);
    final reader = TextReaderController();
    for (final wrap in [true, false]) {
      await tester.pumpWidget(view(content, reader, (_) {}, wrap: wrap));
      await tester.pumpAndSettle();
      final shown = tester.widgetList<Text>(find.byType(Text));
      expect(shown, isNotEmpty);
      expect(
        shown.every((t) => t.textSpan!.toPlainText().length <= 2000),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
