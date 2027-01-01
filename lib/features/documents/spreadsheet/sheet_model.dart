/// The read-only model behind PORTA's spreadsheet grid. It is sparse: only
/// cells that exist in the file are stored, so a sheet with one value in
/// XFD1048576 costs one entry, not a dense matrix.
library;

import 'dart:math' as math;

const maxColumns = 16384;
const maxRows = 1048576;

/// Default sizes in logical pixels at 100 % zoom, close to Excel's.
const defaultColumnWidth = 64.0;
const defaultRowHeight = 20.0;

enum CellKind { number, text, boolean, error, date }

enum CellAlign { general, left, center, right }

class CellStyle {
  const CellStyle({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.wrap = false,
    this.align = CellAlign.general,
    this.fill,
    this.color,
    this.fontSize,
    this.formatCode = 'General',
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool wrap;
  final CellAlign align;

  /// ARGB colours from the file, or null for none.
  final int? fill;
  final int? color;

  /// Points, as stored in the file.
  final double? fontSize;
  final String formatCode;

  static const plain = CellStyle();
}

class SheetCell {
  const SheetCell({
    required this.text,
    required this.kind,
    this.raw,
    this.formula,
    this.style = 0,
  });

  /// The value as the file's number format displays it.
  final String text;
  final CellKind kind;

  /// The stored value when it differs from [text], such as the serial number
  /// behind a date or the full precision of a rounded number.
  final String? raw;

  /// The formula, without its leading "=". A formula with an empty [text]
  /// had no saved result.
  final String? formula;
  final int style;
}

class CellRange {
  const CellRange(this.top, this.left, this.bottom, this.right);

  final int top;
  final int left;
  final int bottom;
  final int right;

  bool contains(int row, int column) =>
      row >= top && row <= bottom && column >= left && column <= right;
}

int cellKey(int row, int column) => row * maxColumns + column;
int keyRow(int key) => key ~/ maxColumns;
int keyColumn(int key) => key % maxColumns;

/// "A", "B", … "Z", "AA" for a zero-based column.
String columnName(int column) {
  final buffer = StringBuffer();
  var value = column + 1;
  while (value > 0) {
    final remainder = (value - 1) % 26;
    buffer.write(String.fromCharCode(65 + remainder));
    value = (value - 1) ~/ 26;
  }
  return buffer.toString().split('').reversed.join();
}

String cellAddress(int row, int column) => '${columnName(column)}${row + 1}';

final _address = RegExp(r'^\$?([A-Za-z]{1,3})\$?([0-9]{1,7})$');

/// Parses "B12" into a zero-based (row, column), or null when it is not a
/// valid cell address.
(int, int)? parseCellAddress(String text) {
  final match = _address.firstMatch(text.trim());
  if (match == null) return null;
  var column = 0;
  for (final unit in match[1]!.toUpperCase().codeUnits) {
    column = column * 26 + unit - 64;
  }
  final row = int.parse(match[2]!);
  if (column < 1 || column > maxColumns || row < 1 || row > maxRows) {
    return null;
  }
  return (row - 1, column - 1);
}

CellRange? parseRange(String text) {
  final corners = text.split(':');
  final first = parseCellAddress(corners.first);
  if (first == null) return null;
  final last = corners.length == 2 ? parseCellAddress(corners.last) : first;
  if (last == null || corners.length > 2) return null;
  return CellRange(
    first.$1 < last.$1 ? first.$1 : last.$1,
    first.$2 < last.$2 ? first.$2 : last.$2,
    first.$1 > last.$1 ? first.$1 : last.$1,
    first.$2 > last.$2 ? first.$2 : last.$2,
  );
}

class Worksheet {
  Worksheet({
    required this.name,
    required this.cells,
    required this.styles,
    this.columnWidths = const {},
    this.rowHeights = const {},
    this.hiddenRows = const {},
    this.hiddenColumns = const {},
    this.merges = const [],
    this.frozenRows = 0,
    this.frozenColumns = 0,
    this.notices = const [],
    this.partial = false,
  }) {
    var rows = 0;
    var columns = 0;
    for (final key in cells.keys) {
      final row = keyRow(key) + 1;
      final column = keyColumn(key) + 1;
      if (row > rows) rows = row;
      if (column > columns) columns = column;
    }
    for (final merge in merges) {
      if (merge.bottom + 1 > rows) rows = merge.bottom + 1;
      if (merge.right + 1 > columns) columns = merge.right + 1;
    }
    usedRows = rows;
    usedColumns = columns;
  }

  final String name;
  final Map<int, SheetCell> cells;
  final List<CellStyle> styles;
  final Map<int, double> columnWidths;
  final Map<int, double> rowHeights;
  final Set<int> hiddenRows;
  final Set<int> hiddenColumns;
  final List<CellRange> merges;
  final int frozenRows;
  final int frozenColumns;

  /// Things this view leaves out, stated for people to read.
  final List<String> notices;

  /// True when limits stopped reading before the end of the sheet.
  final bool partial;

  late final int usedRows;
  late final int usedColumns;

  SheetCell? cell(int row, int column) => cells[cellKey(row, column)];

  CellStyle styleOf(SheetCell cell) =>
      cell.style < styles.length ? styles[cell.style] : CellStyle.plain;

  CellRange? mergeAt(int row, int column) {
    for (final merge in merges) {
      if (merge.contains(row, column)) return merge;
    }
    return null;
  }
}

/// [widths] widened so that numbers and dates are not drawn as "####", for
/// files whose own widths were made for another program's font.
Map<int, double> fitNumberWidths(
  Map<int, SheetCell> cells,
  Map<int, double> widths,
) {
  final fitted = Map.of(widths);
  for (final MapEntry(:key, value: cell) in cells.entries) {
    if (cell.kind != CellKind.number && cell.kind != CellKind.date) continue;
    // About the width of a digit in the grid's own font.
    final needed = math.min(240.0, cell.text.length * 8.0 + 12);
    final column = keyColumn(key);
    if (needed > (fitted[column] ?? defaultColumnWidth)) {
      fitted[column] = needed;
    }
  }
  return fitted;
}

/// What the grid and the previews read a workbook through.
abstract interface class Workbook {
  List<SheetEntry> get visibleSheets;
  int get hiddenSheets;

  /// Workbook-wide omissions, for people to read.
  List<String> get notices;

  Future<Worksheet> readSheet(SheetEntry sheet);
}

/// One sheet listed in a workbook.
class SheetEntry {
  const SheetEntry(
    this.name,
    this.path, {
    this.hidden = false,
    this.chart = false,
  });

  final String name;
  final String? path;
  final bool hidden;

  /// A chart sheet, which has no cells.
  final bool chart;
}
