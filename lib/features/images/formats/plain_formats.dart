import 'dart:typed_data';

import 'pixels.dart';

/// Readers for four simple formats: TGA, Netpbm, QOI and PCX.

/// Truevision TGA: palette, true colour and grey, plain or run length coded.
Pixels readTga(Uint8List b) {
  final head = ByteData.sublistView(b, 0, 18);
  final mapType = b[1];
  final type = b[2];
  final mapFirst = head.getUint16(3, Endian.little);
  final mapLength = head.getUint16(5, Endian.little);
  final mapBits = b[7];
  final width = head.getUint16(12, Endian.little);
  final height = head.getUint16(14, Endian.little);
  final depth = b[16];
  final flags = b[17];
  final kind = type & 7;
  if (kind < 1 || kind > 3 || !const {8, 15, 16, 24, 32}.contains(depth)) {
    throw PictureError.notRead;
  }
  final image = Pixels(width, height);
  var at = 18 + b[0];
  // The palette, when the file has one, whether or not the picture uses it.
  var map = Uint8List(0);
  final mapEntry = (mapBits + 7) >> 3;
  if (mapType == 1) {
    map = Uint8List.sublistView(b, at, at + mapLength * mapEntry);
    at += map.length;
  }
  final size = (depth + 7) >> 3;
  final hasAlpha = (flags & 15) != 0;

  /// A colour of [bits] bits stored in [from] at [offset], as 0xAARRGGBB.
  int colour(Uint8List from, int offset, int bits) {
    switch (bits) {
      case 15 || 16:
        final v = from[offset] | from[offset + 1] << 8;
        int five(int shift) => ((v >> shift) & 31) * 255 ~/ 31;
        return 0xff000000 | five(10) << 16 | five(5) << 8 | five(0);
      case 24 || 32:
        final alpha = bits == 32 && hasAlpha ? from[offset + 3] : 255;
        return alpha << 24 |
            from[offset + 2] << 16 |
            from[offset + 1] << 8 |
            from[offset];
      default:
        throw PictureError.notRead;
    }
  }

  int value() {
    final offset = at;
    at += size;
    if (kind == 3) {
      final grey = b[offset];
      final alpha = depth == 16 && hasAlpha ? b[offset + 1] : 255;
      return alpha << 24 | grey << 16 | grey << 8 | grey;
    }
    if (kind == 1) {
      final index =
          (depth == 8 ? b[offset] : b[offset] | b[offset + 1] << 8) - mapFirst;
      if (index < 0 || index >= mapLength) throw PictureError.damaged;
      return colour(map, index * mapEntry, mapBits);
    }
    return colour(b, offset, depth);
  }

  final total = width * height;
  var done = 0;
  void emit(int argb) {
    var x = done % width;
    var y = done ~/ width;
    if (flags & 0x10 != 0) x = width - 1 - x;
    if (flags & 0x20 == 0) y = height - 1 - y;
    image.put(
      y * width + x,
      (argb >> 16) & 255,
      (argb >> 8) & 255,
      argb & 255,
      argb >> 24,
    );
    done++;
  }

  while (done < total) {
    if (type < 8) {
      emit(value());
      continue;
    }
    final packet = b[at++];
    var count = (packet & 127) + 1;
    if (done + count > total) count = total - done;
    if (packet >= 128) {
      final same = value();
      while (count-- > 0) {
        emit(same);
      }
    } else {
      while (count-- > 0) {
        emit(value());
      }
    }
  }
  return image;
}

/// Netpbm: PBM, PGM and PPM, written as text (P1 to P3) or bytes (P4 to P6).
Pixels readPnm(Uint8List b) {
  final kind = b[1] - 0x30;
  if (b[0] != 0x50 || kind < 1 || kind > 6) throw PictureError.damaged;
  var at = 2;

  bool space(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0d);

  void skip() {
    while (at < b.length) {
      if (b[at] == 0x23) {
        while (at < b.length && b[at] != 0x0a) {
          at++;
        }
      } else if (space(b[at])) {
        at++;
      } else {
        return;
      }
    }
  }

  int number() {
    skip();
    var value = 0;
    var digits = 0;
    while (at < b.length && b[at] >= 0x30 && b[at] <= 0x39) {
      value = value * 10 + b[at++] - 0x30;
      if (++digits > 7) throw PictureError.damaged;
    }
    if (digits == 0) throw PictureError.damaged;
    return value;
  }

  final width = number();
  final height = number();
  final bits = kind == 1 || kind == 4;
  final max = bits ? 1 : number();
  if (max < 1 || max > 65535) throw PictureError.damaged;
  final image = Pixels(width, height);
  final text = kind <= 3;
  // One space ends the header of a binary file.
  if (!text) at++;
  final channels = kind == 3 || kind == 6 ? 3 : 1;

  int sample() {
    final int value;
    if (text) {
      value = number();
    } else if (max > 255) {
      value = b[at] << 8 | b[at + 1];
      at += 2;
    } else {
      value = b[at++];
    }
    return (value > max ? max : value) * 255 ~/ max;
  }

  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final index = y * width + x;
      if (bits) {
        final int ink;
        if (kind == 1) {
          // The digits of a text bitmap may run together.
          skip();
          ink = b[at++] - 0x30;
        } else {
          ink = (b[at + (x >> 3)] >> (7 - (x & 7))) & 1;
        }
        final grey = ink == 1 ? 0 : 255;
        image.put(index, grey, grey, grey);
      } else {
        final red = sample();
        final green = channels == 3 ? sample() : red;
        final blue = channels == 3 ? sample() : red;
        image.put(index, red, green, blue);
      }
    }
    if (kind == 4) at += (width + 7) >> 3;
  }
  return image;
}

/// The Quite OK Image format.
Pixels readQoi(Uint8List b) {
  final head = ByteData.sublistView(b, 0, 14);
  final width = head.getUint32(4);
  final height = head.getUint32(8);
  final image = Pixels(width, height);
  final seen = Uint8List(64 * 4);
  var at = 14;
  var r = 0, g = 0, bl = 0, a = 255, run = 0;
  for (var i = 0; i < width * height; i++) {
    if (run > 0) {
      run--;
    } else {
      final op = b[at++];
      if (op == 0xfe || op == 0xff) {
        r = b[at++];
        g = b[at++];
        bl = b[at++];
        if (op == 0xff) a = b[at++];
      } else if (op >> 6 == 0) {
        final from = op * 4;
        r = seen[from];
        g = seen[from + 1];
        bl = seen[from + 2];
        a = seen[from + 3];
      } else if (op >> 6 == 1) {
        r = (r + ((op >> 4) & 3) - 2) & 255;
        g = (g + ((op >> 2) & 3) - 2) & 255;
        bl = (bl + (op & 3) - 2) & 255;
      } else if (op >> 6 == 2) {
        final next = b[at++];
        final green = (op & 63) - 32;
        r = (r + green - 8 + (next >> 4)) & 255;
        g = (g + green) & 255;
        bl = (bl + green - 8 + (next & 15)) & 255;
      } else {
        run = op & 63;
      }
      final slot = ((r * 3 + g * 5 + bl * 7 + a * 11) % 64) * 4;
      seen[slot] = r;
      seen[slot + 1] = g;
      seen[slot + 2] = bl;
      seen[slot + 3] = a;
    }
    image.put(i, r, g, bl, a);
  }
  return image;
}

/// ZSoft PCX: black and white, 16 colours, 256 colours, grey and true colour.
Pixels readPcx(Uint8List b) {
  final head = ByteData.sublistView(b, 0, 128);
  final depth = b[3];
  final planes = b[65];
  int at16(int offset) => head.getUint16(offset, Endian.little);
  final width = at16(8) - at16(4) + 1;
  final height = at16(10) - at16(6) + 1;
  final stride = at16(66);
  final image = Pixels(width, height);
  final direct = depth == 8 && (planes == 3 || planes == 4);
  final indexed = depth == 8 && planes == 1;
  final few =
      (depth == 1 && planes >= 1 && planes <= 4) || (depth == 4 && planes == 1);
  if (!direct && !indexed && !few) throw PictureError.notRead;
  if (stride * 8 < width * depth) throw PictureError.damaged;

  // 256 colours keep their palette after the picture.
  Uint8List? palette;
  if (indexed && b.length >= 128 + 769 && b[b.length - 769] == 0x0c) {
    palette = Uint8List.sublistView(b, b.length - 768);
  }
  final line = Uint8List(stride * planes);
  var at = 128;
  var run = 0;
  var value = 0;
  for (var y = 0; y < height; y++) {
    for (var i = 0; i < line.length; i++) {
      // A run may pass from one line to the next.
      while (run == 0) {
        final c = b[at++];
        if (c >= 0xc0) {
          run = c & 63;
          value = b[at++];
        } else {
          run = 1;
          value = c;
        }
      }
      line[i] = value;
      run--;
    }
    for (var x = 0; x < width; x++) {
      final index = y * width + x;
      if (direct) {
        image.put(index, line[x], line[stride + x], line[2 * stride + x]);
        continue;
      }
      if (indexed) {
        final v = line[x];
        if (palette == null) {
          image.put(index, v, v, v);
        } else {
          image.put(
            index,
            palette[v * 3],
            palette[v * 3 + 1],
            palette[v * 3 + 2],
          );
        }
        continue;
      }
      var v = 0;
      if (depth == 4) {
        v = (line[x >> 1] >> (x.isEven ? 4 : 0)) & 15;
      } else {
        for (var plane = 0; plane < planes; plane++) {
          v |=
              ((line[plane * stride + (x >> 3)] >> (7 - (x & 7))) & 1) << plane;
        }
      }
      if (depth == 1 && planes == 1) {
        image.put(index, v * 255, v * 255, v * 255);
      } else {
        image.put(index, b[16 + v * 3], b[17 + v * 3], b[18 + v * 3]);
      }
    }
  }
  return image;
}
