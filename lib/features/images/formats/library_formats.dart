import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'pixels.dart';

/// Pictures read by the `image` package: EXR, and the TIFF files PORTA's own
/// reader leaves, such as fax scans. The size is checked before it decodes.

Pixels readTiffFallback(Uint8List b, {int orientation = 1}) {
  final decoder = img.TiffDecoder();
  final info = decoder.startDecode(b);
  if (info == null) throw PictureError.notRead;
  checkSize(info.width, info.height);
  var picture = decoder.decodeFrame(0);
  if (picture == null) throw PictureError.notRead;
  if (orientation > 1 && orientation <= 8) {
    picture.exif.imageIfd.orientation = orientation;
    picture = img.bakeOrientation(picture);
  }
  return _pixels(picture);
}

/// EXR holds light as decimals, four of them a pixel, so the limit is lower.
const _maxExrPixels = 16 * 1000 * 1000;

Pixels readExr(Uint8List b) {
  try {
    final decoder = img.ExrDecoder();
    final info = decoder.startDecode(b);
    if (info == null) throw PictureError.notRead;
    checkSize(info.width, info.height);
    if (info.width * info.height > _maxExrPixels) throw PictureError.tooLarge;
    final picture = decoder.decodeFrame(0);
    if (picture == null) throw PictureError.notRead;
    return _pixels(img.hdrToLdr(picture));
  } on img.ImageException {
    // Among others, files whose pixels are not packed at all, or only by
    // run length.
    throw PictureError.notRead;
  }
}

Pixels _pixels(img.Image picture) {
  final eight = picture.convert(
    format: img.Format.uint8,
    numChannels: 4,
    alpha: 255,
  );
  final pixels = Pixels(eight.width, eight.height);
  var at = 0;
  for (var y = 0; y < eight.height; y++) {
    for (var x = 0; x < eight.width; x++) {
      final p = eight.getPixel(x, y);
      pixels.put(
        at++,
        math.min(255, p.r.toInt()),
        math.min(255, p.g.toInt()),
        math.min(255, p.b.toInt()),
        math.min(255, p.a.toInt()),
      );
    }
  }
  return pixels;
}
