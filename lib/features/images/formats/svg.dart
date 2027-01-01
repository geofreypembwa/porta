import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:xml/xml.dart';

import '../../../shared/decode_text.dart';
import 'pixels.dart';

/// SVG drawings, drawn once at a size that stays sharp when zoomed.
///
/// The compiler behind `flutter_svg` takes embedded pictures from `data:`
/// addresses only, ignores scripts and stops `<use>` that refers to itself or
/// expands too far. Added here: a limit on the text, and on the size of each
/// embedded picture, which the compiler would decode as it is.

const _maxText = 8 * 1024 * 1024;
const _longestEdge = 3072;

Future<Uint8List> readSvg(Uint8List bytes, {int edge = _longestEdge}) async {
  try {
    final plain = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
        ? inflateGzip(bytes, _maxText)
        : bytes;
    if (plain.length > _maxText) throw PictureError.tooLarge;
    final text = decodeText(plain).text;
    await _checkEmbedded(text);
    final loader = SvgStringLoader(text);
    final PictureInfo drawing;
    try {
      drawing = await vg
          .loadPicture(loader, null)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw PictureError.tooLarge;
    } finally {
      // The compiled drawing is not kept once it has been drawn.
      svg.cache.evict(loader.cacheKey(null));
    }
    try {
      return await _draw(drawing, edge);
    } finally {
      drawing.picture.dispose();
    }
  } on PictureError {
    rethrow;
  } catch (_) {
    throw PictureError.damaged;
  }
}

Future<Uint8List> _draw(PictureInfo drawing, int edge) async {
  final size = drawing.size;
  final longest = math.max(size.width, size.height);
  if (!longest.isFinite || size.width <= 0 || size.height <= 0) {
    throw PictureError.damaged;
  }
  final scale = edge / longest;
  final width = math.max(1, (size.width * scale).round());
  final height = math.max(1, (size.height * scale).round());
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..scale(scale)
    ..drawPicture(drawing.picture);
  final recorded = recorder.endRecording();
  try {
    final image = await recorded.toImage(width, height);
    try {
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) throw PictureError.damaged;
      return Pixels.of(width, height, data.buffer.asUint8List()).toBmp();
    } finally {
      image.dispose();
    }
  } finally {
    recorded.dispose();
  }
}

Future<void> _checkEmbedded(String text) async {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(text);
  } on XmlException {
    throw PictureError.damaged;
  }
  if (document.rootElement.name.local != 'svg') throw PictureError.damaged;
  var total = 0;
  for (final element in document.descendants.whereType<XmlElement>()) {
    if (element.name.local != 'image') continue;
    for (final attribute in element.attributes) {
      if (attribute.name.local != 'href') continue;
      final value = attribute.value;
      if (!value.startsWith('data:')) continue;
      final comma = value.indexOf(',');
      if (comma < 0) continue;
      final Uint8List data;
      try {
        data = base64.decode(
          value.substring(comma + 1).replaceAll(RegExp(r'\s'), ''),
        );
      } on FormatException {
        throw PictureError.damaged;
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(data);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        total += descriptor.width * descriptor.height;
        descriptor.dispose();
      } on Exception {
        throw PictureError.damaged;
      } finally {
        buffer.dispose();
      }
      if (total > maxReadPixels) throw PictureError.tooLarge;
    }
  }
}
