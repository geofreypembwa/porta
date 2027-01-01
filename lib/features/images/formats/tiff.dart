import 'dart:typed_data';

import 'pixels.dart';

/// The first picture of a TIFF file: uncompressed, PackBits, LZW or Deflate;
/// black and white, grey, palette, RGB or CMYK; strips or tiles. Fax, JPEG and
/// BigTIFF are not read.
Pixels readTiff(Uint8List b) {
  final little = b[0] == 0x49;
  final endian = little ? Endian.little : Endian.big;
  final data = ByteData.sublistView(b);
  if (data.getUint16(2, endian) != 42) throw PictureError.notRead;

  // The tags of the first directory that hold numbers.
  final tags = <int, List<int>>{};
  final directory = data.getUint32(4, endian);
  final entries = data.getUint16(directory, endian);
  for (var i = 0; i < entries; i++) {
    final at = directory + 2 + i * 12;
    final type = data.getUint16(at + 2, endian);
    final count = data.getUint32(at + 4, endian);
    final size = switch (type) {
      1 => 1,
      3 => 2,
      4 => 4,
      _ => 0,
    };
    // No tag PORTA reads is longer than a palette or a list of strips.
    if (size == 0 || count > 1 << 18) continue;
    final from = size * count <= 4 ? at + 8 : data.getUint32(at + 8, endian);
    tags[data.getUint16(at, endian)] = [
      for (var n = 0; n < count; n++)
        switch (size) {
          1 => data.getUint8(from + n),
          2 => data.getUint16(from + n * 2, endian),
          _ => data.getUint32(from + n * 4, endian),
        },
    ];
  }

  int one(int tag, int otherwise) => tags[tag]?.firstOrNull ?? otherwise;

  final width = one(256, 0);
  final height = one(257, 0);
  checkSize(width, height);
  final spp = one(277, 1);
  final bits = one(258, 1);
  final compression = one(259, 1);
  final photometric = one(262, 1);
  final planar = one(284, 1);
  final predictor = one(317, 1);
  final orientation = one(274, 1);
  if (!const {1, 2, 4, 8, 16}.contains(bits) ||
      (tags[258]?.any((value) => value != bits) ?? false) ||
      spp < 1 ||
      spp > 8 ||
      (bits < 8 && (spp != 1 || predictor != 1)) ||
      !const {1, 5, 8, 32773, 32946}.contains(compression) ||
      !const {0, 1, 2, 3, 5}.contains(photometric) ||
      predictor > 2) {
    throw PictureError.notRead;
  }
  final colours = switch (photometric) {
    2 => 3,
    5 => 4,
    _ => 1,
  };
  if (spp < colours) throw PictureError.damaged;
  // Planes kept apart are read for grey and RGB only.
  if (planar == 2 && (photometric == 3 || photometric == 5)) {
    throw PictureError.notRead;
  }
  final alphaKind = spp > colours ? one(338, 0) : 0;
  final alphaAt = alphaKind == 1 || alphaKind == 2 ? colours : -1;
  final map = tags[320];
  if (photometric == 3 && (bits > 8 || map == null || map.length < 3 << bits)) {
    throw PictureError.damaged;
  }

  final tiled = tags.containsKey(324);
  final tileWidth = tiled ? one(322, 0) : width;
  var tileHeight = tiled ? one(323, 0) : one(278, height);
  if (tileHeight <= 0 || tileHeight > maxReadEdge) {
    if (tiled) throw PictureError.damaged;
    tileHeight = height;
  }
  if (tileWidth <= 0 || tileWidth > maxReadEdge) throw PictureError.damaged;
  final offsets = tags[tiled ? 324 : 273];
  final counts = tags[tiled ? 325 : 279];
  final across = (width + tileWidth - 1) ~/ tileWidth;
  final down = (height + tileHeight - 1) ~/ tileHeight;
  final planes = planar == 2 ? spp : 1;
  final perPixel = planar == 2 ? 1 : spp;
  if (offsets == null ||
      counts == null ||
      offsets.length < across * down * planes ||
      counts.length < across * down * planes) {
    throw PictureError.damaged;
  }

  // Orientations 5 to 8 turn the picture on its side.
  final turned = orientation >= 5 && orientation <= 8;
  final image = Pixels(turned ? height : width, turned ? width : height);
  if (planar == 2) {
    for (var i = 3; i < image.rgba.length; i += 4) {
      image.rgba[i] = 255;
    }
  }
  int place(int x, int y) {
    final (toX, toY) = switch (orientation) {
      2 => (width - 1 - x, y),
      3 => (width - 1 - x, height - 1 - y),
      4 => (x, height - 1 - y),
      5 => (y, x),
      6 => (height - 1 - y, x),
      7 => (height - 1 - y, width - 1 - x),
      8 => (y, width - 1 - x),
      _ => (x, y),
    };
    return toY * image.width + toX;
  }

  final rowBytes = (tileWidth * perPixel * bits + 7) >> 3;
  if (rowBytes * tileHeight > maxReadPixels * 8) throw PictureError.tooLarge;
  final samples = List<int>.filled(spp, 0);
  // Brings a grey of fewer than eight bits up to the full range.
  final full = switch (bits) {
    1 => 255,
    2 => 85,
    4 => 17,
    _ => 1,
  };
  for (var plane = 0; plane < planes; plane++) {
    for (var tile = 0; tile < across * down; tile++) {
      final left = tile % across * tileWidth;
      final top = tile ~/ across * tileHeight;
      // The last strip holds only the rows left; a tile is always whole.
      final rows = tiled || height - top > tileHeight
          ? tileHeight
          : height - top;
      final index = plane * across * down + tile;
      final packed = Uint8List.sublistView(
        b,
        offsets[index],
        offsets[index] + counts[index],
      );
      final wanted = rowBytes * rows;
      final Uint8List raw;
      switch (compression) {
        case 5:
          raw = unpackLzw(packed, wanted);
        case 32773:
          raw = unpackBits(packed, wanted);
        case 8 || 32946:
          final whole = inflate(packed, wanted + rowBytes);
          if (whole.length < wanted) throw PictureError.damaged;
          raw = whole;
        default:
          if (packed.length < wanted) throw PictureError.damaged;
          // A copy, as the predictor writes into it.
          raw = predictor == 2 ? Uint8List.fromList(packed) : packed;
      }
      if (predictor == 2) {
        _addUp(raw, rows, rowBytes, perPixel, bits, endian);
      }
      int sampleAt(int row, int n) {
        final start = row * rowBytes;
        return switch (bits) {
          8 => raw[start + n],
          // The high byte is enough for a screen.
          16 => raw[start + n * 2 + (little ? 1 : 0)],
          4 => (raw[start + (n >> 1)] >> (n.isEven ? 4 : 0)) & 15,
          2 => (raw[start + (n >> 2)] >> (6 - (n & 3) * 2)) & 3,
          _ => (raw[start + (n >> 3)] >> (7 - (n & 7))) & 1,
        };
      }

      for (var row = 0; row < rows && top + row < height; row++) {
        for (var column = 0; column < tileWidth; column++) {
          final x = left + column;
          if (x >= width) break;
          final at = place(x, top + row);
          if (planar == 2) {
            var value = sampleAt(row, column) * full;
            if (colours == 3 && plane < 3) {
              image.rgba[at * 4 + plane] = value;
            } else if (colours == 1 && plane == 0) {
              final grey = photometric == 0 ? 255 - value : value;
              image.rgba[at * 4] = grey;
              image.rgba[at * 4 + 1] = grey;
              image.rgba[at * 4 + 2] = grey;
            } else if (plane == alphaAt) {
              image.rgba[at * 4 + 3] = value;
            }
            continue;
          }
          for (var s = 0; s < spp; s++) {
            samples[s] = sampleAt(row, column * spp + s);
          }
          var alpha = alphaAt < 0 ? 255 : samples[alphaAt];
          int red, green, blue;
          if (photometric == 3) {
            // A palette holds all reds, then greens, then blues, in 16 bits.
            final entry = samples[0];
            red = map![entry] >> 8;
            green = map[entry + (1 << bits)] >> 8;
            blue = map[entry + (2 << bits)] >> 8;
          } else if (photometric == 2) {
            red = samples[0];
            green = samples[1];
            blue = samples[2];
          } else if (photometric == 5) {
            final light = 255 - samples[3];
            red = (255 - samples[0]) * light ~/ 255;
            green = (255 - samples[1]) * light ~/ 255;
            blue = (255 - samples[2]) * light ~/ 255;
          } else {
            final value = samples[0] * full;
            red = green = blue = photometric == 0 ? 255 - value : value;
          }
          // Colours stored already faded by their alpha are restored.
          if (alphaKind == 1 && alpha > 0 && alpha < 255) {
            int restore(int v) => v >= alpha ? 255 : v * 255 ~/ alpha;
            red = restore(red);
            green = restore(green);
            blue = restore(blue);
          }
          image.put(at, red, green, blue, alpha);
        }
      }
    }
  }
  return image;
}

/// Undoes "horizontal differencing": each sample was stored as the step from
/// the one to its left.
void _addUp(
  Uint8List raw,
  int rows,
  int rowBytes,
  int perPixel,
  int bits,
  Endian endian,
) {
  final data = ByteData.sublistView(raw);
  for (var row = 0; row < rows; row++) {
    final start = row * rowBytes;
    if (bits == 8) {
      for (var i = start + perPixel; i < start + rowBytes; i++) {
        raw[i] = raw[i] + raw[i - perPixel];
      }
    } else {
      final step = perPixel * 2;
      for (var i = start + step; i + 1 < start + rowBytes; i += 2) {
        data.setUint16(
          i,
          data.getUint16(i, endian) + data.getUint16(i - step, endian),
          endian,
        );
      }
    }
  }
}

/// Apple's run length coding, giving exactly [size] bytes.
Uint8List unpackBits(Uint8List packed, int size) {
  final out = Uint8List(size);
  var at = 0;
  var to = 0;
  while (to < size) {
    final n = packed[at++];
    if (n < 128) {
      final count = n + 1 > size - to ? size - to : n + 1;
      out.setRange(to, to + count, packed, at);
      at += n + 1;
      to += count;
    } else if (n > 128) {
      final count = 257 - n > size - to ? size - to : 257 - n;
      out.fillRange(to, to + count, packed[at++]);
      to += count;
    }
  }
  return out;
}

/// TIFF's LZW, giving at most [size] bytes; what is missing stays black.
Uint8List unpackLzw(Uint8List packed, int size) {
  const clear = 256, end = 257;
  final out = Uint8List(size);
  final prefix = Uint16List(4096);
  final last = Uint8List(4096);
  final first = Uint8List(4096);
  final length = Uint16List(4096);
  for (var i = 0; i < 256; i++) {
    last[i] = first[i] = i;
    length[i] = 1;
  }
  var to = 0;
  var bits = 9;
  var next = 258;
  var previous = -1;
  var buffer = 0;
  var held = 0;
  var at = 0;
  while (to < size) {
    while (held < bits && at < packed.length) {
      buffer = (buffer << 8 | packed[at++]) & 0xffffff;
      held += 8;
    }
    if (held < bits) break;
    held -= bits;
    final code = (buffer >> held) & ((1 << bits) - 1);
    if (code == end) break;
    if (code == clear) {
      bits = 9;
      next = 258;
      previous = -1;
      continue;
    }
    if (code > next || (code == next && previous < 0)) {
      throw PictureError.damaged;
    }
    if (previous >= 0 && next < 4096) {
      prefix[next] = previous;
      last[next] = code == next ? first[previous] : first[code];
      first[next] = first[previous];
      length[next] = length[previous] + 1;
      next++;
      // TIFF widens its codes one early.
      if (next == (1 << bits) - 1 && bits < 12) bits++;
    }
    // The string is found from its end, so it is written backwards.
    final count = length[code];
    var entry = code;
    for (var i = count - 1; i >= 0; i--) {
      if (to + i < size) out[to + i] = last[entry];
      entry = prefix[entry];
    }
    to += count;
    previous = code;
  }
  return out;
}

/// The turn written in the first directory, 1 when it says none.
int tiffOrientation(Uint8List b) {
  final endian = b[0] == 0x49 ? Endian.little : Endian.big;
  final data = ByteData.sublistView(b);
  if (data.getUint16(2, endian) != 42) return 1;
  final directory = data.getUint32(4, endian);
  final entries = data.getUint16(directory, endian);
  for (var i = 0; i < entries; i++) {
    final at = directory + 2 + i * 12;
    if (data.getUint16(at, endian) == 274) {
      return data.getUint16(at + 8, endian);
    }
  }
  return 1;
}
