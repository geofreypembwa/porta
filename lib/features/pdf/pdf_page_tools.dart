import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

/// One page to put in a new PDF: page [page] (first is 1) of the PDF at
/// [path], turned clockwise by [quarterTurns] quarter turns.
class PdfPageChoice {
  const PdfPageChoice(this.path, this.page, {this.quarterTurns = 0});

  final String path;
  final int page;
  final int quarterTurns;
}

/// Why a PDF could not be built.
class PdfToolException implements Exception {
  const PdfToolException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Builds new PDFs from the pages of existing ones: extract, delete, rotate,
/// reorder and merge are all "these pages, in this order". The sources are only
/// read; the result is returned as bytes for the caller to save as a new file.
class PdfPageTools {
  const PdfPageTools._();

  static const maxPages = 2000;
  static const maxSources = 20;

  static Future<Uint8List> build(List<PdfPageChoice> choices) async {
    if (choices.isEmpty) {
      throw const PdfToolException('Choose at least one page.');
    }
    if (choices.length > maxPages) {
      throw const PdfToolException('That is more than $maxPages pages.');
    }
    final paths = <String>{for (final choice in choices) choice.path};
    if (paths.length > maxSources) {
      throw const PdfToolException(
        'Choose at most $maxSources PDFs to put together.',
      );
    }
    await pdfrxFlutterInitialize();
    final documents = <String, PdfDocument>{};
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
        final source = documents[choice.path]!.pages;
        if (choice.page < 1 || choice.page > source.length) {
          throw PdfToolException('Page ${choice.page} does not exist.');
        }
        var page = source[choice.page - 1];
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
      for (final document in documents.values) {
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
