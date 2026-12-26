import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:office_viewer/office_viewer.dart' as office;
import 'package:office_viewer_engine_dart/office_viewer_engine_dart.dart'
    show DartOfficeEngine, ResourceLimits;
import 'package:pdfrx/pdfrx.dart';

import '../../files/file_access.dart';
import '../../office/office_package.dart';
import '../domain/document_item.dart';
import '../spreadsheet/delimited_reader.dart';
import '../spreadsheet/xlsx_reader.dart';
import '../text_format.dart';
import 'document_preview_cards.dart';

/// What a document's picture is made from.
enum PreviewKind {
  /// The first page, drawn by PDFium.
  pdf,

  /// The first page or slide, drawn by the Office engine.
  office,

  /// The first cells of a workbook, drawn by PORTA.
  workbook,

  /// The first cells of delimited text, drawn by PORTA.
  delimited,

  /// The first lines of a text file, drawn by PORTA.
  text,

  /// The first lines of a web page without its markup, drawn by PORTA.
  html,
}

/// Pictures of documents for the list and the grid: the first page of a PDF,
/// Word or PowerPoint file, the first cells of a spreadsheet, or the first
/// lines of a text file. Files that are not plain files on this device, are
/// protected, damaged or too large keep their type icon.
///
/// Pictures are made one at a time, and a picture nobody is waiting for any
/// more (the row scrolled away) is skipped. A small cache keeps the latest
/// ones in memory. Nothing is written to disk and nothing is sent anywhere.
class DocumentThumbnails {
  DocumentThumbnails({
    this.maxEntries = 80,
    this.maxBytes = 32 << 20,
    this.maxOfficeBytes = 8 << 20,
    this.width = 240,
    Future<ui.Image?> Function(String path, PreviewKind kind, int width)?
    render,
  }) : _render = render ?? _renderPreview;

  final int maxEntries;

  /// Larger PDFs are not opened just to draw a thumbnail.
  final int maxBytes;

  /// The same for Word, PowerPoint and Excel files, which are read whole.
  final int maxOfficeBytes;
  final int width;
  final Future<ui.Image?> Function(String path, PreviewKind kind, int width)
  _render;

  final _cache = <String, ui.Image?>{};
  final _jobs = <String, _Job>{};
  Future<void> _queue = Future.value();
  bool _disposed = false;

  /// How [item] is pictured, or null when it keeps its icon.
  static PreviewKind? kindOf(DocumentItem item) {
    switch (item.extension) {
      case 'pdf':
        return PreviewKind.pdf;
      case 'docx' || 'pptx':
        return PreviewKind.office;
      case 'xlsx' || 'xlsm':
        return PreviewKind.workbook;
      case 'csv' || 'tsv':
        return PreviewKind.delimited;
      case 'html' || 'htm':
        return PreviewKind.html;
    }
    final text = TextFormat.fromHints(item.extension, null);
    return text == null || text == TextFormat.html ? null : PreviewKind.text;
  }

  /// Whether [item] gets a picture: a plain file of a known kind that is not
  /// too large to open just for a picture.
  static bool supports(
    DocumentItem item,
    int maxBytes, {
    int maxOfficeBytes = 8 << 20,
  }) {
    if (item.reference.scheme != 'file') return false;
    final kind = kindOf(item);
    if (kind == null) return false;
    final size = item.details.byteLength;
    final limit = switch (kind) {
      PreviewKind.pdf => maxBytes,
      PreviewKind.office || PreviewKind.workbook => maxOfficeBytes,
      // Only the start of these is read, whatever their size.
      PreviewKind.delimited || PreviewKind.text || PreviewKind.html => null,
    };
    return limit == null || size == null || size <= limit;
  }

  bool _supports(DocumentItem item) =>
      supports(item, maxBytes, maxOfficeBytes: maxOfficeBytes);

  /// The picture for [item], or null when there is none. The same file with
  /// the same size and date is drawn once. Call [release] when the picture is
  /// no longer wanted before it arrives.
  Future<ui.Image?> of(DocumentItem item) {
    if (_disposed || !_supports(item)) return Future.value();
    final key = '${item.reference}|${item.signature}';
    if (_cache.containsKey(key)) {
      final image = _cache.remove(key);
      _cache[key] = image;
      return Future.value(image);
    }
    final job = _jobs[key] ??= _start(
      key,
      item.reference.toFilePath(),
      kindOf(item)!,
    );
    job.listeners++;
    return job.done.future;
  }

  /// Says that one caller of [of] no longer waits. A picture nobody waits for
  /// is not made when its turn comes.
  void release(DocumentItem item) {
    final job = _jobs['${item.reference}|${item.signature}'];
    if (job != null && job.listeners > 0) job.listeners--;
  }

  _Job _start(String key, String path, PreviewKind kind) {
    final job = _Job();
    _queue = _queue.then((_) async {
      if (_disposed || job.listeners <= 0) {
        _jobs.remove(key);
        job.done.complete(null);
        return;
      }
      ui.Image? image;
      try {
        image = await _render(path, kind, width);
      } on Object {
        image = null;
      }
      _jobs.remove(key);
      if (_disposed) {
        image?.dispose();
        job.done.complete(null);
        return;
      }
      _cache[key] = image;
      while (_cache.length > maxEntries) {
        _cache.remove(_cache.keys.first)?.dispose();
      }
      job.done.complete(image);
    });
    return job;
  }

  void dispose() {
    _disposed = true;
    for (final image in _cache.values) {
      image?.dispose();
    }
    _cache.clear();
  }

  static Future<ui.Image?> _renderPreview(
    String path,
    PreviewKind kind,
    int width,
  ) => switch (kind) {
    PreviewKind.pdf => _renderPdf(path, width),
    PreviewKind.office => _renderOffice(path, width),
    PreviewKind.workbook => _renderWorkbook(path, width),
    PreviewKind.delimited => _renderDelimited(path, width),
    PreviewKind.text => _renderText(path, width, html: false),
    PreviewKind.html => _renderText(path, width, html: true),
  };

  static Future<ui.Image?> _renderPdf(String path, int width) async {
    await pdfrxFlutterInitialize();
    final document = await PdfDocument.openFile(path);
    try {
      if (document.pages.isEmpty) return null;
      final page = document.pages.first;
      final height = (width * page.height / page.width).round().clamp(
        1,
        width * 3,
      );
      final image = await page.render(
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        annotationRenderingMode: PdfAnnotationRenderingMode.none,
      );
      if (image == null) return null;
      try {
        return await image.createImage();
      } finally {
        image.dispose();
      }
    } finally {
      await document.dispose();
    }
  }

  /// Word and PowerPoint go through the same admission checks as opening the
  /// file (size, entries, macros, encryption), and the same engine. Close the
  /// handle when done.
  static Future<office.OfficeDocumentHandle?> openOffice(String path) async {
    final package = await readOfficePackage(LocalFileAccess(path));
    if (package == null) return null;
    final engine = DartOfficeEngine(
      limits: const ResourceLimits(
        maxCompressedBytes: officeMaxBytes,
        maxUncompressedBytes: 48 * 1024 * 1024,
        maxEntries: 1500,
        maxXmlDepth: 64,
        maxSlideShapes: 1200,
        maxTableCells: 10000,
      ),
    );
    return engine.open(
      office.DocumentSource.bytes(
        package.bytes,
        fileName: 'document.${package.kind.label.toLowerCase()}',
      ),
      options: const office.OpenOptions(maxBytes: officeMaxBytes),
    );
  }

  static Future<ui.Image?> _renderOffice(String path, int width) async {
    final handle = await openOffice(path);
    if (handle == null) return null;
    try {
      if (handle.parts.isEmpty) return null;
      final part = handle.parts.first;
      if (part.size.width <= 0 || part.size.height <= 0) return null;
      final scale = pageScale(part.size, width.toDouble());
      final tile = await handle.renderTile(
        office.TileRequest(
          partIndex: 0,
          region: Offset.zero & part.size,
          scale: scale,
        ),
      );
      return await onPaper(tile.rgba, tile.width, tile.height);
    } finally {
      await handle.close();
    }
  }

  /// How much to scale a page of [size] to be [width] wide. A page far taller
  /// than wide, or of absurd size, is scaled by its height instead, so a
  /// crafted file cannot ask for an enormous picture.
  static double pageScale(Size size, double width) =>
      math.min(width / size.width, width * 3 / size.height);

  /// Draws the engine's pixels (premultiplied, possibly transparent) over a
  /// white sheet, so an unpainted page is not see-through.
  static Future<ui.Image?> onPaper(
    Uint8List rgba,
    int width,
    int height,
  ) async {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return null;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawImage(frame.image, Offset.zero, Paint());
    frame.image.dispose();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  static Future<ui.Image?> _renderWorkbook(String path, int width) async {
    final bytes = await File(path).readAsBytes();
    // Only the first cells are drawn, so reading stops early.
    final workbook = await XlsxWorkbook.open(
      bytes,
      limits: const XlsxLimits(maxCells: 400),
    );
    final sheets = workbook.visibleSheets;
    if (sheets.isEmpty) return null;
    final sheet = await workbook.readSheet(sheets.first);
    return renderTableCard(sheet, width: width);
  }

  static Future<ui.Image?> _renderDelimited(String path, int width) async {
    final bytes = await _head(path, 16 * 1024);
    final table = readDelimitedSync(
      bytes,
      extension: path.toLowerCase().endsWith('.tsv') ? 'tsv' : 'csv',
    );
    return renderTableCard(table.sheet, width: width);
  }

  static Future<ui.Image?> _renderText(
    String path,
    int width, {
    required bool html,
  }) async {
    final bytes = await _head(path, html ? 32 * 1024 : 8 * 1024);
    final utf16 =
        bytes.length >= 2 &&
        ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
            (bytes[0] == 0xfe && bytes[1] == 0xff));
    // The read may stop inside a character, so a bad byte is not an error.
    final text = utf16
        ? decodeText(bytes).text
        : utf8.decode(bytes, allowMalformed: true);
    return renderTextCard(html ? htmlToPreviewText(text) : text, width: width);
  }

  static Future<Uint8List> _head(String path, int count) async {
    final file = await File(path).open();
    try {
      return await file.read(count);
    } finally {
      await file.close();
    }
  }
}

class _Job {
  int listeners = 0;
  final done = Completer<ui.Image?>();
}

/// Draws [item]'s picture when it has one, and its type icon otherwise. Gives
/// the picture up if it scrolls away before it is made.
class DocumentThumbnail extends StatefulWidget {
  const DocumentThumbnail({
    super.key,
    required this.item,
    required this.thumbnails,
    this.iconSize = 40,
  });

  final DocumentItem item;

  /// Null shows the icon only, for when previews are switched off.
  final DocumentThumbnails? thumbnails;
  final double iconSize;

  @override
  State<DocumentThumbnail> createState() => _DocumentThumbnailState();
}

class _DocumentThumbnailState extends State<DocumentThumbnail> {
  ui.Image? _image;
  bool _waiting = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DocumentThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.reference != widget.item.reference ||
        oldWidget.item.signature != widget.item.signature ||
        oldWidget.thumbnails != widget.thumbnails) {
      _giveUp(oldWidget.thumbnails, oldWidget.item);
      _image = null;
      unawaited(_load());
    }
  }

  void _giveUp(DocumentThumbnails? thumbnails, DocumentItem item) {
    if (_waiting) thumbnails?.release(item);
    _waiting = false;
  }

  Future<void> _load() async {
    final item = widget.item;
    final thumbnails = widget.thumbnails;
    if (thumbnails == null) return;
    _waiting = true;
    final image = await thumbnails.of(item);
    if (_disposed || !mounted || item != widget.item) return;
    _waiting = false;
    setState(() => _image = image);
  }

  @override
  void dispose() {
    _disposed = true;
    _giveUp(widget.thumbnails, widget.item);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final image = _image;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: image == null
          ? Center(
              child: Icon(
                widget.item.family.icon,
                size: widget.iconSize,
                color: colors.onSurfaceVariant,
              ),
            )
          : RawImage(
              image: image,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              filterQuality: FilterQuality.medium,
            ),
    );
  }
}
