import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

const _channel = MethodChannel('porta/file_picker');

/// One piece of a document to put on a PDF page, in reading order.
sealed class PdfBlock {
  const PdfBlock();

  Map<String, Object?> toMap();
}

/// A title or heading. [level] is 1 (largest) to 3.
final class HeadingBlock extends PdfBlock {
  const HeadingBlock(this.text, {this.level = 1});

  final String text;
  final int level;

  @override
  Map<String, Object?> toMap() => {
    'type': 'heading',
    'level': level.clamp(1, 3),
    'text': text,
  };
}

/// A paragraph, or one bullet of a list.
final class ParagraphBlock extends PdfBlock {
  const ParagraphBlock(this.text, {this.bullet = false});

  final String text;
  final bool bullet;

  @override
  Map<String, Object?> toMap() => {
    'type': 'paragraph',
    'text': text,
    'bullet': bullet,
  };
}

/// Text in a fixed-width face, kept as it was written.
final class MonoBlock extends PdfBlock {
  const MonoBlock(this.text);

  final String text;

  @override
  Map<String, Object?> toMap() => {'type': 'mono', 'text': text};
}

/// A grid of text. [weights] are the relative widths of the columns; the first
/// row is a header when [header] is true.
final class TableBlock extends PdfBlock {
  const TableBlock(this.rows, {this.weights, this.header = false});

  final List<List<String>> rows;
  final List<double>? weights;
  final bool header;

  @override
  Map<String, Object?> toMap() => {
    'type': 'table',
    'rows': rows,
    'weights': ?weights,
    'header': header,
  };
}

/// A picture on a page of its own, read from [reference] by the phone.
final class ImageBlock extends PdfBlock {
  const ImageBlock(this.reference);

  final Uri reference;

  @override
  Map<String, Object?> toMap() => {
    'type': 'image',
    'uri': reference.toString(),
  };
}

/// Starts a new page.
final class BreakBlock extends PdfBlock {
  const BreakBlock();

  @override
  Map<String, Object?> toMap() => {'type': 'break'};
}

/// What to lay out as a PDF: a stream of blocks on A4 pages.
class PdfPlan {
  const PdfPlan(this.blocks, {this.landscape = false});

  final List<PdfBlock> blocks;
  final bool landscape;

  Map<String, Object?> toMap() => {
    'landscape': landscape,
    'blocks': [for (final block in blocks) block.toMap()],
  };
}

/// Why a PDF could not be made; the message is for the person to read.
class PdfConversionException implements Exception {
  const PdfConversionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Whether this platform can lay a document out as a PDF.
bool get canConvertToPdf => debugConvertAvailable ?? Platform.isAndroid;

/// Lets tests pretend the phone can lay out PDFs.
@visibleForTesting
bool? debugConvertAvailable;

/// Lays [plan] out and returns the PDF's bytes. Nothing is saved here.
Future<Uint8List> composePdf(PdfPlan plan) async {
  if (!canConvertToPdf) {
    throw const PdfConversionException(
      'This device cannot make PDFs from documents.',
    );
  }
  try {
    final bytes = await _channel.invokeMethod<Uint8List>('composePdf', {
      'plan': plan.toMap(),
    });
    if (bytes == null || bytes.isEmpty) {
      throw const PdfConversionException('PORTA couldn’t make the PDF.');
    }
    return bytes;
  } on PlatformException catch (error) {
    throw PdfConversionException(
      error.message ?? 'PORTA couldn’t make the PDF.',
    );
  } on MissingPluginException {
    throw const PdfConversionException('PORTA couldn’t make the PDF.');
  }
}

/// Lays [plan] out and hands it to Android's print dialog under [name]. Nothing
/// is saved. Returns false when the print dialog could not open.
Future<bool> printPlan(PdfPlan plan, {required String name}) async {
  if (!canConvertToPdf) return false;
  try {
    final started = await _channel.invokeMethod<bool>('printPlan', {
      'plan': plan.toMap(),
      'name': name,
    });
    return started == true;
  } on PlatformException catch (error) {
    throw PdfConversionException(error.message ?? 'PORTA couldn’t print this.');
  } on MissingPluginException {
    return false;
  }
}
