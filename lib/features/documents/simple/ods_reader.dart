/// Reads an OpenDocument spreadsheet into the model the grid draws. Each cell
/// keeps the text the file saved for it, so nothing is calculated.
library;

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../spreadsheet/sheet_model.dart';
import 'compound_file.dart';
import 'package_text.dart';
import 'zip_parts.dart';

const _maxSheets = 1000;
const _maxCellText = 32767;

class _Sheet {
  _Sheet(this.name);

  final String name;
  final cells = <int, SheetCell>{};
  final merges = <CellRange>[];
  bool partial = false;
}

int _count(XmlStartElementEvent event, String name) =>
    math.max(1, int.tryParse(attribute(event, name) ?? '') ?? 1);

List<_Sheet> _parse(Uint8List bytes, int maxCells) {
  final parts = ZipParts.parse(bytes);
  checkOpenDocument(parts);
  final sheets = <_Sheet>[];
  var total = 0;
  var row = 0;
  var rows = 1;
  var column = 0;
  XmlStartElementEvent? cell;
  final text = StringBuffer();
  var paragraphs = 0;
  var inParagraph = 0;
  var skipped = 0;

  void add(String words) {
    if (text.length + words.length <= _maxCellText) text.write(words);
  }

  void finishCell() {
    final start = cell!;
    cell = null;
    final sheet = sheets.last;
    final repeat = _count(start, 'number-columns-repeated');
    final type = attribute(start, 'value-type');
    var formula = attribute(start, 'formula');
    final words = text.toString();
    if (words.isNotEmpty || type != null || formula != null) {
      if (formula != null) {
        // "of:=SUM([.A1:.A2])" is shown as "SUM(A1:A2)".
        formula = formula
            .substring(formula.indexOf('=') + 1)
            .replaceAll('[.', '')
            .replaceAll(':.', ':')
            .replaceAll(']', '');
      }
      final raw =
          attribute(start, 'value') ??
          attribute(start, 'date-value') ??
          attribute(start, 'boolean-value');
      final value = SheetCell(
        text: words,
        kind: switch (type) {
          'float' || 'percentage' || 'currency' => CellKind.number,
          'date' || 'time' => CellKind.date,
          'boolean' => CellKind.boolean,
          _ => CellKind.text,
        },
        raw: raw == words ? null : raw,
        formula: formula,
      );
      final across = math.min(repeat, maxColumns - column);
      final down = math.min(rows, maxRows - row);
      filling:
      for (var r = 0; r < down; r++) {
        for (var c = 0; c < across; c++) {
          if (total >= maxCells) {
            sheet.partial = true;
            break filling;
          }
          sheet.cells[cellKey(row + r, column + c)] = value;
          total++;
        }
      }
      final wide = _count(start, 'number-columns-spanned');
      final high = _count(start, 'number-rows-spanned');
      if ((wide > 1 || high > 1) &&
          row < maxRows &&
          column < maxColumns &&
          sheet.merges.length < 10000) {
        sheet.merges.add(
          CellRange(
            row,
            column,
            math.min(maxRows, row + high) - 1,
            math.min(maxColumns, column + wide) - 1,
          ),
        );
      }
    }
    column = math.min(maxColumns, column + math.min(repeat, maxColumns));
  }

  for (final event in parts.events('content.xml')) {
    if (event is XmlStartElementEvent) {
      final name = localName(event.name);
      if (name == 'annotation' && !event.isSelfClosing) skipped++;
      if (skipped > 0) continue;
      switch (name) {
        case 'table' when event.name.startsWith('table:'):
          if (sheets.length >= _maxSheets) {
            failSimple(SimpleViewProblem.tooLarge);
          }
          sheets.add(
            _Sheet(attribute(event, 'name') ?? 'Sheet ${sheets.length + 1}'),
          );
          row = 0;
        case 'table-row':
          column = 0;
          rows = math.min(_count(event, 'number-rows-repeated'), maxRows);
          if (event.isSelfClosing) row = math.min(maxRows, row + rows);
        case 'table-cell' || 'covered-table-cell' when sheets.isNotEmpty:
          cell = event;
          text.clear();
          paragraphs = 0;
          inParagraph = 0;
          if (event.isSelfClosing) finishCell();
        case 'p' when cell != null:
          if (paragraphs++ > 0) add('\n');
          if (!event.isSelfClosing) inParagraph++;
        case 'tab' when inParagraph > 0:
          add('\t');
        case 'line-break' when inParagraph > 0:
          add('\n');
        case 's' when inParagraph > 0:
          add(' ' * math.min(_count(event, 'c'), 1000));
      }
    } else if (event is XmlEndElementEvent) {
      final name = localName(event.name);
      if (name == 'annotation') {
        skipped--;
        continue;
      }
      if (skipped > 0) continue;
      switch (name) {
        case 'p':
          inParagraph--;
        case 'table-cell' || 'covered-table-cell' when cell != null:
          finishCell();
        case 'table-row':
          row = math.min(maxRows, row + rows);
      }
    } else if (skipped == 0 && inParagraph > 0) {
      if (event is XmlTextEvent) add(event.value);
      if (event is XmlCDATAEvent) add(event.value);
    }
  }
  if (sheets.isEmpty) failSimple();
  return sheets;
}

class OdsWorkbook implements Workbook {
  OdsWorkbook._(this._sheets, this._maxCells);

  final List<_Sheet> _sheets;
  final int _maxCells;

  /// Reads every sheet on a background isolate.
  static Future<OdsWorkbook> open(
    Uint8List bytes, {
    int maxCells = 200000,
  }) async => OdsWorkbook._(await _read(bytes, maxCells), maxCells);

  @override
  List<SheetEntry> get visibleSheets => [
    for (var i = 0; i < _sheets.length; i++) SheetEntry(_sheets[i].name, '$i'),
  ];

  @override
  int get hiddenSheets => 0;

  @override
  List<String> get notices => const [
    'Simple view: saved values, without colours, sizes or charts.',
  ];

  @override
  Future<Worksheet> readSheet(SheetEntry entry) async {
    final sheet = _sheets[int.parse(entry.path!)];
    return Worksheet(
      name: sheet.name,
      cells: sheet.cells,
      styles: const [],
      columnWidths: fitNumberWidths(sheet.cells, const {}),
      merges: sheet.merges,
      partial: sheet.partial,
      notices: [
        if (sheet.partial) 'Only the first $_maxCells cells are shown.',
      ],
    );
  }
}

// Top level, so that only plain data goes to the other isolate.
Future<List<_Sheet>> _read(Uint8List bytes, int maxCells) =>
    Isolate.run(() => readSimple(() => _parse(bytes, maxCells)));
