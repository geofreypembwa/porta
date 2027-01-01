import 'dart:isolate';
import 'dart:math' as math;

import '../files/file_access.dart';
import 'formats/info_cards.dart';
import 'formats/markdown.dart';
import 'simple/package_text.dart';
import 'simple/rtf_text.dart';
import 'simple/slide_text.dart';
import 'simple/word_text.dart';
import 'spreadsheet/delimited_reader.dart' show decodeText;
import 'static_html.dart';
import 'text_format.dart';

/// The largest HTML file, whose preview is built all at once.
const documentByteLimit = 512 * 1024;

/// The largest text or code file, which is drawn a piece at a time.
const textByteLimit = 4 * 1024 * 1024;

/// The largest file whose words are taken out, most of which is often
/// pictures.
const extractedByteLimit = 64 * 1024 * 1024;

int textLimitFor(TextFormat format) => format.extracted
    ? extractedByteLimit
    : format == TextFormat.html
    ? documentByteLimit
    : textByteLimit;

/// [text] in pieces small enough to lay out one at a time: runs of whole
/// lines, and a very long line cut near a space or a comma. A piece leaves
/// out the line break that ends it.
List<({int start, int end})> textPieces(
  String text, {
  int maxLength = 2000,
  int maxLines = 40,
}) {
  final pieces = <({int start, int end})>[];
  var start = 0;
  var at = 0;
  var lines = 0;
  while (at < text.length) {
    final found = text.indexOf('\n', at);
    final end = found < 0 ? text.length : found;
    if (end - at > maxLength) {
      if (at > start) pieces.add((start: start, end: at - 1));
      while (end - at > maxLength) {
        var cut = at + maxLength;
        for (var i = cut; i > at + maxLength ~/ 2; i--) {
          if (' ,;}>'.contains(text[i - 1])) {
            cut = i;
            break;
          }
        }
        // Not between the two halves of one character.
        if (text.codeUnitAt(cut - 1) & 0xfc00 == 0xd800) cut--;
        pieces.add((start: at, end: cut));
        at = cut;
      }
      start = at;
      lines = 0;
    }
    lines++;
    if (lines >= maxLines || end - start >= maxLength || end == text.length) {
      pieces.add((start: start, end: end));
      start = end + 1;
      lines = 0;
    }
    at = end + 1;
  }
  if (pieces.isEmpty || start < text.length) {
    pieces.add((start: math.min(start, text.length), end: text.length));
  }
  return pieces;
}

class DocumentContent {
  const DocumentContent({
    required this.text,
    required this.tokens,
    this.preview,
    this.blocks = const [],
    this.cards = const [],
    this.encoding = 'UTF-8',
  });

  /// A Markdown file's blocks.
  final List<Block> blocks;

  /// The contacts or events of a vCard or calendar file.
  final List<InfoCard> cards;

  final String text;

  /// How the bytes were decoded: UTF-8, UTF-16 LE/BE (with a byte-order
  /// mark) or Latin-1 when the file is not valid UTF-8.
  final String encoding;

  int get lineCount => '\n'.allMatches(text).length + 1;
  final List<TextToken> tokens;
  final StaticHtml? preview;

  static Future<DocumentContent> load(
    SelectedFile file,
    TextFormat format,
  ) async {
    final limit = textLimitFor(format);
    final length = file.details.byteLength;
    if (length != null && length > limit) {
      throw const FileReadException(FileReadFailure.tooLarge);
    }
    final bytes = await file.access.readAll(maxBytes: limit);
    final extension = file.details.extension;
    return Isolate.run(() {
      if (format.extracted) {
        return DocumentContent(
          text: switch (format) {
            TextFormat.word97 => wordText(bytes),
            TextFormat.slides97 => slideText(bytes),
            TextFormat.rich => rtfText(bytes),
            TextFormat.openText ||
            TextFormat.openSlides => openDocumentText(bytes),
            TextFormat.wordPackage => wordPackageText(bytes),
            _ => slidesPackageText(bytes),
          },
          tokens: const [],
        );
      }
      final decoded = decodeText(bytes);
      final text = decoded.text;
      if (text.contains('\u0000')) {
        throw const FormatException('Binary content');
      }
      return DocumentContent(
        text: text,
        tokens: _tokenize(text, format, extension),
        preview: format == TextFormat.html ? parseStaticHtml(text) : null,
        blocks: format == TextFormat.markdown ? parseMarkdown(text) : const [],
        cards: switch (format) {
          TextFormat.contacts => parseContacts(text),
          TextFormat.calendar => parseCalendar(text),
          _ => const [],
        },
        encoding: decoded.encoding,
      );
    });
  }
}

enum TokenKind {
  string,
  number,
  keyword,
  comment,
  markup,
  type,
  function,
  key,
  heading,
}

class TextToken {
  const TextToken(this.start, this.end, this.kind);

  final int start;
  final int end;
  final TokenKind kind;
}

/// One alternative of a family's scanner. A rule without a kind consumes text
/// so that later rules cannot match inside it. Patterns must not contain
/// capturing groups: the group number says which rule matched.
typedef _Rule = (TokenKind?, String);

const _tokenLimit = 15000;

List<TextToken> _tokenize(String text, TextFormat format, String? extension) {
  final rules = switch (format) {
    TextFormat.plain || TextFormat.contacts || TextFormat.calendar => null,
    TextFormat.markdown => _markdownRules,
    TextFormat.html || TextFormat.xml => _markupRules,
    TextFormat.json => _jsonRules,
    TextFormat.source => switch (extension) {
      'py' || 'rb' => _scriptRules,
      'sh' || 'bash' => _shellRules,
      'css' => _cssRules,
      'sql' => _sqlRules,
      'json' || 'jsonl' => _jsonRules,
      'yaml' || 'yml' => _yamlRules,
      'toml' => _tomlRules,
      'ini' || 'conf' || 'cfg' || 'properties' => _iniRules,
      'rs' => _rustRules,
      _ => _cRules,
    },
    // Taken-out words are not coloured.
    _ => null,
  };
  if (rules == null) return const [];
  final pattern = RegExp(
    rules.map((rule) => '(${rule.$2})').join('|'),
    multiLine: true,
    caseSensitive: !identical(rules, _sqlRules),
  );
  TextToken? token(RegExpMatch match) {
    for (var index = 0; index < rules.length; index++) {
      if (match[index + 1] == null) continue;
      final kind = rules[index].$1;
      return kind == null ? null : TextToken(match.start, match.end, kind);
    }
    return null;
  }

  return pattern
      .allMatches(text)
      .map(token)
      .nonNulls
      .take(_tokenLimit)
      .toList();
}

// With multiLine, `$` is the end of a line, so the end of the text is spelled
// `(?![\s\S])`.
const _blockComment = r'/\*[\s\S]*?(?:\*/|(?![\s\S]))';
const _markupComment = r'<!--[\s\S]*?(?:-->|(?![\s\S]))';
const _doubleQuoted = r'"(?:\\.|[^"\\\n])*"';
const _singleQuoted = r"'(?:\\.|[^'\\\n])*'";
const _tripleDouble = r'"""[\s\S]*?(?:"""|(?![\s\S]))';
const _tripleSingle = r"'''[\s\S]*?(?:'''|(?![\s\S]))";
const _number =
    r'\b(?:0[xX][\da-fA-F_]+|0[bB][01_]+|'
    r'\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)[uUlLfFn]{0,3}\b';

/// An address outside quotes, whose `//` or `#` is not a comment.
const _url = r'''\b[a-zA-Z][\w+.-]{0,30}://[^\s"'`<>]*''';

const _typeName = r'\b[A-Z](?:\w*[a-z]\w*)?\b';
const _call = r'\b[A-Za-z_]\w*(?=\()';
const _word = r'[A-Za-z_$][\w$]*';

const _markupRules = <_Rule>[
  (TokenKind.comment, _markupComment),
  (null, r'<!\[CDATA\[[\s\S]*?(?:\]\]>|(?![\s\S]))'),
  (TokenKind.markup, r'<[!?/]?[A-Za-z_][\w:.-]*|[/?]?>'),
  (TokenKind.string, r'''(?<==[ \t]{0,8})(?:"[^"\n]*"|'[^'\n]*')'''),
  (TokenKind.key, r'''(?<=\s)[\w:@.-]+(?=[ \t]{0,8}=[ \t]{0,8}["'])'''),
];

const _cTail = <_Rule>[
  (TokenKind.type, r'@[A-Za-z_]\w*'),
  (TokenKind.number, _number),
  (
    TokenKind.keyword,
    r'\b(?:abstract|as|async|await|base|break|case|catch|chan|class|const|'
        r'constexpr|continue|crate|data|default|defer|delete|do|else|enum|'
        r'export|extends|extension|extern|false|final|finally|fn|for|from|fun|'
        r'func|function|go|goto|guard|if|impl|implements|import|in|'
        r'instanceof|interface|internal|is|late|let|loop|match|mixin|mod|'
        r'move|mut|namespace|new|nil|null|nullptr|object|of|open|operator|'
        r'override|package|private|protected|pub|public|range|readonly|ref|'
        r'required|return|sealed|select|self|sizeof|static|struct|super|'
        r'switch|template|this|throw|throws|trait|true|try|type|typedef|'
        r'typeof|union|unsafe|use|using|val|var|virtual|volatile|when|where|'
        r'while|with|yield)\b',
  ),
  (
    TokenKind.type,
    r'\b(?:any|bool|boolean|byte|char|double|dynamic|float|int|long|never|'
        r'num|number|short|signed|size_t|str|string|unsigned|usize|isize|'
        r'void|[iuf](?:8|16|32|64))\b',
  ),
  (TokenKind.type, _typeName),
  (TokenKind.function, _call),
  (null, _word),
];

const _cComments = <_Rule>[
  (null, _url),
  (TokenKind.comment, r'//[^\n]*'),
  (TokenKind.comment, _blockComment),
];

const _cRules = <_Rule>[
  ..._cComments,
  (
    TokenKind.keyword,
    r'^[ \t]*#[ \t]*(?:include|import|define|undef|ifdef|ifndef|if|elif|'
        r'else|endif|pragma|error|warning|region|endregion)\b',
  ),
  (TokenKind.string, r'(?<=#[ \t]{0,8}include[ \t]{0,8})<[^>\n]*>'),
  (TokenKind.string, _tripleDouble),
  (TokenKind.string, _tripleSingle),
  (TokenKind.string, _doubleQuoted),
  (TokenKind.string, _singleQuoted),
  (TokenKind.string, r'`(?:\\.|[^`\\])*(?:`|(?![\s\S]))'),
  ..._cTail,
];

// A single quote in Rust also starts a lifetime, so only a character literal
// counts.
const _rustRules = <_Rule>[
  ..._cComments,
  (TokenKind.string, _doubleQuoted),
  (TokenKind.string, r"'(?:\\[^'\n]{1,8}|[^'\\\n])'"),
  ..._cTail,
];

const _scriptKeywords =
    r'\b(?:alias|and|as|assert|async|await|begin|break|case|class|continue|'
    r'declare|def|del|do|done|elif|else|elsif|end|ensure|esac|except|exit|'
    r'export|False|false|fi|finally|for|from|function|global|if|import|in|is|'
    r'lambda|local|module|nil|None|nonlocal|not|or|pass|raise|readonly|'
    r'require|rescue|return|self|set|shift|source|then|True|true|try|unless|'
    r'until|when|while|with|yield)\b';

const _scriptRules = <_Rule>[
  (null, _url),
  (TokenKind.comment, r'#[^\n]*'),
  (TokenKind.string, _tripleDouble),
  (TokenKind.string, _tripleSingle),
  (TokenKind.string, _doubleQuoted),
  (TokenKind.string, _singleQuoted),
  (TokenKind.type, r'^[ \t]*@[A-Za-z_][\w.]*'),
  (TokenKind.number, _number),
  (TokenKind.keyword, _scriptKeywords),
  (TokenKind.type, _typeName),
  (TokenKind.function, _call),
  (null, _word),
];

// `#` starts a shell comment only at the start of a word, not in `$#`,
// `${#list}` or `page#part`.
const _shellRules = <_Rule>[
  (null, r'\\.'),
  (null, _url),
  (TokenKind.key, r'\$(?:\{[^}\n]*\}|\w+|[#?@*!$-])'),
  (TokenKind.comment, r'(?<![^\s;&|()])#[^\n]*'),
  (TokenKind.string, _doubleQuoted),
  (TokenKind.string, r"'[^'\n]*'"),
  (TokenKind.number, _number),
  (TokenKind.function, r'(?<![\w-])[A-Za-z_][\w-]*(?=[ \t]*\(\))'),
  (null, r'--?[A-Za-z][\w-]*'),
  (TokenKind.keyword, _scriptKeywords),
  (null, r'[A-Za-z_][\w#-]*'),
];

// `#fff` is a colour unless a `{` follows, which makes it an id selector.
const _cssRules = <_Rule>[
  (TokenKind.comment, _blockComment),
  (TokenKind.string, _doubleQuoted),
  (TokenKind.string, _singleQuoted),
  (TokenKind.keyword, r'@[\w-]+|!important\b'),
  (TokenKind.number, r'#[\da-fA-F]{3,8}(?![\w-])(?![^;{}]{0,200}\{)'),
  (TokenKind.number, r'(?<![\w#.-])-?(?:\d*\.)?\d+(?:[a-zA-Z]+\b|%)?'),
  (TokenKind.function, r'(?<![\w-])[A-Za-z-][\w-]*(?=\()'),
  (
    TokenKind.key,
    r'(?<![\w.#-])-{0,2}[A-Za-z][\w-]*(?=[ \t]*:(?![^;{}\n]{0,200}\{))',
  ),
  (TokenKind.markup, r'[.#]?-?[A-Za-z_][\w-]{0,80}(?=[^;{}]{0,200}\{)'),
  (null, r'#?[\w-]+'),
];

const _sqlRules = <_Rule>[
  (TokenKind.comment, r'--[^\n]*'),
  (TokenKind.comment, _blockComment),
  (TokenKind.string, r"'(?:''|[^'\n])*'"),
  (null, r'"[^"\n]*"|`[^`\n]*`'),
  (TokenKind.number, _number),
  (
    TokenKind.keyword,
    r'\b(?:add|all|alter|and|as|asc|begin|between|by|case|check|column|commit|'
        r'constraint|create|cross|default|delete|desc|distinct|drop|else|end|'
        r'exists|foreign|from|full|group|having|if|in|index|inner|insert|into|'
        r'is|join|key|left|like|limit|not|null|offset|on|or|order|outer|'
        r'primary|references|right|rollback|select|set|table|then|transaction|'
        r'trigger|union|unique|update|values|view|when|where|with)\b',
  ),
  (
    TokenKind.type,
    r'\b(?:bigint|blob|boolean|char|date|datetime|decimal|double|float|int|'
        r'integer|numeric|real|serial|smallint|text|time|timestamp|uuid|'
        r'varchar)\b',
  ),
  (TokenKind.function, _call),
  (null, r'\w+'),
];

const _literal = r'(?<![\w.-])(?:true|false|null)(?![\w.-])';
const _plainNumber =
    r'(?<![\w.-])[+-]?\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?(?![\w.-])';
const _quotedKey = '(?:$_doubleQuoted|$_singleQuoted)';

const _jsonRules = <_Rule>[
  (TokenKind.key, '$_doubleQuoted(?=\\s*:)'),
  (TokenKind.string, _doubleQuoted),
  (TokenKind.comment, r'//[^\n]*'),
  (TokenKind.comment, _blockComment),
  (TokenKind.number, _plainNumber),
  (TokenKind.keyword, _literal),
  (null, r'\w+'),
];

const _yamlRules = <_Rule>[
  (null, _url),
  (TokenKind.comment, r'(?<!\S)#[^\n]*'),
  (TokenKind.key, '(?<![\\w])$_quotedKey(?=[ \\t]*:)'),
  (
    TokenKind.key,
    r'''(?<=^[ \t]{0,100}(?:-[ \t]{1,8}){0,4})[^\s#'"{}\[\]&*!|>%@`-]'''
        r'[^:#\n]*(?=:(?:[ \t]|$))',
  ),
  // An apostrophe inside a word does not open a string.
  (TokenKind.string, '(?<!\\w)$_quotedKey'),
  (TokenKind.number, _plainNumber),
  (TokenKind.keyword, _literal),
  (null, r'\w+'),
];

const _section = r'^[ \t]*\[\[?[^\[\]\n,]*\]\]?(?=[ \t]*(?:[#;]|$))';

const _tomlRules = <_Rule>[
  (TokenKind.heading, _section),
  (TokenKind.comment, r'#[^\n]*'),
  (TokenKind.key, '(?:$_quotedKey|(?<![\\w.-])[\\w.-]+)(?=[ \\t]*=)'),
  (TokenKind.string, _tripleDouble),
  (TokenKind.string, _tripleSingle),
  (TokenKind.string, _doubleQuoted),
  (TokenKind.string, _singleQuoted),
  (null, r'\d{4}-\d\d-\d\d[\w:.+-]*'),
  (TokenKind.number, _plainNumber),
  (TokenKind.keyword, _literal),
  (null, r'[\w-]+'),
];

// A `#` or `;` inside a value (a colour, a path list) is not a comment.
const _iniRules = <_Rule>[
  (null, _url),
  (TokenKind.heading, _section),
  (TokenKind.comment, r'^[ \t]*[#;!][^\n]*'),
  (TokenKind.comment, r'(?<=[ \t])[#;](?=[ \t])[^\n]*'),
  (TokenKind.key, r'''(?<=^[ \t]{0,100})[^\s=:#;!\[\]"'][^=:\n]*(?=[=:])'''),
  (TokenKind.string, '(?<!\\w)$_quotedKey'),
  (TokenKind.number, _plainNumber),
  (TokenKind.keyword, _literal),
  (null, r'\w+'),
];

const _markdownRules = <_Rule>[
  (TokenKind.comment, _markupComment),
  (TokenKind.string, r'^[ \t]*```[\s\S]*?(?:^[ \t]*```|(?![\s\S]))'),
  (TokenKind.string, r'^[ \t]*~~~[\s\S]*?(?:^[ \t]*~~~|(?![\s\S]))'),
  (TokenKind.heading, r'^#{1,6}(?:[ \t][^\n]*|$)'),
  (TokenKind.comment, r'^[ \t]*>[^\n]*'),
  (TokenKind.keyword, r'^[ \t]*(?:[-*+]|\d{1,9}[.)])(?=[ \t])'),
  (TokenKind.string, r'`[^`\n]+`'),
  (TokenKind.function, r'!?\[[^\[\]\n]{0,300}\](?=[(\[])'),
  (TokenKind.key, r'(?<=\])\([^()\s]*(?:[ \t]+"[^"\n]*")?\)'),
  (null, _url),
];
