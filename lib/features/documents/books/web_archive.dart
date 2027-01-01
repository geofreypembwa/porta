/// A saved web page (MHTML): the words of its page. Pictures, styles and
/// scripts saved with it are left unread, and nothing is fetched.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../../../shared/decode_text.dart';
import '../formats/markdown.dart';
import '../simple/compound_file.dart';
import 'book.dart';
import 'fb2.dart' show decodeWindows1251;
import 'html_blocks.dart';

const _maxPageBytes = 8 * 1024 * 1024;
const _maxParts = 10000;

final _blank = RegExp(r'\r?\n\r?\n');

class _Part {
  _Part(String source) {
    final end = _blank.firstMatch(source);
    final head = end == null ? source : source.substring(0, end.start);
    body = end == null ? '' : source.substring(end.end);
    String? name;
    for (final line in const LineSplitter().convert(head)) {
      if (line.startsWith(' ') || line.startsWith('\t')) {
        // A long value carries on to the next line.
        if (name != null && headers[name]!.length < 4000) {
          headers[name] = '${headers[name]} ${line.trim()}';
        }
        continue;
      }
      final colon = line.indexOf(':');
      if (colon <= 0) continue;
      name = line.substring(0, colon).trim().toLowerCase();
      headers[name] = line.substring(colon + 1).trim();
    }
  }

  final headers = <String, String>{};
  late final String body;

  String get type =>
      (headers['content-type'] ?? '').split(';').first.trim().toLowerCase();

  String? parameter(String name) => RegExp(
    '$name\\s*=\\s*"?([^";]+)',
    caseSensitive: false,
  ).firstMatch(headers['content-type'] ?? '')?.group(1)?.trim();

  /// Its words, unpacked from the way they were sent.
  String get text {
    final Uint8List bytes;
    switch (headers['content-transfer-encoding']?.toLowerCase()) {
      case 'base64':
        try {
          bytes = base64.decode(body.replaceAll(RegExp(r'\s'), ''));
        } on FormatException {
          failSimple();
        }
      case 'quoted-printable':
        bytes = _unquote(body);
      default:
        bytes = latin1.encode(body);
    }
    return switch (parameter('charset')?.toLowerCase()) {
      'utf-8' => utf8.decode(bytes, allowMalformed: true),
      'windows-1251' => decodeWindows1251(bytes),
      'windows-1252' || 'iso-8859-1' || 'us-ascii' => String.fromCharCodes([
        for (final byte in bytes) windows1252(byte),
      ]),
      _ => decodeText(bytes).text,
    };
  }
}

int _hex(int code) => switch (code) {
  >= 0x30 && <= 0x39 => code - 0x30,
  >= 0x41 && <= 0x46 => code - 0x37,
  >= 0x61 && <= 0x66 => code - 0x57,
  _ => -1,
};

/// Quoted-printable: "=C3" is a byte, and "=" at a line's end joins lines.
Uint8List _unquote(String body) {
  final out = BytesBuilder(copy: false);
  final codes = body.codeUnits;
  var i = 0;
  while (i < codes.length) {
    final code = codes[i++];
    if (code != 0x3d) {
      out.addByte(code & 0xff);
      continue;
    }
    if (i < codes.length && codes[i] == 0x0a) {
      i++;
    } else if (i + 1 < codes.length &&
        codes[i] == 0x0d &&
        codes[i + 1] == 0x0a) {
      i += 2;
    } else if (i + 1 < codes.length &&
        _hex(codes[i]) >= 0 &&
        _hex(codes[i + 1]) >= 0) {
      out.addByte(_hex(codes[i]) * 16 + _hex(codes[i + 1]));
      i += 2;
    } else {
      out.addByte(code);
    }
  }
  return out.takeBytes();
}

Book readWebArchive(Uint8List bytes) => readSimple(() {
  final whole = _Part(latin1.decode(bytes));
  var parts = [whole];
  if (whole.type.startsWith('multipart/')) {
    final boundary = whole.parameter('boundary') ?? failSimple();
    final pieces = whole.body.split('--$boundary');
    if (pieces.length > _maxParts) failSimple(SimpleViewProblem.tooLarge);
    parts = [
      // What stands before the first mark and after the last is not a part.
      for (final piece in pieces.skip(1))
        if (!piece.startsWith('--')) _Part(piece.trimLeft()),
    ];
  }
  final page =
      parts
          .where((p) => p.type == 'text/html' || p.type.endsWith('xhtml+xml'))
          .firstOrNull ??
      parts.where((p) => p.type == 'text/plain').firstOrNull ??
      failSimple();
  if (page.body.length > _maxPageBytes) failSimple(SimpleViewProblem.tooLarge);

  final book = BookBuilder();
  book.add(
    null,
    page.type == 'text/plain'
        ? [
            for (final line in const LineSplitter().convert(page.text))
              if (line.trim().isNotEmpty)
                Block(BlockKind.paragraph, runs: [Run(line.trim())]),
          ]
        : htmlBlocks(page.text),
  );
  return book.build();
});
