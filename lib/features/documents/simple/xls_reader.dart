/// Reads the values of an Excel 5 to 2003 workbook into the same model the
/// XLSX reader fills. Formulas show their last saved results, and macros are
/// never read.
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../spreadsheet/number_format.dart';
import '../spreadsheet/sheet_model.dart';
import 'compound_file.dart';

const _formula = 0x0006;
const _eof = 0x000a;
const _filePass = 0x002f;
const _continue = 0x003c;
const _pane = 0x0041;
const _columnInfo = 0x007d;
const _date1904 = 0x0022;
const _boundSheet = 0x0085;
const _mulRk = 0x00bd;
const _richString = 0x00d6;
const _format = 0x041e;
const _xf = 0x00e0;
const _mergedCells = 0x00e5;
const _sharedStrings = 0x00fc;
const _labelShared = 0x00fd;
const _number = 0x0203;
const _label = 0x0204;
const _boolError = 0x0205;
const _string = 0x0207;
const _row = 0x0208;
const _window = 0x023e;
const _rk = 0x027e;
const _bof = 0x0809;

const _errors = {
  0x00: '#NULL!',
  0x07: '#DIV/0!',
  0x0f: '#VALUE!',
  0x17: '#REF!',
  0x1d: '#NAME?',
  0x24: '#NUM!',
  0x2a: '#N/A',
};

class _Record {
  const _Record(this.type, this.data, this.next);
  final int type;
  final Uint8List data;

  /// Where the record after this one begins.
  final int next;

  ByteData get view => ByteData.sublistView(data);
  int u16(int at) => view.getUint16(at, Endian.little);
  int u32(int at) => view.getUint32(at, Endian.little);
}

_Record? _recordAt(Uint8List stream, int at) {
  if (at + 4 > stream.length) return null;
  final head = ByteData.sublistView(stream, at, at + 4);
  final length = head.getUint16(2, Endian.little);
  final end = at + 4 + length;
  if (end > stream.length) failSimple();
  return _Record(
    head.getUint16(0, Endian.little),
    Uint8List.sublistView(stream, at + 4, end),
    end,
  );
}

/// Text that counts its characters, with a byte saying how wide they are in
/// files of Excel 97 and later.
String _readString(
  _Record record,
  int at, {
  required bool wide,
  bool shortCount = false,
}) {
  final data = record.data;
  final count = shortCount ? data[at] : record.u16(at);
  at += shortCount ? 1 : 2;
  var two = false;
  if (wide) {
    final flags = data[at++];
    two = flags & 1 != 0;
    if (flags & 8 != 0) at += 2;
    if (flags & 4 != 0) at += 4;
  }
  // A string cut off by its record is shown as far as it goes.
  final fits = math.min(count, (data.length - at) ~/ (two ? 2 : 1));
  return String.fromCharCodes([
    for (var i = 0; i < fits; i++)
      two
          ? record.u16(at + i * 2)
          : wide
          ? data[at + i]
          : windows1252(data[at + i]),
  ]);
}

/// The bytes of a record and the ones that carry on from it.
class _Parts {
  _Parts(this.parts);

  final List<Uint8List> parts;
  int _part = 0;
  int _at = 0;

  bool get _atEnd => _at >= parts[_part].length;

  void _nextPart() {
    if (++_part >= parts.length) failSimple();
    _at = 0;
  }

  int byte() {
    while (_atEnd) {
      _nextPart();
    }
    return parts[_part][_at++];
  }

  int u16() => byte() | byte() << 8;
  int u32() => u16() | u16() << 16;

  void skip(int count) {
    while (count > 0) {
      if (_atEnd) _nextPart();
      final step = math.min(count, parts[_part].length - _at);
      _at += step;
      count -= step;
    }
  }

  /// One string of the shared table. Where its characters run over into the
  /// next record, that record says again how wide they are.
  String string() {
    final count = u16();
    final flags = byte();
    var two = flags & 1 != 0;
    final runs = flags & 8 != 0 ? u16() : 0;
    final extra = flags & 4 != 0 ? u32() : 0;
    final codes = <int>[];
    for (var i = 0; i < count; i++) {
      if (_atEnd) {
        _nextPart();
        two = byte() & 1 != 0;
      }
      codes.add(two ? u16() : byte());
    }
    skip(runs * 4 + extra);
    return String.fromCharCodes(codes);
  }
}

class _Book {
  _Book(this.stream);

  final Uint8List stream;

  /// Excel 97 and later.
  bool wide = true;
  bool date1904 = false;
  final sheets = <SheetEntry>[];
  final strings = <String>[];
  final styles = <CellStyle>[];
}

_Book _readBook(Uint8List bytes) {
  final file = CompoundFile.parse(bytes);
  final stream = file.stream('Workbook') ?? file.stream('Book') ?? failSimple();
  final book = _Book(stream);
  final first = _recordAt(stream, 0);
  if (first == null || first.type != _bof || first.data.length < 4) {
    failSimple(SimpleViewProblem.tooOld);
  }
  book.wide = first.u16(0) >= 0x0600;

  final formats = <int, String>{};
  final styleFormats = <int>[];
  var at = first.next;
  while (true) {
    var record = _recordAt(stream, at) ?? failSimple();
    at = record.next;
    if (record.type == _eof) break;
    final data = record.data;
    switch (record.type) {
      case _filePass:
        failSimple(SimpleViewProblem.protected);
      case _date1904 when data.length >= 2:
        book.date1904 = record.u16(0) == 1;
      case _format when data.length >= 3:
        final code = _readString(
          record,
          2,
          wide: book.wide,
          shortCount: !book.wide,
        );
        // Excel allows 255 characters, and a long code is slow to apply.
        if (code.length <= 255) formats[record.u16(0)] = code;
      case _xf when data.length >= 4:
        styleFormats.add(record.u16(2));
      case _boundSheet when data.length >= 8:
        final offset = record.u32(0);
        book.sheets.add(
          SheetEntry(
            _readString(record, 6, wide: book.wide, shortCount: true),
            '$offset',
            hidden: data[4] & 3 != 0,
            chart: data[5] == 2,
          ),
        );
      case _sharedStrings when data.length >= 8:
        final parts = [data];
        while (true) {
          final next = _recordAt(stream, at);
          if (next == null || next.type != _continue) break;
          parts.add(next.data);
          at = next.next;
        }
        final cursor = _Parts(parts)..skip(4);
        final count = cursor.u32();
        // Each string takes three bytes at least.
        if (count > stream.length ~/ 3) failSimple();
        for (var i = 0; i < count; i++) {
          book.strings.add(cursor.string());
        }
    }
    if (book.sheets.length > 1000 || formats.length > 10000) {
      failSimple(SimpleViewProblem.tooLarge);
    }
  }
  for (final id in styleFormats) {
    book.styles.add(
      CellStyle(formatCode: formats[id] ?? builtInFormats[id] ?? 'General'),
    );
  }
  return book;
}

double _rkValue(int rk) {
  double value;
  if (rk & 2 != 0) {
    value = (rk.toSigned(32) >> 2).toDouble();
  } else {
    final bits = ByteData(8)..setUint32(4, rk & 0xfffffffc, Endian.little);
    value = bits.getFloat64(0, Endian.little);
  }
  return rk & 1 != 0 ? value / 100 : value;
}

Worksheet _readCells(_Book book, SheetEntry sheet, int maxCells) {
  final cells = <int, SheetCell>{};
  final merges = <CellRange>[];
  final widths = <int, double>{};
  final hiddenColumns = <int>{};
  final hiddenRows = <int>{};
  var frozen = false;
  var frozenRows = 0;
  var frozenColumns = 0;
  var partial = false;

  void put(int row, int column, SheetCell cell) {
    if (row >= maxRows || column >= maxColumns) return;
    if (cells.length >= maxCells) {
      partial = true;
    } else {
      cells[cellKey(row, column)] = cell;
    }
  }

  void number(int row, int column, int style, double value) {
    if (!value.isFinite) {
      put(
        row,
        column,
        SheetCell(text: '#NUM!', kind: CellKind.error, style: style),
      );
      return;
    }
    final code = style < book.styles.length
        ? book.styles[style].formatCode
        : 'General';
    final text = formatNumber(value, code, date1904: book.date1904);
    var raw = value.toString();
    if (raw.endsWith('.0')) raw = raw.substring(0, raw.length - 2);
    put(
      row,
      column,
      SheetCell(
        text: text,
        kind: isDateFormat(code) ? CellKind.date : CellKind.number,
        raw: text == raw ? null : raw,
        style: style,
      ),
    );
  }

  void words(int row, int column, int style, String text) => put(
    row,
    column,
    SheetCell(text: text, kind: CellKind.text, style: style),
  );

  var at = int.parse(sheet.path!);
  var record = _recordAt(book.stream, at);
  if (record == null || record.type != _bof) failSimple();
  // A chart inside the sheet opens a part of its own, which is passed over.
  var depth = 1;
  // The cell whose formula gave a text, which the next record holds.
  (int, int, int)? waiting;
  while (depth > 0) {
    at = record!.next;
    record = _recordAt(book.stream, at) ?? failSimple();
    final data = record.data;
    if (record.type == _bof) depth++;
    if (record.type == _eof) depth--;
    if (depth != 1) continue;
    final cell = data.length >= 6
        ? (record.u16(0), record.u16(2), record.u16(4))
        : null;
    switch (record.type) {
      case _labelShared when data.length >= 10:
        final index = record.u32(6);
        if (index >= book.strings.length) failSimple();
        words(cell!.$1, cell.$2, cell.$3, book.strings[index]);
      case _label || _richString when data.length >= 8:
        words(
          cell!.$1,
          cell.$2,
          cell.$3,
          _readString(record, 6, wide: book.wide),
        );
      case _number when data.length >= 14:
        number(
          cell!.$1,
          cell.$2,
          cell.$3,
          record.view.getFloat64(6, Endian.little),
        );
      case _rk when data.length >= 10:
        number(cell!.$1, cell.$2, cell.$3, _rkValue(record.u32(6)));
      case _mulRk when data.length >= 12:
        final row = record.u16(0);
        var column = record.u16(2);
        for (var i = 4; i + 6 <= data.length - 2; i += 6) {
          number(row, column++, record.u16(i), _rkValue(record.u32(i + 2)));
        }
      case _boolError when data.length >= 8:
        final error = data[7] != 0;
        put(
          cell!.$1,
          cell.$2,
          SheetCell(
            text: error
                ? _errors[data[6]] ?? '#ERROR'
                : (data[6] != 0 ? 'TRUE' : 'FALSE'),
            kind: error ? CellKind.error : CellKind.boolean,
            style: cell.$3,
          ),
        );
      case _formula when data.length >= 14:
        final (row, column, style) = cell!;
        if (record.u16(12) != 0xffff) {
          number(row, column, style, record.view.getFloat64(6, Endian.little));
        } else if (data[6] == 0) {
          waiting = cell;
        } else if (data[6] == 1 || data[6] == 2) {
          put(
            row,
            column,
            SheetCell(
              text: data[6] == 2
                  ? _errors[data[8]] ?? '#ERROR'
                  : (data[8] != 0 ? 'TRUE' : 'FALSE'),
              kind: data[6] == 2 ? CellKind.error : CellKind.boolean,
              style: style,
            ),
          );
        }
      case _string when waiting != null && data.length >= 2:
        words(
          waiting.$1,
          waiting.$2,
          waiting.$3,
          _readString(record, 0, wide: book.wide),
        );
        waiting = null;
      case _mergedCells when data.length >= 2:
        for (var i = 2; i + 8 <= data.length && merges.length < 10000; i += 8) {
          final top = record.u16(i);
          final bottom = record.u16(i + 2);
          final left = record.u16(i + 4);
          final right = record.u16(i + 6);
          if (top <= bottom && left <= right && right < maxColumns) {
            merges.add(CellRange(top, left, bottom, right));
          }
        }
      case _columnInfo when data.length >= 10:
        final first = record.u16(0);
        final last = math.min(record.u16(2), 255);
        // 1/256ths of a digit's width, about seven pixels.
        final width = (record.u16(4) / 256 * 7).clamp(8.0, 600.0);
        for (var column = first; column <= last; column++) {
          widths[column] = width;
          if (record.u16(8) & 1 != 0) hiddenColumns.add(column);
        }
      case _row when data.length >= 16:
        if (record.u16(12) & 0x20 != 0) hiddenRows.add(record.u16(0));
      case _window when data.length >= 2:
        frozen = record.u16(0) & 0x08 != 0;
      case _pane when frozen && data.length >= 4:
        frozenColumns = math.min(record.u16(0), 50);
        frozenRows = math.min(record.u16(2), 200);
    }
    if (partial) break;
  }

  return Worksheet(
    name: sheet.name,
    cells: cells,
    styles: book.styles,
    columnWidths: fitNumberWidths(cells, widths),
    hiddenColumns: hiddenColumns,
    hiddenRows: hiddenRows,
    merges: merges,
    frozenRows: frozenRows,
    frozenColumns: frozenColumns,
    partial: partial,
    notices: [if (partial) 'Only the first $maxCells cells are shown.'],
  );
}

// Top level, so that only plain data goes to the other isolate.
Future<Worksheet> _readSheet(_Book book, SheetEntry sheet, int maxCells) =>
    Isolate.run(() => readSimple(() => _readCells(book, sheet, maxCells)));

class XlsWorkbook implements Workbook {
  XlsWorkbook._(this._book, this._maxCells);

  final _Book _book;
  final int _maxCells;

  /// Reads the workbook's structure on a background isolate.
  static Future<XlsWorkbook> open(
    Uint8List bytes, {
    int maxCells = 200000,
  }) async => XlsWorkbook._(
    await Isolate.run(() => readSimple(() => _readBook(bytes))),
    maxCells,
  );

  @override
  List<SheetEntry> get visibleSheets => [
    for (final sheet in _book.sheets)
      if (!sheet.hidden) sheet,
  ];

  @override
  int get hiddenSheets => _book.sheets.where((sheet) => sheet.hidden).length;

  @override
  List<String> get notices => const [
    'Simple view of an old Excel file: values only, without formulas, colours or charts.',
  ];

  @override
  Future<Worksheet> readSheet(SheetEntry sheet) {
    if (sheet.chart) {
      return Future.value(
        Worksheet(
          name: sheet.name,
          cells: {},
          styles: const [],
          notices: const ['This is a chart sheet, which is not drawn.'],
        ),
      );
    }
    return _readSheet(_book, sheet, _maxCells);
  }
}
