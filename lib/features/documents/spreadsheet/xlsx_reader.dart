import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' hide FileAccess;
import 'package:xml/xml_events.dart';

import 'number_format.dart';
import 'sheet_model.dart';

/// Limits that keep a hostile or enormous workbook from exhausting memory.
/// They are checked before decompression where the ZIP directory allows it.
class XlsxLimits {
  const XlsxLimits({
    this.maxEntries = 10000,
    this.maxPartBytes = 64 << 20,
    this.maxExpandedBytes = 384 << 20,
    this.maxRatio = 250,
    this.maxCells = 1000000,
    this.maxStrings = 2000000,
    this.maxDepth = 64,
  });

  final int maxEntries;
  final int maxPartBytes;
  final int maxExpandedBytes;

  /// Largest allowed uncompressed-to-compressed ratio for one entry.
  final int maxRatio;
  final int maxCells;
  final int maxStrings;
  final int maxDepth;
}

enum XlsxProblem {
  notWorkbook('This file is not an Excel workbook.'),
  unsafe(
    'This workbook contains structures PORTA will not open, such as unsafe paths, encrypted parts or document type declarations.',
  ),
  tooLarge('This workbook is larger than PORTA can open safely.'),
  damaged('This workbook is damaged or incomplete.'),
  sheetMissing('This sheet’s data is missing from the file.');

  const XlsxProblem(this.message);
  final String message;
}

class XlsxException implements Exception {
  const XlsxException(this.problem, [this.detail]);
  final XlsxProblem problem;
  final String? detail;

  @override
  String toString() =>
      'XlsxException(${problem.name}${detail == null ? '' : ': $detail'})';
}

/// Workbook structure: sheets, shared strings and styles. Sheets themselves
/// are read one at a time with [readSheet].
class XlsxWorkbook implements Workbook {
  XlsxWorkbook._(
    this._bytes,
    this.sheets,
    this._strings,
    this._styles,
    this.date1904,
    this.notices,
    this.limits,
  );

  final Uint8List _bytes;
  final List<SheetEntry> sheets;
  final List<String> _strings;
  final List<CellStyle> _styles;
  final bool date1904;
  final XlsxLimits limits;

  @override
  final List<String> notices;

  @override
  List<SheetEntry> get visibleSheets => [
    for (final sheet in sheets)
      if (!sheet.hidden) sheet,
  ];

  @override
  int get hiddenSheets => sheets.where((sheet) => sheet.hidden).length;

  /// Reads the workbook structure on a background isolate.
  static Future<XlsxWorkbook> open(
    Uint8List bytes, {
    XlsxLimits limits = const XlsxLimits(),
  }) => Isolate.run(() => _openSync(bytes, limits));

  /// Reads one sheet on a background isolate.
  @override
  Future<Worksheet> readSheet(SheetEntry sheet) {
    if (sheet.chart || sheet.path == null) {
      return Future.value(
        Worksheet(
          name: sheet.name,
          cells: const {},
          styles: const [],
          notices: const [
            'This is a chart sheet. Charts are not drawn by PORTA yet.',
          ],
        ),
      );
    }
    final bytes = _bytes;
    final strings = _strings;
    final styles = _styles;
    final date1904 = this.date1904;
    final limits = this.limits;
    final path = sheet.path!;
    final name = sheet.name;
    return Isolate.run(
      () =>
          _readSheetSync(bytes, path, name, strings, styles, date1904, limits),
    );
  }

  /// For tests: reads synchronously on the current isolate.
  static XlsxWorkbook openSync(
    Uint8List bytes, {
    XlsxLimits limits = const XlsxLimits(),
  }) => _openSync(bytes, limits);

  Worksheet readSheetSync(SheetEntry sheet) => _readSheetSync(
    _bytes,
    sheet.path!,
    sheet.name,
    _strings,
    _styles,
    date1904,
    limits,
  );
}

// ---------------------------------------------------------------------------
// Package

class _Package {
  _Package(this.entries);

  final Map<String, ArchiveFile> entries;

  bool has(String path) => entries.containsKey(path);

  Uint8List read(String path, XlsxLimits limits) {
    final entry = entries[path];
    if (entry == null) throw const XlsxException(XlsxProblem.damaged);
    final data = entry.readBytes();
    if (data == null || data.length > limits.maxPartBytes) {
      throw const XlsxException(XlsxProblem.tooLarge);
    }
    return data;
  }
}

_Package _openPackage(Uint8List bytes, XlsxLimits limits) {
  try {
    final directory = ZipDirectory();
    var expanded = 0;
    var count = 0;
    final seen = <String>{};
    for (final header in directory.headers(
      InputMemoryStream(bytes),
      verify: true,
    )) {
      final path = header.filename;
      final segments = path.split('/');
      if (++count > limits.maxEntries) {
        throw const XlsxException(XlsxProblem.tooLarge);
      }
      if (path.length > 300 ||
          path.contains(RegExp(r'[\\\x00-\x1f\x7f]')) ||
          path.startsWith('/') ||
          segments.any((segment) => segment == '..' || segment == '.') ||
          !seen.add(path.toLowerCase()) ||
          header.externalFileAttributes >> 16 & 0xf000 == 0xa000 ||
          header.generalPurposeBitFlag & 1 != 0 ||
          (header.compressionMethod != 0 && header.compressionMethod != 8)) {
        throw XlsxException(XlsxProblem.unsafe, path);
      }
      final local = header.file;
      if (local == null ||
          local.uncompressedSize != header.uncompressedSize ||
          local.compressedSize != header.compressedSize ||
          local.flags & 1 != 0 ||
          local.unsupportedMethod != null) {
        throw const XlsxException(XlsxProblem.damaged);
      }
      final size = header.uncompressedSize;
      expanded += size;
      if (size < 0 ||
          size > limits.maxPartBytes ||
          size > (header.compressedSize + 1024) * limits.maxRatio ||
          expanded > limits.maxExpandedBytes) {
        throw const XlsxException(XlsxProblem.tooLarge);
      }
    }
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    return _Package({
      for (final file in archive.files)
        if (file.isFile) file.name: file,
    });
  } on XlsxException {
    rethrow;
  } on Object {
    throw const XlsxException(XlsxProblem.damaged);
  }
}

/// Streams XML events from [bytes] without building a document, rejecting
/// document type declarations (and so external entities) and deep nesting.
Iterable<XmlEvent> _events(Uint8List bytes, XlsxLimits limits) sync* {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('﻿')) text = text.substring(1);
  var depth = 0;
  for (final event in parseEvents(text)) {
    if (event is XmlDoctypeEvent) throw const XlsxException(XlsxProblem.unsafe);
    if (event is XmlStartElementEvent && !event.isSelfClosing) {
      if (++depth > limits.maxDepth) {
        throw const XlsxException(XlsxProblem.unsafe);
      }
    } else if (event is XmlEndElementEvent) {
      depth--;
    }
    yield event;
  }
}

String _local(String qualified) {
  final colon = qualified.indexOf(':');
  return colon < 0 ? qualified : qualified.substring(colon + 1);
}

String? _attr(XmlStartElementEvent event, String name) {
  for (final attribute in event.attributes) {
    if (_local(attribute.name) == name) return attribute.value;
  }
  return null;
}

/// Resolves a relationship target against the folder of [source].
String _resolve(String source, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final base = source.contains('/')
      ? source.substring(0, source.lastIndexOf('/') + 1)
      : '';
  final parts = <String>[];
  for (final part in '$base$target'.split('/')) {
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (part.isNotEmpty && part != '.') {
      parts.add(part);
    }
  }
  return parts.join('/');
}

Map<String, (String, String)> _relationships(
  _Package package,
  String path,
  XlsxLimits limits,
) {
  final folder = path.contains('/')
      ? path.substring(0, path.lastIndexOf('/') + 1)
      : '';
  final file = path.substring(folder.length);
  final relsPath = '${folder}_rels/$file.rels';
  if (!package.has(relsPath)) return const {};
  final result = <String, (String, String)>{};
  for (final event in _events(package.read(relsPath, limits), limits)) {
    if (event is XmlStartElementEvent && _local(event.name) == 'Relationship') {
      final id = _attr(event, 'Id');
      final target = _attr(event, 'Target');
      final type = _attr(event, 'Type') ?? '';
      if (id == null || target == null) continue;
      // External targets are never followed.
      if (_attr(event, 'TargetMode')?.toLowerCase() == 'external') continue;
      result[id] = (type, _resolve(path, target));
    }
  }
  return result;
}

// ---------------------------------------------------------------------------
// Workbook

XlsxWorkbook _openSync(Uint8List bytes, XlsxLimits limits) {
  final package = _openPackage(bytes, limits);
  if (!package.has('[Content_Types].xml')) {
    throw const XlsxException(XlsxProblem.notWorkbook);
  }
  var workbookPath = 'xl/workbook.xml';
  for (final (type, target) in _relationships(package, '', limits).values) {
    if (type.endsWith('/officeDocument')) workbookPath = target;
  }
  if (!package.has(workbookPath)) {
    throw const XlsxException(XlsxProblem.notWorkbook);
  }

  final relationships = _relationships(package, workbookPath, limits);
  final sheets = <SheetEntry>[];
  var date1904 = false;
  var isWorkbook = false;
  for (final event in _events(package.read(workbookPath, limits), limits)) {
    if (event is! XmlStartElementEvent) continue;
    switch (_local(event.name)) {
      case 'workbook':
        isWorkbook = true;
      case 'workbookPr':
        final value = _attr(event, 'date1904');
        date1904 = value == '1' || value == 'true';
      case 'sheet':
        final name = _attr(event, 'name') ?? 'Sheet ${sheets.length + 1}';
        final id = _attr(event, 'id');
        final state = _attr(event, 'state');
        final relationship = id == null ? null : relationships[id];
        final chart = relationship?.$1.endsWith('/chartsheet') ?? false;
        sheets.add(
          SheetEntry(
            name,
            relationship?.$2,
            hidden: state == 'hidden' || state == 'veryHidden',
            chart: chart,
          ),
        );
    }
  }
  if (!isWorkbook) throw const XlsxException(XlsxProblem.notWorkbook);

  String? partOfType(String suffix) {
    for (final (type, target) in relationships.values) {
      if (type.endsWith(suffix)) return target;
    }
    return null;
  }

  final strings = <String>[];
  final stringsPath = partOfType('/sharedStrings');
  if (stringsPath != null && package.has(stringsPath)) {
    _readStrings(package.read(stringsPath, limits), strings, limits);
  }
  final stylesPath = partOfType('/styles');
  final styles = stylesPath != null && package.has(stylesPath)
      ? _readStyles(package.read(stylesPath, limits), limits)
      : const [CellStyle.plain];

  final notices = <String>[];
  final names = package.entries.keys.map((name) => name.toLowerCase());
  if (names.any((name) => name.contains('vbaproject'))) {
    notices.add('Macros in this workbook are ignored and never run.');
  }
  if (names.any(
    (name) =>
        name.contains('/externallinks/') || name.endsWith('connections.xml'),
  )) {
    notices.add(
      'Links to other workbooks and data connections are not followed. Their last saved values are shown.',
    );
  }
  if (names.any((name) => name.startsWith('xl/pivottables/'))) {
    notices.add('Pivot tables are shown as their saved cell values.');
  }
  return XlsxWorkbook._(
    bytes,
    sheets,
    strings,
    styles,
    date1904,
    notices,
    limits,
  );
}

void _readStrings(Uint8List bytes, List<String> strings, XlsxLimits limits) {
  final current = StringBuffer();
  var inItem = false;
  var inText = false;
  var phonetic = 0;
  for (final event in _events(bytes, limits)) {
    if (event is XmlStartElementEvent) {
      final name = _local(event.name);
      if (name == 'si') {
        inItem = true;
        current.clear();
        if (event.isSelfClosing) {
          strings.add('');
          inItem = false;
        }
      } else if (name == 'rPh') {
        if (!event.isSelfClosing) phonetic++;
      } else if (name == 't' && inItem && phonetic == 0) {
        inText = !event.isSelfClosing;
      }
    } else if (event is XmlEndElementEvent) {
      final name = _local(event.name);
      if (name == 'si') {
        strings.add(current.toString());
        inItem = false;
        if (strings.length > limits.maxStrings) {
          throw const XlsxException(XlsxProblem.tooLarge);
        }
      } else if (name == 'rPh') {
        phonetic--;
      } else if (name == 't') {
        inText = false;
      }
    } else if (inText && event is XmlTextEvent) {
      current.write(event.value);
    } else if (inText && event is XmlCDATAEvent) {
      current.write(event.value);
    }
  }
}

/// A subset of Excel's 64 indexed colours, enough for the common ones.
const _indexedColors = <int, int>{
  0: 0xFF000000,
  1: 0xFFFFFFFF,
  2: 0xFFFF0000,
  3: 0xFF00FF00,
  4: 0xFF0000FF,
  5: 0xFFFFFF00,
  6: 0xFFFF00FF,
  7: 0xFF00FFFF,
  8: 0xFF000000,
  9: 0xFFFFFFFF,
  10: 0xFFFF0000,
  11: 0xFF00FF00,
  12: 0xFF0000FF,
  13: 0xFFFFFF00,
  14: 0xFFFF00FF,
  15: 0xFF00FFFF,
  16: 0xFF800000,
  17: 0xFF008000,
  18: 0xFF000080,
  19: 0xFF808000,
  20: 0xFF800080,
  21: 0xFF008080,
  22: 0xFFC0C0C0,
  23: 0xFF808080,
};

/// Office's default theme colours, used when a cell names a theme colour.
const _themeColors = [
  0xFFFFFFFF,
  0xFF000000,
  0xFFE7E6E6,
  0xFF44546A,
  0xFF4472C4,
  0xFFED7D31,
  0xFFA5A5A5,
  0xFFFFC000,
  0xFF5B9BD5,
  0xFF70AD47,
];

int? _color(XmlStartElementEvent event) {
  final rgb = _attr(event, 'rgb');
  if (rgb != null) {
    final value = int.tryParse(rgb, radix: 16);
    if (value == null) return null;
    return rgb.length == 6 ? 0xFF000000 | value : value;
  }
  final indexed = int.tryParse(_attr(event, 'indexed') ?? '');
  if (indexed != null) return _indexedColors[indexed];
  final theme = int.tryParse(_attr(event, 'theme') ?? '');
  if (theme != null && theme >= 0 && theme < _themeColors.length) {
    final base = _themeColors[theme];
    final tint = double.tryParse(_attr(event, 'tint') ?? '') ?? 0;
    return tint == 0 ? base : _tinted(base, tint);
  }
  return null;
}

int _tinted(int color, double tint) {
  int channel(int value) {
    final result = tint < 0 ? value * (1 + tint) : value + (255 - value) * tint;
    return result.round().clamp(0, 255);
  }

  return 0xFF000000 |
      channel(color >> 16 & 0xff) << 16 |
      channel(color >> 8 & 0xff) << 8 |
      channel(color & 0xff);
}

class _Font {
  bool bold = false;
  bool italic = false;
  bool underline = false;
  int? color;
  double? size;
}

List<CellStyle> _readStyles(Uint8List bytes, XlsxLimits limits) {
  final formats = <int, String>{};
  final fonts = <_Font>[];
  final fills = <int?>[];
  final styles = <CellStyle>[];
  var section = '';
  _Font? font;
  var inFill = false;
  int? fill;
  String? patternType;
  // Pending cell format.
  int? xfFormat;
  int? xfFont;
  int? xfFill;
  var xfWrap = false;
  var xfAlign = CellAlign.general;

  CellStyle build() {
    final chosen = xfFont != null && xfFont < fonts.length
        ? fonts[xfFont]
        : null;
    return CellStyle(
      bold: chosen?.bold ?? false,
      italic: chosen?.italic ?? false,
      underline: chosen?.underline ?? false,
      color: chosen?.color,
      fontSize: chosen?.size,
      fill: xfFill != null && xfFill < fills.length ? fills[xfFill] : null,
      wrap: xfWrap,
      align: xfAlign,
      formatCode:
          formats[xfFormat ?? 0] ?? builtInFormats[xfFormat ?? 0] ?? 'General',
    );
  }

  for (final event in _events(bytes, limits)) {
    if (event is XmlStartElementEvent) {
      final name = _local(event.name);
      switch (name) {
        case 'numFmt':
          final id = int.tryParse(_attr(event, 'numFmtId') ?? '');
          final code = _attr(event, 'formatCode');
          if (id != null && code != null && code.length <= 256) {
            formats[id] = code;
          }
        case 'fonts' || 'fills' || 'cellXfs' || 'cellStyleXfs':
          section = name;
        case 'font' when section == 'fonts':
          font = _Font();
          if (event.isSelfClosing) fonts.add(font);
        case 'b' when font != null:
          font.bold =
              _attr(event, 'val') != '0' && _attr(event, 'val') != 'false';
        case 'i' when font != null:
          font.italic =
              _attr(event, 'val') != '0' && _attr(event, 'val') != 'false';
        case 'u' when font != null:
          font.underline = _attr(event, 'val') != 'none';
        case 'color' when font != null:
          font.color = _color(event);
        case 'sz' when font != null:
          font.size = double.tryParse(_attr(event, 'val') ?? '');
        case 'fill' when section == 'fills':
          inFill = true;
          fill = null;
          patternType = null;
          if (event.isSelfClosing) {
            fills.add(null);
            inFill = false;
          }
        case 'patternFill' when inFill:
          patternType = _attr(event, 'patternType');
        case 'fgColor' when inFill && patternType == 'solid':
          fill = _color(event);
        case 'xf' when section == 'cellXfs':
          xfFormat = int.tryParse(_attr(event, 'numFmtId') ?? '');
          xfFont = int.tryParse(_attr(event, 'fontId') ?? '');
          xfFill = int.tryParse(_attr(event, 'fillId') ?? '');
          xfWrap = false;
          xfAlign = CellAlign.general;
          if (event.isSelfClosing) styles.add(build());
        case 'alignment' when section == 'cellXfs':
          xfWrap =
              _attr(event, 'wrapText') == '1' ||
              _attr(event, 'wrapText') == 'true';
          xfAlign = switch (_attr(event, 'horizontal')) {
            'left' => CellAlign.left,
            'center' || 'centerContinuous' => CellAlign.center,
            'right' => CellAlign.right,
            _ => CellAlign.general,
          };
      }
    } else if (event is XmlEndElementEvent) {
      final name = _local(event.name);
      switch (name) {
        case 'font' when section == 'fonts' && font != null:
          fonts.add(font);
          font = null;
        case 'fill' when inFill:
          fills.add(fill);
          inFill = false;
        case 'xf' when section == 'cellXfs':
          styles.add(build());
        case 'fonts' || 'fills' || 'cellXfs' || 'cellStyleXfs':
          section = '';
      }
    }
  }
  return styles.isEmpty ? const [CellStyle.plain] : styles;
}

// ---------------------------------------------------------------------------
// Sheets

/// Converts Excel column width (characters of the default font) to pixels.
double _columnPixels(double width) => (width * 7 + 5).clamp(0, 2000).toDouble();

Worksheet _readSheetSync(
  Uint8List bytes,
  String path,
  String name,
  List<String> strings,
  List<CellStyle> styles,
  bool date1904,
  XlsxLimits limits,
) {
  final package = _openPackage(bytes, limits);
  if (!package.has(path)) throw const XlsxException(XlsxProblem.sheetMissing);
  final cells = <int, SheetCell>{};
  final columnWidths = <int, double>{};
  final rowHeights = <int, double>{};
  final hiddenRows = <int>{};
  final hiddenColumns = <int>{};
  final merges = <CellRange>[];
  final notices = <String>{};
  var frozenRows = 0;
  var frozenColumns = 0;
  var partial = false;
  var defaultWidth = defaultColumnWidth;

  var row = -1;
  var column = -1;
  // The cell being read.
  int? style;
  String? type;
  String? value;
  String? formula;
  String? sharedIndex;
  final inline = StringBuffer();
  var inValue = false;
  var inFormula = false;
  var inInline = false;
  var inPhonetic = 0;
  var inCell = false;
  final sharedFormulas = <String, String>{};

  void finishCell() {
    inCell = false;
    if (row < 0 || column < 0) return;
    if (cells.length >= limits.maxCells) {
      partial = true;
      return;
    }
    final cellStyle = style != null && style < styles.length
        ? styles[style]
        : CellStyle.plain;
    String? text;
    CellKind kind = CellKind.text;
    String? raw;
    switch (type) {
      case 's':
        final index = int.tryParse(value ?? '');
        text = index != null && index >= 0 && index < strings.length
            ? strings[index]
            : null;
      case 'inlineStr':
        text = inline.toString();
      case 'str':
        text = value;
      case 'b':
        kind = CellKind.boolean;
        text = value == null
            ? null
            : (value == '1' || value == 'true' ? 'TRUE' : 'FALSE');
      case 'e':
        kind = CellKind.error;
        text = value;
      case 'd':
        kind = CellKind.date;
        text = value;
      default:
        final number = double.tryParse(value ?? '');
        if (number != null) {
          kind = isDateFormat(cellStyle.formatCode)
              ? CellKind.date
              : CellKind.number;
          text = formatNumber(number, cellStyle.formatCode, date1904: date1904);
          if (text != value) raw = value;
        }
    }
    var expression = formula;
    if (expression != null && expression.isEmpty && sharedIndex != null) {
      final master = sharedFormulas[sharedIndex];
      expression = master == null
          ? null
          : 'Shared formula (first used in $master)';
    }
    if (text == null && expression == null && style == null) return;
    cells[cellKey(row, column)] = SheetCell(
      text: text ?? '',
      kind: kind,
      raw: raw,
      formula: expression,
      style: style ?? 0,
    );
  }

  for (final event in _events(package.read(path, limits), limits)) {
    if (event is XmlStartElementEvent) {
      switch (_local(event.name)) {
        case 'pane':
          final state = _attr(event, 'state');
          if (state == 'frozen' || state == 'frozenSplit') {
            frozenColumns = (double.tryParse(_attr(event, 'xSplit') ?? '') ?? 0)
                .round()
                .clamp(0, 50);
            frozenRows = (double.tryParse(_attr(event, 'ySplit') ?? '') ?? 0)
                .round()
                .clamp(0, 200);
          }
        case 'sheetFormatPr':
          final width = double.tryParse(_attr(event, 'defaultColWidth') ?? '');
          if (width != null) defaultWidth = _columnPixels(width);
        case 'col':
          final min = int.tryParse(_attr(event, 'min') ?? '');
          final max = int.tryParse(_attr(event, 'max') ?? '');
          if (min == null || max == null || min < 1 || max < min) continue;
          final last = math.min(max, maxColumns);
          final width = double.tryParse(_attr(event, 'width') ?? '');
          final hidden =
              _attr(event, 'hidden') == '1' || _attr(event, 'hidden') == 'true';
          // Whole-sheet column definitions (1 to 16384) are common; cap the
          // number of entries kept.
          for (
            var index = min - 1;
            index < last && index < min - 1 + 2000;
            index++
          ) {
            if (width != null) columnWidths[index] = _columnPixels(width);
            if (hidden) hiddenColumns.add(index);
          }
        case 'row':
          final number = int.tryParse(_attr(event, 'r') ?? '');
          row = number != null && number >= 1 && number <= maxRows
              ? number - 1
              : row + 1;
          column = -1;
          final height = double.tryParse(_attr(event, 'ht') ?? '');
          if (height != null && height > 0) {
            rowHeights[row] = (height * 4 / 3).clamp(4, 800).toDouble();
          }
          if (_attr(event, 'hidden') == '1' ||
              _attr(event, 'hidden') == 'true') {
            hiddenRows.add(row);
          }
        case 'c':
          inCell = true;
          final reference = _attr(event, 'r');
          final parsed = reference == null ? null : parseCellAddress(reference);
          if (parsed != null) {
            row = parsed.$1;
            column = parsed.$2;
          } else {
            column++;
            if (row < 0) row = 0;
          }
          type = _attr(event, 't');
          style = int.tryParse(_attr(event, 's') ?? '');
          value = null;
          formula = null;
          sharedIndex = null;
          inline.clear();
          if (event.isSelfClosing) finishCell();
        case 'v' when inCell:
          inValue = !event.isSelfClosing;
          value = '';
        case 'f' when inCell:
          inFormula = !event.isSelfClosing;
          formula = '';
          sharedIndex = _attr(event, 'si');
          if (_attr(event, 't') == 'shared' &&
              _attr(event, 'ref') != null &&
              sharedIndex != null) {
            sharedFormulas[sharedIndex] = cellAddress(row, column);
          }
        case 'is' when inCell:
          inInline = true;
        case 'rPh':
          if (!event.isSelfClosing) inPhonetic++;
        case 'mergeCell':
          final range = parseRange(_attr(event, 'ref') ?? '');
          if (range != null && merges.length < 20000) merges.add(range);
        case 'drawing':
          notices.add('Charts, images or shapes on this sheet are not drawn.');
        case 'legacyDrawing':
          notices.add('Cell comments on this sheet are not shown.');
        case 'conditionalFormatting':
          notices.add('Conditional formatting is not applied.');
        case 'sheetProtection':
          notices.add('This sheet is protected. PORTA only reads it.');
        case 'dataValidations':
          break;
      }
    } else if (event is XmlEndElementEvent) {
      switch (_local(event.name)) {
        case 'c':
          finishCell();
        case 'v':
          inValue = false;
        case 'f':
          inFormula = false;
        case 'is':
          inInline = false;
        case 'rPh':
          inPhonetic--;
      }
    } else if (event is XmlTextEvent || event is XmlCDATAEvent) {
      final text = event is XmlTextEvent
          ? event.value
          : (event as XmlCDATAEvent).value;
      if (inValue) {
        value = (value ?? '') + text;
      } else if (inFormula) {
        formula = (formula ?? '') + text;
      } else if (inInline && inPhonetic == 0) {
        inline.write(text);
      }
    }
    if (partial) break;
  }
  if (partial) {
    notices.add(
      'Only the first ${limits.maxCells} cells of this sheet are shown.',
    );
  }
  if (defaultWidth != defaultColumnWidth) {
    // Columns without their own width use the sheet's default.
    for (var index = 0; index < 512; index++) {
      columnWidths.putIfAbsent(index, () => defaultWidth);
    }
  }
  return Worksheet(
    name: name,
    cells: cells,
    styles: styles,
    columnWidths: columnWidths,
    rowHeights: rowHeights,
    hiddenRows: hiddenRows,
    hiddenColumns: hiddenColumns,
    merges: merges,
    frozenRows: frozenRows,
    frozenColumns: frozenColumns,
    notices: notices.toList(),
    partial: partial,
  );
}
