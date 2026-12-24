import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../documents/spreadsheet/delimited_reader.dart';
import '../documents/spreadsheet/sheet_model.dart';
import '../documents/spreadsheet/xlsx_reader.dart';
import '../office/office_text.dart';
import 'pdf_plan.dart';

/// What a document is turned into, and so what is kept of it.
enum ConvertKind {
  /// Word: headings, paragraphs and lists as text. Pictures, tables and
  /// formatting are not kept.
  word(
    'Text, headings and lists only. Pictures, tables and fonts are left out.',
  ),

  /// Excel: the cell values as the file shows them, one table per sheet.
  sheet('Cell values only. Charts, pictures and formulas are left out.'),

  /// CSV and TSV: one table.
  table('A table of the values.'),

  /// PowerPoint: one page per slide with its text.
  slides('The text of each slide. Pictures, shapes and layout are left out.'),

  /// Plain text and code, in a fixed-width face.
  text('The text as it is.'),

  /// A picture, fitted to a page.
  image('The picture on one page.');

  const ConvertKind(this.keeps);

  /// What the PDF keeps, for people to read before they convert.
  final String keeps;

  /// The kind for a file with this [extension], or null when PORTA cannot
  /// make a PDF of it.
  static ConvertKind? of(String? extension) =>
      switch (extension?.toLowerCase()) {
        'docx' => word,
        'xlsx' => sheet,
        'csv' || 'tsv' => table,
        'pptx' => slides,
        'txt' ||
        'log' ||
        'md' ||
        'markdown' ||
        'json' ||
        'xml' ||
        'ini' ||
        'yaml' ||
        'yml' ||
        'lrc' ||
        'srt' => text,
        'jpg' || 'jpeg' || 'png' || 'webp' || 'bmp' || 'gif' => image,
        _ => null,
      };
}

/// The biggest file PORTA reads to convert. Larger ones are refused with a
/// reason rather than slowing the phone.
const maxConvertBytes = 32 * 1024 * 1024;
const maxConvertText = 4 * 1024 * 1024;
const maxSheetRows = 5000;
const maxSheetColumns = 30;
const maxSheets = 20;

/// Builds the plan for the file at [file], whose type is [kind]. The file is
/// only read.
Future<PdfPlan> planFor(File file, ConvertKind kind) async {
  if (kind == ConvertKind.image) {
    return PdfPlan([ImageBlock(file.uri)]);
  }
  final int length;
  try {
    length = await file.length();
  } on FileSystemException {
    throw const PdfConversionException('PORTA couldn’t read this file.');
  }
  if (length > maxConvertBytes) {
    throw const PdfConversionException(
      'This file is too large to convert on a phone.',
    );
  }
  final Uint8List bytes;
  try {
    bytes = await file.readAsBytes();
  } on FileSystemException {
    throw const PdfConversionException('PORTA couldn’t read this file.');
  }
  return switch (kind) {
    ConvertKind.word => wordPlan(bytes),
    ConvertKind.sheet => await sheetPlan(bytes),
    ConvertKind.table => await tablePlan(
      bytes,
      extension: file.uri.pathSegments.last.split('.').last,
    ),
    ConvertKind.slides => slidesPlan(bytes),
    ConvertKind.text => textPlan(bytes),
    ConvertKind.image => PdfPlan([ImageBlock(file.uri)]),
  };
}

/// Headings, paragraphs and list items of a DOCX.
PdfPlan wordPlan(Uint8List bytes) {
  final paragraphs = readWordParagraphs(bytes);
  if (paragraphs.isEmpty) {
    throw const PdfConversionException(
      'PORTA found no readable text in this document.',
    );
  }
  return PdfPlan([
    for (final paragraph in paragraphs)
      if (paragraph.heading > 0)
        HeadingBlock(paragraph.text, level: paragraph.heading)
      else
        ParagraphBlock(paragraph.text, bullet: paragraph.listItem),
  ]);
}

/// Plain text, kept as written.
PdfPlan textPlan(Uint8List bytes) {
  final text = decodeText(bytes).text;
  if (text.trim().isEmpty) {
    throw const PdfConversionException('This file has no text to convert.');
  }
  if (text.length > maxConvertText) {
    throw const PdfConversionException(
      'This text is too long to convert on a phone.',
    );
  }
  return PdfPlan([MonoBlock(text)]);
}

/// A CSV or TSV as one table whose first row is the header.
Future<PdfPlan> tablePlan(Uint8List bytes, {String? extension}) async {
  final table = await readDelimited(bytes, extension: extension);
  final blocks = _sheetBlocks(table.sheet, header: true);
  if (blocks.isEmpty) {
    throw const PdfConversionException('This file has no values to convert.');
  }
  return PdfPlan(blocks, landscape: table.sheet.usedColumns > 5);
}

/// Every visible sheet of an XLSX as a heading and a table.
Future<PdfPlan> sheetPlan(Uint8List bytes) async {
  final workbook = await XlsxWorkbook.open(bytes);
  final blocks = <PdfBlock>[];
  var widest = 0;
  for (final entry in workbook.visibleSheets.take(maxSheets)) {
    final sheet = await workbook.readSheet(entry);
    final table = _sheetBlocks(sheet, header: false);
    if (table.isEmpty) continue;
    if (blocks.isNotEmpty) blocks.add(const BreakBlock());
    blocks
      ..add(HeadingBlock(entry.name, level: 2))
      ..addAll(table);
    widest = math.max(widest, sheet.usedColumns);
  }
  if (blocks.isEmpty) {
    throw const PdfConversionException(
      'This workbook has no values to convert.',
    );
  }
  return PdfPlan(blocks, landscape: widest > 5);
}

/// The table of one sheet (hidden rows and columns left out), plus a line
/// saying so when rows or columns were cut to keep the PDF a sensible size.
List<PdfBlock> _sheetBlocks(Worksheet sheet, {required bool header}) {
  final columns = <int>[
    for (var c = 0; c < sheet.usedColumns; c++)
      if (!sheet.hiddenColumns.contains(c)) c,
  ].take(maxSheetColumns).toList();
  final rows = <List<String>>[];
  var cut = false;
  for (var r = 0; r < sheet.usedRows; r++) {
    if (sheet.hiddenRows.contains(r)) continue;
    if (rows.length >= maxSheetRows) {
      cut = true;
      break;
    }
    rows.add([for (final c in columns) sheet.cell(r, c)?.text ?? '']);
  }
  while (rows.isNotEmpty && rows.last.every((cell) => cell.isEmpty)) {
    rows.removeLast();
  }
  if (rows.isEmpty || columns.isEmpty) return const [];
  final weights = <double>[
    for (var i = 0; i < columns.length; i++)
      math
          .max(
            4,
            math.min(40, rows.map((row) => row[i].length).reduce(math.max)),
          )
          .toDouble(),
  ];
  return [
    TableBlock(rows, weights: weights, header: header),
    if (cut)
      const ParagraphBlock('Only the first $maxSheetRows rows are shown.'),
    if (sheet.usedColumns > columns.length)
      const ParagraphBlock(
        'Only the first $maxSheetColumns columns are shown.',
      ),
  ];
}

/// One landscape page per slide: its title, then its text as bullets.
PdfPlan slidesPlan(Uint8List bytes) {
  final slides = readSlideTexts(bytes);
  if (slides.isEmpty) {
    throw const PdfConversionException(
      'PORTA found no readable slides in this presentation.',
    );
  }
  final blocks = <PdfBlock>[];
  for (final (index, slide) in slides.indexed) {
    if (index > 0) blocks.add(const BreakBlock());
    blocks.add(
      HeadingBlock(slide.title.isEmpty ? 'Slide ${index + 1}' : slide.title),
    );
    for (final line in slide.lines) {
      blocks.add(ParagraphBlock(line, bullet: true));
    }
  }
  return PdfPlan(blocks, landscape: true);
}
