import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'sheet_model.dart';

const delimitedMaxBytes = 32 << 20;
const delimitedMaxCells = 1000000;

/// Text decoded from a file, with how it was decoded.
class DecodedText {
  const DecodedText(this.text, this.encoding);
  final String text;

  /// "UTF-8", "UTF-16 LE", "UTF-16 BE" or "Latin-1".
  final String encoding;
}

/// Decodes UTF-8 (with or without a byte-order mark) and UTF-16 with a
/// byte-order mark. Bytes that are not valid UTF-8 are decoded as Latin-1
/// and reported, never silently dropped.
DecodedText decodeText(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe) {
    return DecodedText(_utf16(bytes, 2, little: true), 'UTF-16 LE');
  }
  if (bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff) {
    return DecodedText(_utf16(bytes, 2, little: false), 'UTF-16 BE');
  }
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf
      ? 3
      : 0;
  try {
    return DecodedText(
      utf8.decode(Uint8List.sublistView(bytes, start)),
      'UTF-8',
    );
  } on FormatException {
    return DecodedText(
      latin1.decode(Uint8List.sublistView(bytes, start)),
      'Latin-1',
    );
  }
}

String _utf16(Uint8List bytes, int start, {required bool little}) {
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    units.add(
      little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    );
  }
  return String.fromCharCodes(units);
}

/// Picks the delimiter for [text]: tab for `.tsv` and `.tab`, otherwise the
/// most consistent of comma, semicolon and tab across the first lines.
String detectDelimiter(String text, {String? extension}) {
  if (extension == 'tsv' || extension == 'tab') return '\t';
  final sample = text.length > 8192 ? text.substring(0, 8192) : text;
  var best = ',';
  var bestScore = -1;
  for (final candidate in const [',', ';', '\t', '|']) {
    final counts = <int>[];
    var quoted = false;
    var count = 0;
    for (var i = 0; i < sample.length && counts.length < 20; i++) {
      final char = sample[i];
      if (char == '"') quoted = !quoted;
      if (quoted) continue;
      if (char == candidate) count++;
      if (char == '\n') {
        counts.add(count);
        count = 0;
      }
    }
    if (count > 0) counts.add(count);
    if (counts.isEmpty || counts.first == 0) continue;
    // Consistent counts across lines score higher than a large total.
    final consistent = counts.where((c) => c == counts.first).length;
    final score = consistent * 1000 + counts.first;
    if (score > bestScore) {
      bestScore = score;
      best = candidate;
    }
  }
  return best;
}

/// The table read from delimited text. Values are kept exactly as written:
/// "007" stays "007", and "=1+1" is text, never a formula.
class DelimitedTable {
  const DelimitedTable(this.sheet, this.delimiter, this.encoding);
  final Worksheet sheet;
  final String delimiter;
  final String encoding;
}

Future<DelimitedTable> readDelimited(
  Uint8List bytes, {
  String? extension,
  String? delimiter,
}) => Isolate.run(
  () => readDelimitedSync(bytes, extension: extension, delimiter: delimiter),
);

DelimitedTable readDelimitedSync(
  Uint8List bytes, {
  String? extension,
  String? delimiter,
}) {
  final decoded = decodeText(bytes);
  final text = decoded.text;
  final separator = delimiter ?? detectDelimiter(text, extension: extension);
  final cells = <int, SheetCell>{};
  final notices = <String>[];
  var row = 0;
  var column = 0;
  var partial = false;
  final field = StringBuffer();
  var quoted = false;
  var fieldStarted = false;
  final widest = <int, int>{};

  void endField() {
    final value = field.toString();
    if (value.isNotEmpty) {
      if (cells.length >= delimitedMaxCells) {
        partial = true;
      } else if (column < maxColumns && row < maxRows) {
        cells[cellKey(row, column)] = SheetCell(
          text: value,
          kind: CellKind.text,
        );
        final length = value.length > 60 ? 60 : value.length;
        if ((widest[column] ?? 0) < length) widest[column] = length;
      }
    }
    field.clear();
    fieldStarted = false;
    column++;
  }

  for (var i = 0; i < text.length && !partial; i++) {
    final char = text[i];
    if (quoted) {
      if (char == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        field.write(char);
      }
      continue;
    }
    if (char == '"' && !fieldStarted) {
      quoted = true;
      fieldStarted = true;
    } else if (char == separator) {
      endField();
    } else if (char == '\r' || char == '\n') {
      if (char == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      endField();
      row++;
      column = 0;
    } else {
      field.write(char);
      fieldStarted = true;
    }
  }
  if (field.isNotEmpty || fieldStarted) endField();
  if (quoted) {
    notices.add(
      'The file ends inside a quoted value. The last value may be incomplete.',
    );
  }
  if (partial) {
    notices.add('Only the first $delimitedMaxCells values are shown.');
  }
  if (decoded.encoding == 'Latin-1') {
    notices.add(
      'This file is not valid UTF-8, so it was read as Latin-1. Some characters may look wrong.',
    );
  }
  final widths = {
    for (final MapEntry(:key, :value) in widest.entries)
      if (value > 8) key: (value * 7.5 + 12).clamp(64, 480).toDouble(),
  };
  return DelimitedTable(
    Worksheet(
      name: 'Table',
      cells: cells,
      styles: const [CellStyle(align: CellAlign.left)],
      columnWidths: widths,
      notices: notices,
      partial: partial,
    ),
    separator,
    decoded.encoding,
  );
}
