import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:office_viewer/office_viewer.dart' as office;
import 'package:pdfrx/pdfrx.dart';

import '../documents/domain/document_item.dart';
import '../documents/presentation/document_preview_cards.dart';
import '../documents/presentation/document_thumbnails.dart';
import '../documents/spreadsheet/delimited_reader.dart';
import '../documents/spreadsheet/sheet_model.dart';
import '../documents/spreadsheet/xlsx_reader.dart';
import 'preview.dart';

/// Larger files are not read just to be looked at, as for the list's pictures.
const previewPdfBytes = 32 << 20;
const previewOfficeBytes = 8 << 20;

/// A document as the card shows it.
PreviewEntry documentPreviewEntry(
  DocumentItem item, {
  required VoidCallback open,
  VoidCallback? select,
  VoidCallback? menu,
}) => PreviewEntry(
  name: item.name,
  icon: item.family.icon,
  bytes: item.details.byteLength,
  modified: item.modified,
  source: () => documentPreview(item),
  open: open,
  select: select,
  menu: menu,
);

/// What a document shows in the card, by its kind.
PreviewSource documentPreview(DocumentItem item) {
  final kind = DocumentThumbnails.kindOf(item);
  if (kind == null) return NoPreview();
  if (item.reference.scheme != 'file') {
    return NoPreview('Only files stored on this device can be previewed.');
  }
  if (!DocumentThumbnails.supports(
    item,
    previewPdfBytes,
    maxOfficeBytes: previewOfficeBytes,
  )) {
    return NoPreview('This file is too large to preview. Open it instead.');
  }
  final path = item.reference.toFilePath();
  return switch (kind) {
    PreviewKind.pdf => PdfPreview(path),
    PreviewKind.office => OfficePreview(path),
    PreviewKind.workbook => WorkbookPreview(path),
    PreviewKind.delimited => DelimitedPreview(path),
    PreviewKind.text => TextPreview(path, html: false),
    PreviewKind.html => TextPreview(path, html: true),
  };
}

/// Real pages, drawn as they are turned to.
class PdfPreview extends PreviewSource {
  PdfPreview(this.path);

  final String path;
  PdfDocument? _document;
  bool _disposed = false;

  @override
  Future<void> load() async {
    await pdfrxFlutterInitialize();
    final PdfDocument document;
    try {
      document = await PdfDocument.openFile(path);
    } on PdfPasswordException {
      throw const PreviewUnavailable(
        'This PDF is protected. Open it to give its password.',
      );
    }
    if (_disposed) {
      await document.dispose();
      return;
    }
    if (document.pages.isEmpty) {
      await document.dispose();
      throw const PreviewUnavailable('This PDF has no pages.');
    }
    _document = document;
  }

  @override
  int get steps => _document?.pages.length ?? 1;

  @override
  String label(int step) => 'Page ${step + 1} of $steps';

  @override
  Widget build(BuildContext context, int step) => Padding(
    padding: const EdgeInsets.all(8),
    child: PdfPageView(
      key: ValueKey(step),
      document: _document!,
      pageNumber: step + 1,
      maximumDpi: 144,
      decoration: const BoxDecoration(color: Colors.white),
    ),
  );

  @override
  void dispose() {
    _disposed = true;
    unawaited(_document?.dispose());
    _document = null;
  }
}

/// Word pages and PowerPoint slides, drawn by the Office engine one at a time.
class OfficePreview extends PreviewSource {
  OfficePreview(this.path);

  final String path;
  office.OfficeDocumentHandle? _handle;
  bool _slides = false;
  bool _disposed = false;

  /// One drawing at a time; a page passed over is not drawn.
  Future<void> _queue = Future.value();
  int _wanted = 0;

  @override
  Future<void> load() async {
    final handle = await DocumentThumbnails.openOffice(path);
    if (_disposed) {
      await handle?.close();
      return;
    }
    if (handle == null || handle.parts.isEmpty) {
      await handle?.close();
      throw const PreviewUnavailable('There is nothing to show in this file.');
    }
    _handle = handle;
    _slides = path.toLowerCase().endsWith('.pptx');
  }

  @override
  int get steps => _handle?.parts.length ?? 1;

  @override
  String label(int step) =>
      '${_slides ? 'Slide' : 'Page'} ${step + 1} of $steps';

  Future<ui.Image?> _draw(int step, double width) {
    _wanted = step;
    final drawn = _queue.then((_) async {
      final handle = _handle;
      if (_disposed || handle == null || _wanted != step) return null;
      final part = handle.parts[step];
      if (part.size.width <= 0 || part.size.height <= 0) return null;
      final tile = await handle.renderTile(
        office.TileRequest(
          partIndex: step,
          region: Offset.zero & part.size,
          scale: DocumentThumbnails.pageScale(part.size, width),
        ),
      );
      return DocumentThumbnails.onPaper(tile.rgba, tile.width, tile.height);
    });
    _queue = drawn.then((_) {}, onError: (_) {});
    return drawn;
  }

  @override
  Widget build(BuildContext context, int step) => Padding(
    padding: const EdgeInsets.all(8),
    child: _Drawn(key: ValueKey(step), draw: () => _draw(step, 1000)),
  );

  @override
  void dispose() {
    _disposed = true;
    final handle = _handle;
    _handle = null;
    unawaited(_queue.then((_) => handle?.close()));
  }
}

/// Shows the picture [draw] makes, and frees it.
class _Drawn extends StatefulWidget {
  const _Drawn({super.key, required this.draw});

  final Future<ui.Image?> Function() draw;

  @override
  State<_Drawn> createState() => _DrawnState();
}

class _DrawnState extends State<_Drawn> {
  ui.Image? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    ui.Image? image;
    try {
      image = await widget.draw();
    } on Object {
      image = null;
    }
    if (!mounted) {
      image?.dispose();
      return;
    }
    setState(() {
      _image = image;
      _failed = image == null;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _image != null
      ? InteractiveViewer(
          child: RawImage(image: _image, fit: BoxFit.contain),
        )
      : Center(
          child: _failed
              ? const Text('This page could not be drawn.')
              : const CircularProgressIndicator(),
        );
}

/// The cells of a workbook; the line moves between its sheets.
class WorkbookPreview extends PreviewSource {
  WorkbookPreview(this.path);

  final String path;
  XlsxWorkbook? _workbook;
  final _sheets = <int, Future<Worksheet?>>{};

  /// One sheet is read at a time; a sheet passed over is not read.
  Future<void> _queue = Future.value();
  int _wanted = 0;
  bool _disposed = false;

  Future<Worksheet?> _read(int step) {
    _wanted = step;
    final read = _queue.then<Worksheet?>((_) {
      if (_disposed || _wanted != step) {
        _sheets.remove(step);
        return null;
      }
      return _workbook!.readSheet(_workbook!.visibleSheets[step]);
    });
    _queue = read.then((_) {}, onError: (_) {});
    return read;
  }

  @override
  void dispose() => _disposed = true;

  @override
  Future<void> load() async {
    // The size listed may be unknown, or the file grown since.
    if (await File(path).length() > previewOfficeBytes) {
      throw const PreviewUnavailable(
        'This file is too large to preview. Open it instead.',
      );
    }
    final workbook = await XlsxWorkbook.open(
      await File(path).readAsBytes(),
      limits: const XlsxLimits(maxCells: 20000),
    );
    if (workbook.visibleSheets.isEmpty) {
      throw const PreviewUnavailable('There is nothing to show in this file.');
    }
    _workbook = workbook;
  }

  @override
  int get steps => _workbook?.visibleSheets.length ?? 1;

  @override
  String label(int step) =>
      '${_workbook!.visibleSheets[step].name} · sheet ${step + 1} of $steps';

  @override
  Widget build(BuildContext context, int step) => FutureBuilder(
    key: ValueKey(step),
    future: _sheets[step] ??= _read(step),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('This sheet could not be read.'));
      }
      final sheet = snapshot.data;
      return sheet == null
          ? const Center(child: CircularProgressIndicator())
          : _Cells(sheet);
    },
  );
}

/// The start of a CSV or TSV file as cells.
class DelimitedPreview extends PreviewSource {
  DelimitedPreview(this.path);

  final String path;
  Worksheet? _sheet;

  @override
  Future<void> load() async {
    _sheet = readDelimitedSync(
      await _head(path, 64 * 1024),
      extension: path.toLowerCase().endsWith('.tsv') ? 'tsv' : 'csv',
    ).sheet;
    if (_sheet!.usedRows == 0) {
      throw const PreviewUnavailable('This file is empty.');
    }
  }

  @override
  Widget build(BuildContext context, int step) => _Cells(_sheet!);
}

/// The first cells of a sheet, scrolled both ways.
class _Cells extends StatelessWidget {
  const _Cells(this.sheet);

  static const _rows = 200;
  static const _columns = 20;

  final Worksheet sheet;

  @override
  Widget build(BuildContext context) {
    final rows = math.min(sheet.usedRows, _rows);
    final columns = math.min(sheet.usedColumns, _columns);
    if (rows == 0 || columns == 0) {
      return const Center(child: Text('This sheet is empty.'));
    }
    final colors = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(8),
        child: ColoredBox(
          color: colors.surface,
          child: Table(
            defaultColumnWidth: const FixedColumnWidth(104),
            border: TableBorder.all(color: colors.outlineVariant),
            children: [
              for (var row = 0; row < rows; row++)
                TableRow(
                  children: [
                    for (var column = 0; column < columns; column++)
                      Padding(
                        padding: const EdgeInsets.all(5),
                        child: Text(
                          sheet.cell(row, column)?.text ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The start of a text file, or of a web page without its markup.
class TextPreview extends PreviewSource {
  TextPreview(this.path, {required this.html});

  final String path;
  final bool html;
  String _text = '';

  @override
  Future<void> load() async {
    final bytes = await _head(path, 64 * 1024);
    final utf16 =
        bytes.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
            (bytes[0] == 0xfe && bytes[1] == 0xff));
    // The read may stop inside a character, so a bad byte is not an error.
    final text = utf16
        ? decodeText(bytes).text
        : utf8.decode(bytes, allowMalformed: true);
    _text = html ? htmlToPreviewText(text) : text;
    if (_text.trim().isEmpty) {
      throw const PreviewUnavailable('This file is empty.');
    }
  }

  @override
  Widget build(BuildContext context, int step) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Text(_text, style: Theme.of(context).textTheme.bodyMedium),
  );
}

Future<Uint8List> _head(String path, int count) async {
  final file = await File(path).open();
  try {
    return await file.read(count);
  } finally {
    await file.close();
  }
}
