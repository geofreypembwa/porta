import 'dart:typed_data';

import 'pixels.dart';

/// What a file holds that PORTA can show: a picture it drew itself, or one
/// already in a format the engine reads.
typedef Found = ({Pixels? pixels, Uint8List? encoded, bool small});

/// A Photoshop file's flattened picture, or else the small JPEG it keeps of
/// itself. Layers are not read.
Found readPsd(Uint8List b) {
  final data = ByteData.sublistView(b);
  final version = data.getUint16(4);
  if (version != 1 && version != 2) throw PictureError.damaged;
  final big = version == 2;
  final channels = data.getUint16(12);
  final height = data.getUint32(14);
  final width = data.getUint32(18);
  final depth = data.getUint16(22);
  final mode = data.getUint16(24);
  var at = 26;

  // Palette.
  final paletteLength = data.getUint32(at);
  final palette = Uint8List.sublistView(b, at + 4, at + 4 + paletteLength);
  at += 4 + paletteLength;

  // Image resources: the thumbnail, and whether a flattened picture was kept.
  final resourcesEnd = at + 4 + data.getUint32(at);
  at += 4;
  Uint8List? thumbnail;
  var flattened = true;
  while (at + 12 <= resourcesEnd) {
    final id = data.getUint16(at + 4);
    // A name, padded to an even length with its length byte.
    final name = (b[at + 6] + 2) & ~1;
    final size = data.getUint32(at + 6 + name);
    final from = at + 10 + name;
    if (id == 1036 && size > 28 && data.getUint32(from) == 1) {
      thumbnail = Uint8List.sublistView(b, from + 28, from + size);
    } else if (id == 1057 && size > 4) {
      flattened = b[from + 4] != 0;
    }
    at = from + size + (size & 1);
  }
  at = resourcesEnd;

  Found fallback(PictureError why) => thumbnail == null
      ? throw why
      : (pixels: null, encoded: thumbnail, small: true);

  if (!flattened) return fallback(PictureError.noPreview);
  final colours = switch (mode) {
    1 || 2 || 8 => 1, // Grey, palette, duotone shown as grey.
    3 => 3,
    4 => 4,
    _ => 0, // Black and white, multichannel and Lab.
  };
  if (colours == 0 || (depth != 8 && depth != 16) || channels < colours) {
    return fallback(PictureError.notRead);
  }

  // Layers: skipped, but a negative count says the first extra channel of the
  // flattened picture is its transparency.
  final length = big ? 8 : 4;
  int lengthAt(int offset) =>
      big ? data.getUint64(offset) : data.getUint32(offset);
  final layers = lengthAt(at);
  var transparent = false;
  if (layers >= length + 2 && lengthAt(at + length) >= 2) {
    transparent = data.getInt16(at + 2 * length) < 0;
  }
  at += length + layers;

  checkSize(width, height);
  final compression = data.getUint16(at);
  at += 2;
  if (compression > 1) return fallback(PictureError.notRead);
  final used = colours + (transparent && channels > colours ? 1 : 0);
  final bytes = depth ~/ 8;
  final rowBytes = width * bytes;

  // Run length coding gives the packed length of every row first.
  final rowLength = big ? 4 : 2;
  var lengths = at;
  if (compression == 1) at += channels * height * rowLength;

  final image = Pixels(width, height);
  for (var i = 3; i < image.rgba.length; i += 4) {
    image.rgba[i] = 255;
  }
  final row = Uint8List(rowBytes);
  // Planes follow one another: all of red, then all of green, and so on.
  for (var channel = 0; channel < used; channel++) {
    for (var y = 0; y < height; y++) {
      if (compression == 0) {
        row.setRange(0, rowBytes, b, at);
        at += rowBytes;
      } else {
        final packed = big ? data.getUint32(lengths) : data.getUint16(lengths);
        lengths += rowLength;
        var from = at;
        var to = 0;
        at += packed;
        while (from < at && to < rowBytes) {
          final n = b[from++];
          if (n < 128) {
            final count = n + 1 > rowBytes - to ? rowBytes - to : n + 1;
            row.setRange(to, to + count, b, from);
            from += n + 1;
            to += count;
          } else if (n > 128) {
            final count = 257 - n > rowBytes - to ? rowBytes - to : 257 - n;
            row.fillRange(to, to + count, b[from++]);
            to += count;
          }
        }
      }
      // Transparency goes to alpha, whatever channel number it has.
      final target = channel == colours ? 3 : channel;
      for (var x = 0; x < width; x++) {
        // The first byte is the high one.
        final value = row[x * bytes];
        final pixel = (y * width + x) * 4;
        if (colours == 4 && channel < 4) {
          // CMYK is stored with 255 for no ink; black dims the other three.
          if (channel < 3) {
            image.rgba[pixel + channel] = value;
          } else {
            for (var c = 0; c < 3; c++) {
              image.rgba[pixel + c] = image.rgba[pixel + c] * value ~/ 255;
            }
          }
        } else {
          image.rgba[pixel + target] = value;
        }
      }
    }
    // The planes between the colours and the next are skipped by counting.
  }
  if (colours == 1) {
    for (var i = 0; i < image.rgba.length; i += 4) {
      final value = image.rgba[i];
      if (mode == 2) {
        if (palette.length < 768) throw PictureError.damaged;
        image.rgba[i] = palette[value];
        image.rgba[i + 1] = palette[256 + value];
        image.rgba[i + 2] = palette[512 + value];
      } else {
        image.rgba[i + 1] = value;
        image.rgba[i + 2] = value;
      }
    }
  }
  return (pixels: image, encoded: null, small: false);
}
