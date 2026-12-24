import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

const _channel = MethodChannel('porta/file_picker');

/// What kind of print job a file makes. The native side lays each out in its
/// own way: a PDF goes out as it is, a picture is fitted to a page and plain
/// text is wrapped and split over pages. Word, sheets, slides and tables are
/// [plan]: PORTA lays them out as a PDF in memory first (see
/// `convert/convert_actions.dart`).
enum PrintKind {
  pdf,
  image,
  text,
  plan;

  /// The kind for a file with this [extension], or null when PORTA cannot
  /// print it yet.
  static PrintKind? of(String? extension) => switch (extension?.toLowerCase()) {
    'pdf' => pdf,
    'jpg' || 'jpeg' || 'png' || 'webp' || 'bmp' || 'gif' => image,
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
    'docx' || 'xlsx' || 'pptx' || 'csv' || 'tsv' => plan,
    _ => null,
  };
}

/// The biggest text file PORTA prints. Longer ones would take minutes to lay
/// out and are better printed from an app made for it.
const maxPrintableTextBytes = 1000000;

/// Whether this platform has a print service PORTA can reach.
bool get canPrintFiles => debugPrintAvailable ?? Platform.isAndroid;

/// Lets tests pretend the print service exists on this platform.
@visibleForTesting
bool? debugPrintAvailable;

/// Whether the file named [extension] with [byteLength] bytes can be printed.
bool isPrintable(String? extension, {int? byteLength}) {
  final kind = PrintKind.of(extension);
  if (kind == null) return false;
  if (kind == PrintKind.text &&
      byteLength != null &&
      byteLength > maxPrintableTextBytes) {
    return false;
  }
  return true;
}

/// Opens Android's print dialog for a PDF, picture or text file at [file]. The
/// file is only read;
/// the person picks the printer, paper and pages in the system dialog.
/// Returns false when nothing could be printed.
Future<bool> printFile(
  Uri file, {
  required String name,
  required String? extension,
}) async {
  final kind = PrintKind.of(extension);
  if (!canPrintFiles || kind == null || kind == PrintKind.plan) return false;
  try {
    final started = await _channel.invokeMethod<bool>('printFile', {
      'uri': file.toString(),
      'kind': kind.name,
      'name': name,
    });
    return started == true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
