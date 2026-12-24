import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import '../files/file_operations.dart';
import 'pdf_page_tools.dart';

const _channel = MethodChannel('porta/file_picker');

/// Most files one split makes, and most pictures one export makes.
const maxSplitParts = 100;
const maxPictures = 100;

/// Most pages PORTA turns into a smaller picture copy.
const maxShrinkPages = 100;

const _notChangeable =
    'Not available for files opened through the system picker.';

/// Pages chosen by text such as `1-3, 5, 7-9`. Each comma-separated group is
/// one list of pages. Throws [PdfToolException] with a reason for people to
/// read when the text is not a valid choice for a PDF of [total] pages.
List<List<int>> parsePageGroups(String text, int total) {
  final groups = <List<int>>[];
  for (final part in text.split(',')) {
    final piece = part.trim();
    if (piece.isEmpty) continue;
    final match = RegExp(r'^(\d+)\s*(?:[-–]\s*(\d+))?$').firstMatch(piece);
    if (match == null) {
      throw PdfToolException('“$piece” is not a page or a range like 2-5.');
    }
    final first = int.parse(match.group(1)!);
    final last = int.parse(match.group(2) ?? match.group(1)!);
    if (first < 1 || last < first) {
      throw PdfToolException('“$piece” is not a valid range.');
    }
    if (last > total) {
      throw PdfToolException(
        total == 1
            ? 'This PDF has only 1 page.'
            : 'This PDF has only $total pages; “$piece” goes past the end.',
      );
    }
    groups.add([for (var page = first; page <= last; page++) page]);
  }
  if (groups.isEmpty) {
    throw const PdfToolException('Type the pages to use, for example 1-3, 5.');
  }
  return groups;
}

/// Every page from 1 to [total], in groups of [size].
List<List<int>> everyNPages(int total, int size) {
  if (size < 1) {
    throw const PdfToolException('Choose at least one page for each file.');
  }
  return [
    for (var start = 1; start <= total; start += size)
      [
        for (var page = start; page < start + size && page <= total; page++)
          page,
      ],
  ];
}

/// How hard a smaller copy is squeezed.
enum ShrinkLevel {
  balanced('Balanced', 'Sharp enough to read on a screen.', 110, 70),
  smallest('Smallest', 'Smaller files, softer pages.', 72, 50);

  const ShrinkLevel(this.label, this.description, this.dpi, this.quality);

  final String label;
  final String description;
  final int dpi;
  final int quality;
}

/// The result of making a smaller copy.
class ShrinkResult {
  const ShrinkResult(this.saved, this.before, this.after);

  final Uri saved;
  final int before;
  final int after;
}

/// Tools that save new files made from one PDF: split, pictures, text and a
/// smaller copy. The PDF itself is only read, and no existing file is
/// overwritten.
class PdfFileTools {
  const PdfFileTools._();

  static String _path(Uri reference) {
    if (!FileOperations.canModify(reference)) {
      throw const PdfToolException(_notChangeable);
    }
    return reference.toFilePath();
  }

  static String _stem(Uri reference) {
    final name = reference.pathSegments.last;
    return name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
  }

  static Future<Uri> _save(Uri reference, String name, Uint8List bytes) async {
    try {
      return await FileOperations.saveNewNextTo(reference, name, bytes);
    } on FileOperationException catch (error) {
      throw PdfToolException(error.message);
    }
  }

  /// How many pages the PDF has.
  static Future<int> pageCount(Uri reference) =>
      PdfPageTools.pageCount(_path(reference));

  /// Saves one new PDF for each of [groups] of pages, beside the original,
  /// named like `report (pages 1-3).pdf`. Returns the new files.
  static Future<List<Uri>> split(Uri reference, List<List<int>> groups) async {
    final path = _path(reference);
    if (groups.isEmpty) {
      throw const PdfToolException('Choose at least one page.');
    }
    if (groups.length > maxSplitParts) {
      throw const PdfToolException(
        'That would make more than $maxSplitParts files. Choose fewer parts.',
      );
    }
    // Build every part before saving any, so a problem leaves nothing behind.
    final parts = <(String, Uint8List)>[];
    for (final pages in groups) {
      final bytes = await PdfPageTools.build([
        for (final page in pages) PdfPageChoice(path, page),
      ]);
      parts.add((
        '${_stem(reference)} (${PdfPageTools.describePages(pages)}).pdf',
        bytes,
      ));
    }
    final saved = <Uri>[];
    for (final (name, bytes) in parts) {
      saved.add(await _save(reference, name, bytes));
    }
    return saved;
  }

  static Future<PdfDocument> _open(String path) async {
    await pdfrxFlutterInitialize();
    try {
      return await PdfDocument.openFile(path);
    } on PdfPasswordException {
      throw const PdfToolException(
        'A protected PDF cannot be changed. PORTA does not remove passwords.',
      );
    } on PdfException {
      throw const PdfToolException('This PDF could not be read.');
    }
  }

  /// Saves each of [pages] (first is 1) as a PNG picture beside the PDF, named
  /// like `report page 03.png`. Returns the new files.
  static Future<List<Uri>> pagesToPictures(
    Uri reference,
    List<int> pages,
  ) async {
    final path = _path(reference);
    if (pages.isEmpty) {
      throw const PdfToolException('Choose at least one page.');
    }
    if (pages.length > maxPictures) {
      throw const PdfToolException(
        'Choose at most $maxPictures pages to save as pictures.',
      );
    }
    final document = await _open(path);
    try {
      final width = '${document.pages.length}'.length;
      final saved = <Uri>[];
      for (final number in pages) {
        if (number < 1 || number > document.pages.length) {
          throw PdfToolException('Page $number does not exist.');
        }
        final page = document.pages[number - 1];
        final longest = page.width > page.height ? page.width : page.height;
        final scale = math.min(2.0, 2400 / longest);
        final rendered = await page.render(
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
          backgroundColor: 0xFFFFFFFF,
        );
        if (rendered == null) {
          throw PdfToolException('Page $number could not be drawn.');
        }
        final ui.Image image;
        try {
          image = await rendered.createImage();
        } finally {
          rendered.dispose();
        }
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (data == null) {
          throw PdfToolException('Page $number could not be saved.');
        }
        final name =
            '${_stem(reference)} page ${'$number'.padLeft(width, '0')}.png';
        saved.add(await _save(reference, name, data.buffer.asUint8List()));
      }
      return saved;
    } finally {
      await document.dispose();
    }
  }

  /// Saves the text of the PDF as `report.txt` beside it, with a line between
  /// pages. Throws when the PDF has no text PORTA can read, such as a scan.
  static Future<Uri> extractText(Uri reference) async {
    final document = await _open(_path(reference));
    try {
      final buffer = StringBuffer();
      var any = false;
      for (final (index, page) in document.pages.indexed) {
        final text = (await page.loadText())?.fullText.trim() ?? '';
        if (text.isNotEmpty) any = true;
        if (index > 0) buffer.write('\n\n--- Page ${index + 1} ---\n\n');
        buffer.write(text);
      }
      if (!any) {
        throw const PdfToolException(
          'This PDF has no text PORTA can read. It may be a scan.',
        );
      }
      return await _save(
        reference,
        '${_stem(reference)}.txt',
        Uint8List.fromList(utf8.encode(buffer.toString())),
      );
    } finally {
      await document.dispose();
    }
  }

  /// Saves a smaller copy made of pictures of the pages, beside the PDF, named
  /// like `report (smaller).pdf`. Text can no longer be selected or searched in
  /// the copy. Nothing is saved, and a reason is given, when the copy would not
  /// be clearly smaller.
  static Future<ShrinkResult> shrink(
    Uri reference, {
    ShrinkLevel level = ShrinkLevel.balanced,
  }) async {
    final path = _path(reference);
    final before = await File(path).length();
    final pages = await _renderPages(reference, level);
    await pdfrxFlutterInitialize();
    final sources = <PdfDocument>[];
    PdfDocument? target;
    try {
      for (final (index, page) in pages.indexed) {
        sources.add(
          await PdfDocument.createFromJpegData(
            page.jpeg,
            width: page.width,
            height: page.height,
            sourceName: 'porta-shrink-$index',
          ),
        );
      }
      target = await PdfDocument.createNew(sourceName: 'PORTA smaller copy');
      target.pages = [for (final source in sources) source.pages.single];
      if (!await target.assemble()) {
        throw const PdfToolException(
          'The smaller copy could not be put together.',
        );
      }
      final bytes = await target.encodePdf();
      if (bytes.length >= before * 0.9) {
        throw PdfToolException(
          'A copy made of pictures would not be clearly smaller '
          '(${_size(bytes.length)} instead of ${_size(before)}), so nothing was saved.',
        );
      }
      final saved = await _save(
        reference,
        '${_stem(reference)} (smaller).pdf',
        bytes,
      );
      return ShrinkResult(saved, before, bytes.length);
    } finally {
      await target?.dispose();
      for (final source in sources) {
        await source.dispose();
      }
    }
  }

  static Future<List<({Uint8List jpeg, double width, double height})>>
  _renderPages(Uri reference, ShrinkLevel level) async {
    try {
      final result = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'renderPdfPages',
        {
          'uri': reference.toString(),
          'dpi': level.dpi,
          'quality': level.quality,
          'maxPages': maxShrinkPages,
        },
      );
      if (result == null || result.isEmpty) {
        throw const PdfToolException('This PDF has no pages to copy.');
      }
      return [
        for (final page in result)
          (
            jpeg: page['jpeg']! as Uint8List,
            width: (page['width']! as num).toDouble(),
            height: (page['height']! as num).toDouble(),
          ),
      ];
    } on PlatformException catch (error) {
      throw PdfToolException(error.message ?? 'This PDF could not be copied.');
    } on MissingPluginException {
      throw const PdfToolException('This device cannot make smaller copies.');
    }
  }

  static String _size(int bytes) => bytes >= 1 << 20
      ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).round()} KB';
}
