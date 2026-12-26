import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/document_content.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/documents/static_html.dart';
import 'package:porta/features/documents/static_html_view.dart';
import 'package:porta/features/documents/text_document_view.dart';
import 'package:porta/features/documents/text_format.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

void main() {
  const formats = {
    'html': TextFormat.html,
    'txt': TextFormat.plain,
    'json': TextFormat.json,
    'xml': TextFormat.xml,
  };

  for (final entry in formats.entries) {
    test('routes and reads a real ${entry.key} document', () async {
      final file = _fixture(entry.key);
      expect((await routeFile(file) as TextRoute).format, entry.value);
      final content = await DocumentContent.load(file, entry.value);
      expect(content.text, contains('Porta'));
      expect(content.tokens.isEmpty, entry.value == TextFormat.plain);
    });
  }

  test(
    'routes a source file and rejects binary, empty, and oversized text',
    () async {
      final source = memorySelection(
        'example.dart',
        'final count = 42;'.codeUnits,
      );
      expect((await routeFile(source) as TextRoute).format, TextFormat.source);
      final content = await DocumentContent.load(source, TextFormat.source);
      expect(content.tokens.map((token) => token.kind), [
        TokenKind.keyword,
        TokenKind.number,
      ]);
      final binary = await routeFile(memorySelection('binary.txt', [1, 0, 1]));
      expect((binary as MetadataRoute).issue, FileIssue.unsupported);
      final empty = await routeFile(memorySelection('empty.html', []));
      expect((empty as MetadataRoute).issue, FileIssue.empty);
      // Bytes that are not UTF-8 are shown as Latin-1 and labelled, never
      // dropped.
      final latin = await DocumentContent.load(
        memorySelection('invalid.txt', [0x63, 0x61, 0x66, 0xe9]),
        TextFormat.plain,
      );
      expect(latin.text, 'café');
      expect(latin.encoding, 'Latin-1');
      await expectLater(
        DocumentContent.load(
          memorySelection('binary-inside.txt', [0x61, 0, 0x62]),
          TextFormat.plain,
        ),
        throwsFormatException,
      );
      await expectLater(
        DocumentContent.load(
          memorySelection('huge.txt', [], byteLength: textByteLimit + 1),
          TextFormat.plain,
        ),
        throwsA(
          isA<FileReadException>().having(
            (error) => error.failure,
            'failure',
            FileReadFailure.tooLarge,
          ),
        ),
      );
    },
  );

  test('HTML preview strips active nodes, resource attributes and unsafe link schemes', () {
    final document = parseStaticHtml('''
      <base href="file:///private/">
      <meta http-equiv="refresh" content="0;url=https://example.invalid">
      <h1 id="intro" onclick="ignored()">Visible heading</h1>
      <script src="https://example.invalid/a">Hidden script</script>
      <style>@import 'https://example.invalid/style';</style>
      <img src="https://example.invalid/image" srcset="file:///secret">
      <iframe src="file:///private/local.html">Hidden frame</iframe>
      <svg><text>Hidden SVG</text></svg>
      <form><input value="Hidden form"></form>
      <p style="background: url(https://example.invalid/bg)">Visible paragraph</p>
      <a href="javascript:ignored()">Script address</a>
      <a href="fi&#108;e:///private/local">Local file address</a>
      <a href="//example.invalid/a">Protocol-relative address</a>
      <a href="other.html">Relative address</a>
      <a href="data:text/html,blocked">Data address</a>
      <a href="#intro">Jump</a>
      <a href="https://example.invalid/read">External address</a>
      <table><tr><td>Visible cell</td></tr></table>
    ''');
    final fields = document.nodes.expand(_all).toList();
    final text = fields.map((field) => field.text).join();
    final links = fields.map((field) => field.link).nonNulls;
    expect(links, ['#intro', 'https://example.invalid/read']);
    expect(text, contains('Visible heading'));
    expect(text, contains('Visible cell'));
    expect(text, isNot(contains('Hidden')));
    expect(fields.map((field) => field.tag), isNot(contains('script')));
    expect(fields.map((field) => field.tag), isNot(contains('img')));
  });

  testWidgets(
    'static HTML renders local formatting and shows inert link addresses',
    (tester) async {
      final file = _fixture('html');
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentScreen(file: file, format: TextFormat.html),
        ),
      );
      await _waitFor(tester, find.byType(StaticHtmlView));
      expect(find.textContaining('Porta HTML sample'), findsOneWidget);
      expect(find.byType(Table), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining('SCRIPT CONTENT HIDDEN'), findsNothing);
      await tester.tap(find.text('Reference address'));
      await tester.pumpAndSettle();
      expect(find.text('Link address'), findsOneWidget);
      expect(find.text('https://example.invalid/guide'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View source'));
      await tester.pumpAndSettle();
      expect(find.byType(StaticHtmlView), findsNothing);
      final source = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(source.textSpan?.toPlainText(), contains('<script'));
    },
  );

  testWidgets(
    'text reader searches, changes type size and turns wrapping off',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentScreen(file: _fixture('txt'), format: TextFormat.plain),
        ),
      );
      await _waitFor(tester, find.byType(SelectableText));
      await tester.tap(find.byTooltip('Increase text size'));
      await tester.tap(find.byTooltip('Disable line wrapping'));
      await tester.pumpAndSettle();
      expect(find.text('18 px'), findsOneWidget);
      expect(find.byTooltip('Enable line wrapping'), findsOneWidget);
      await tester.tap(find.byTooltip('Search document'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Orchid');
      await tester.pumpAndSettle();
      expect(find.text('1 of 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Next match'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2'), findsOneWidget);
    },
  );

  testWidgets('a saved line asked for before the text exists is kept', (
    tester,
  ) async {
    final file = memorySelection(
      'long.txt',
      [for (var i = 0; i < 300; i++) 'line $i'].join('\n').codeUnits,
    );
    final content = (await tester.runAsync(
      () => DocumentContent.load(file, TextFormat.plain),
    ))!;
    final reader = TextReaderController()..goToLine(120);
    int? line;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextDocumentView(
            content: content,
            textSize: 16,
            wrap: true,
            showSearch: false,
            monospace: false,
            controller: reader,
            onLine: (value) => line = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(line, 120);
  });

  testWidgets('the menu says the encoding and opens File information', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentScreen(file: _fixture('txt'), format: TextFormat.plain),
      ),
    );
    await _waitFor(tester, find.byType(SelectableText));
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Encoding: UTF-8'), findsOneWidget);
    expect(find.text('Copy all text'), findsOneWidget);
    await tester.tap(find.text('File information'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sample.txt'), findsWidgets);
    expect(find.textContaining('Detected format'), findsOneWidget);
  });
}

SelectedFile _fixture(String extension) => SelectedFile(
  details: FileDetails(name: 'sample.$extension'),
  access: LocalFileAccess('test/fixtures/documents/sample.$extension'),
);

Iterable<StaticHtmlNode> _all(StaticHtmlNode node) sync* {
  yield node;
  for (final child in node.children) {
    yield* _all(child);
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 45; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(finder, findsOneWidget);
}
