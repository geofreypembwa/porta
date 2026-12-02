import 'dart:isolate';

import '../files/file_access.dart';
import 'spreadsheet/delimited_reader.dart' show decodeText;
import 'static_html.dart';
import 'text_format.dart';

const documentByteLimit = 512 * 1024;

class DocumentContent {
  const DocumentContent({
    required this.text,
    required this.tokens,
    this.preview,
    this.encoding = 'UTF-8',
  });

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
    final limit = file.details.byteLength;
    if (limit != null && limit > documentByteLimit) {
      throw const FileReadException(FileReadFailure.tooLarge);
    }
    final bytes = await file.access.readAll(maxBytes: documentByteLimit);
    return Isolate.run(() {
      final decoded = decodeText(bytes);
      final text = decoded.text;
      if (text.contains('\u0000')) {
        throw const FormatException('Binary content');
      }
      return DocumentContent(
        text: text,
        tokens: _tokenize(text, format),
        preview: format == TextFormat.html ? parseStaticHtml(text) : null,
        encoding: decoded.encoding,
      );
    });
  }
}

enum TokenKind { string, number, keyword, comment, markup }

class TextToken {
  const TextToken(this.start, this.end, this.kind);

  final int start;
  final int end;
  final TokenKind kind;
}

final _markupTokens = RegExp(
  r'''(<!--[\s\S]*?(?:-->|$))|(<\/?[\w:.-]+|\/>|>)|("(?:[^"\n])*"|'(?:[^'\n])*')''',
);
final _codeTokens = RegExp(
  r'''(//[^\n]*|/\*[\s\S]*?(?:\*/|$)|#[^\n]*)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\b\d+(?:\.\d+)?\b)|(\b(?:async|await|break|case|class|const|continue|def|else|enum|export|false|final|fn|for|from|function|if|import|in|let|match|new|null|public|return|static|struct|switch|throw|true|try|var|void|while)\b)''',
);

List<TextToken> _tokenize(String text, TextFormat format) {
  if (format == TextFormat.plain) return const [];
  final markup = format == TextFormat.html || format == TextFormat.xml;
  final pattern = markup ? _markupTokens : _codeTokens;
  final kinds = markup
      ? const [TokenKind.comment, TokenKind.markup, TokenKind.string]
      : const [
          TokenKind.comment,
          TokenKind.string,
          TokenKind.number,
          TokenKind.keyword,
        ];
  final tokens = <TextToken>[];
  for (final match in pattern.allMatches(text).take(15000)) {
    for (var index = 0; index < kinds.length; index++) {
      if (match[index + 1] != null) {
        tokens.add(TextToken(match.start, match.end, kinds[index]));
        break;
      }
    }
  }
  return tokens;
}
