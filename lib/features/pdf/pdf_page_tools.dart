import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

/// One page to put in a new PDF, turned clockwise by [quarterTurns] quarter
/// turns.
sealed class PdfPageSource {
  const PdfPageSource({this.quarterTurns = 0});

  final int quarterTurns;
}

/// Page [page] (first is 1) of the PDF at [path].
final class PdfPageChoice extends PdfPageSource {
  const PdfPageChoice(this.path, this.page, {super.quarterTurns});

  final String path;
  final int page;
}

/// A picture on a page of its own. It is read only when its page is made, so
/// many pictures are never decoded at once.
final class PdfPictureChoice extends PdfPageSource {
  const PdfPictureChoice(this.load, {super.quarterTurns});

  final Future<PdfPicture> Function() load;
}

/// A JPEG and the size of its page, in points (1/72 inch).
class PdfPicture {
  const PdfPicture(this.jpeg, {required this.width, required this.height});

  final Uint8List jpeg;
  final double width;
  final double height;
}

/// Why a PDF could not be built.
class PdfToolException implements Exception {
  const PdfToolException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Builds new PDFs from the pages of existing ones: extract, delete, rotate,
/// reorder, merge and pictures are all "these pages, in this order". The sources are only
/// read; the result is returned as bytes for the caller to save as a new file.
class PdfPageTools {
  const PdfPageTools._();

  static const maxPages = 2000;
  static const maxSources = 20;
  static const maxPicturePages = 100;

  static Future<Uint8List> build(List<PdfPageSource> choices) async {
    if (choices.isEmpty) {
      throw const PdfToolException('Choose at least one page.');
    }
    if (choices.length > maxPages) {
      throw const PdfToolException('That is more than $maxPages pages.');
    }
    final paths = {
      for (final choice in choices.whereType<PdfPageChoice>()) choice.path,
    };
    if (paths.length > maxSources) {
      throw const PdfToolException(
        'Choose at most $maxSources PDFs to put together.',
      );
    }
    if (choices.whereType<PdfPictureChoice>().length > maxPicturePages) {
      throw const PdfToolException(
        'Choose at most $maxPicturePages pictures for one PDF.',
      );
    }
    await pdfrxFlutterInitialize();
    final documents = <String, PdfDocument>{};
    final pictures = <PdfDocument>[];
    try {
      for (final path in paths) {
        try {
          documents[path] = await PdfDocument.openFile(path);
        } on PdfPasswordException {
          throw const PdfToolException(
            'A protected PDF cannot be changed. PORTA does not remove passwords.',
          );
        } on PdfException {
          throw const PdfToolException(
            'One of the PDFs could not be read, so no new file was made.',
          );
        }
      }
      final pages = <PdfPage>[];
      for (final choice in choices) {
        PdfPage page;
        switch (choice) {
          case PdfPageChoice(:final path, page: final number):
            final source = documents[path]!.pages;
            if (number < 1 || number > source.length) {
              throw PdfToolException('Page $number does not exist.');
            }
            page = source[number - 1];
          case PdfPictureChoice(:final load):
            final picture = await load();
            final document = await PdfDocument.createFromJpegData(
              picture.jpeg,
              width: picture.width,
              height: picture.height,
              sourceName: 'porta-picture-${pictures.length}',
            );
            pictures.add(document);
            page = document.pages.single;
        }
        for (var turn = 0; turn < choice.quarterTurns % 4; turn++) {
          page = page.rotatedCW90();
        }
        pages.add(page);
      }
      // The result is built in a new document, so the sources are never
      // modified, and assembling makes it independent of them.
      final target = await PdfDocument.createNew(sourceName: 'PORTA pages');
      try {
        target.pages = pages;
        if (!await target.assemble()) {
          throw const PdfToolException(
            'The new PDF could not be put together.',
          );
        }
        return await target.encodePdf();
      } finally {
        await target.dispose();
      }
    } finally {
      for (final document in [...documents.values, ...pictures]) {
        await document.dispose();
      }
    }
  }

  /// How many pages the PDF at [path] has.
  static Future<int> pageCount(String path) async {
    await pdfrxFlutterInitialize();
    PdfDocument document;
    try {
      document = await PdfDocument.openFile(path);
    } on PdfPasswordException {
      throw const PdfToolException(
        'A protected PDF cannot be changed. PORTA does not remove passwords.',
      );
    } on PdfException {
      throw const PdfToolException(
        'One of the PDFs could not be read, so no new file was made.',
      );
    }
    try {
      return document.pages.length;
    } finally {
      await document.dispose();
    }
  }

  /// All the pages of every PDF in [paths], in that order, as one new PDF.
  static Future<Uint8List> merge(List<String> paths) async {
    final choices = <PdfPageChoice>[];
    for (final path in paths) {
      final count = await pageCount(path);
      for (var page = 1; page <= count; page++) {
        choices.add(PdfPageChoice(path, page));
      }
    }
    return build(choices);
  }

  /// A short description of [pages] for a file name: `pages 2-4, 7`.
  static String describePages(List<int> pages) {
    final sorted = [...pages]..sort();
    final parts = <String>[];
    var start = 0;
    while (start < sorted.length) {
      var end = start;
      while (end + 1 < sorted.length && sorted[end + 1] == sorted[end] + 1) {
        end++;
      }
      parts.add(
        end == start ? '${sorted[start]}' : '${sorted[start]}-${sorted[end]}',
      );
      start = end + 1;
    }
    return '${sorted.length == 1 ? 'page' : 'pages'} ${parts.join(', ')}';
  }
}
