import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/documents/code_colours.dart';
import 'package:porta/features/documents/document_content.dart';
import 'package:porta/features/documents/text_document_view.dart';
import 'package:porta/features/documents/text_format.dart';

import 'support/test_file_access.dart';

/// The coloured pieces of [source] in a file called [name].
Future<List<(TokenKind, String)>> _tokens(String name, String source) async {
  final file = memorySelection(name, source.codeUnits);
  final format = TextFormat.fromHints(file.details.extension, null)!;
  final content = await DocumentContent.load(file, format);
  return [
    for (final token in content.tokens)
      (token.kind, source.substring(token.start, token.end)),
  ];
}

void main() {
  const s = TokenKind.string;
  const n = TokenKind.number;
  const k = TokenKind.keyword;
  const c = TokenKind.comment;
  const m = TokenKind.markup;
  const t = TokenKind.type;
  const f = TokenKind.function;
  const key = TokenKind.key;
  const h = TokenKind.heading;

  test('C-like code: preprocessor, types, calls and addresses', () async {
    expect(
      await _tokens(
        'a.c',
        '#include <stdio.h>\nint main() { return 0; } // done',
      ),
      [
        (k, '#include'),
        (s, '<stdio.h>'),
        (t, 'int'),
        (f, 'main'),
        (k, 'return'),
        (n, '0'),
        (c, '// done'),
      ],
    );
    expect(
      await _tokens(
        'a.dart',
        "final Uri u = parse('http://x/#a'); /* a\nb */ http://y.z/q",
      ),
      [
        (k, 'final'),
        (t, 'Uri'),
        (f, 'parse'),
        (s, "'http://x/#a'"),
        (c, '/* a\nb */'),
      ],
    );
  });

  test('a Rust lifetime does not start a string', () async {
    expect(await _tokens('a.rs', "fn a<'a>(x: &'a str) { 'y' }"), [
      (k, 'fn'),
      (t, 'str'),
      (s, "'y'"),
    ]);
  });

  test('Python and shell comments', () async {
    expect(await _tokens('a.py', 'def go(x):  # why\n  """Doc\n# in"""'), [
      (k, 'def'),
      (f, 'go'),
      (c, '# why'),
      (s, '"""Doc\n# in"""'),
    ]);
    expect(await _tokens('a.sh', r'echo $# ${#a} page#2 # note'), [
      (key, r'$#'),
      (key, r'${#a}'),
      (c, '# note'),
    ]);
  });

  test('markup: tags, attributes, and apostrophes in text', () async {
    expect(
      await _tokens(
        'a.html',
        "<a href=\"//x.y/#z\">don't stop, isn't</a><!-- n -->",
      ),
      [
        (m, '<a'),
        (key, 'href'),
        (s, '"//x.y/#z"'),
        (m, '>'),
        (m, '</a'),
        (m, '>'),
        (c, '<!-- n -->'),
      ],
    );
  });

  test('CSS tells a colour from an id selector', () async {
    expect(
      await _tokens(
        'a.css',
        '#add:hover { color: #fff; width: 2px }\n'
            'a { background: url(//x.y/i.png) }',
      ),
      [
        (m, '#add'),
        (m, 'hover'),
        (key, 'color'),
        (n, '#fff'),
        (key, 'width'),
        (n, '2px'),
        (m, 'a'),
        (key, 'background'),
        (f, 'url'),
      ],
    );
  });

  test('keys and values in data files', () async {
    expect(await _tokens('a.json', '{"url": "http://x", "n": -2, "b": true}'), [
      (key, '"url"'),
      (s, '"http://x"'),
      (key, '"n"'),
      (n, '-2'),
      (key, '"b"'),
      (k, 'true'),
    ]);
    expect(
      await _tokens('a.yaml', "- name: it's here # c\n  link: http://x/#a"),
      [(key, 'name'), (c, '# c'), (key, 'link')],
    );
    expect(await _tokens('a.toml', '[tool.x]\nsize = 3 # c\nat = "#1"'), [
      (h, '[tool.x]'),
      (key, 'size'),
      (n, '3'),
      (c, '# c'),
      (key, 'at'),
      (s, '"#1"'),
    ]);
    expect(await _tokens('a.ini', '; c\n[main]\ncolour=#fff'), [
      (c, '; c'),
      (h, '[main]'),
      (key, 'colour'),
    ]);
  });

  test('SQL keywords in any case', () async {
    expect(
      await _tokens('a.sql', "SELECT count(*) from t where a = '--x'; -- c"),
      [
        (k, 'SELECT'),
        (f, 'count'),
        (k, 'from'),
        (k, 'where'),
        (s, "'--x'"),
        (c, '-- c'),
      ],
    );
  });

  test('Markdown headings, lists, code and links', () async {
    expect(
      await _tokens(
        'a.md',
        '# Title\n- see [here](http://x/#a) and `#no`\n```\n# not\n```\nC#',
      ),
      [
        (h, '# Title'),
        (k, '-'),
        (f, '[here]'),
        (key, '(http://x/#a)'),
        (s, '`#no`'),
        (s, '```\n# not\n```'),
      ],
    );
  });

  test('colouring stops at 15,000 tokens', () async {
    final tokens = await _tokens('a.dart', 'x = 1;\n' * 16000);
    expect(tokens, hasLength(15000));
  });

  test('every colour is distinct and readable (WCAG AA)', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance();
      final y = b.computeLuminance();
      return (math.max(x, y) + .05) / (math.min(x, y) + .05);
    }

    for (final brightness in Brightness.values) {
      final colors = portaTheme(brightness).colorScheme;
      for (final kind in TokenKind.values) {
        for (final surface in [colors.surface, colors.surfaceContainer]) {
          expect(
            contrast(codeColour(kind, brightness), surface),
            greaterThanOrEqualTo(4.5),
            reason: '${kind.name} in ${brightness.name}',
          );
        }
      }
      expect({
        for (final kind in TokenKind.values) codeColour(kind, brightness),
      }, hasLength(TokenKind.values.length));
    }
  });

  testWidgets('the viewer paints tokens with the palette', (tester) async {
    const content = DocumentContent(
      text: 'if x',
      tokens: [TextToken(0, 2, TokenKind.keyword)],
    );
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: portaTheme(brightness),
          home: const Scaffold(
            body: TextDocumentView(
              content: content,
              textSize: 16,
              wrap: true,
              showSearch: false,
              monospace: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final span = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!;
      final keyword = span.children!.first as TextSpan;
      expect(keyword.text, 'if');
      expect(keyword.style!.color, codeColour(TokenKind.keyword, brightness));
    }
  });
}
