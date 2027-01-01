import 'dart:typed_data';

import 'pixels.dart';

/// Camera RAW files carry a JPEG the camera made for showing. PORTA finds the
/// largest one and shows that; it does not develop the raw data.
///
/// The file is searched for JPEGs rather than read maker by maker, so one
/// reader serves DNG, CR2, CR3, NEF, ARW, ORF, RW2, RAF, PEF and SRW.
Uint8List readRawPreview(Uint8List b) {
  var bestStart = -1, bestEnd = 0, bestArea = 0;
  var bestHasExif = false;
  var at = 0;
  while (true) {
    at = b.indexOf(0xff, at);
    if (at < 0 || at + 3 >= b.length) break;
    if (b[at + 1] != 0xd8 || b[at + 2] != 0xff) {
      at++;
      continue;
    }
    final found = _jpeg(b, at);
    if (found == null) {
      at += 2;
      continue;
    }
    if (found.area > bestArea) {
      bestStart = at;
      bestEnd = found.end;
      bestArea = found.area;
      bestHasExif = found.exif;
    }
    at = found.end;
  }
  if (bestStart < 0) throw PictureError.noPreview;
  final jpeg = Uint8List.sublistView(b, bestStart, bestEnd);
  final turn = _orientation(b);
  // A preview that says nothing about its turn takes the camera file's.
  return bestHasExif || turn == null || turn == 1 ? jpeg : _turned(jpeg, turn);
}

/// The JPEG starting at [start], when it is a whole one a screen can show:
/// 8 bit, baseline or progressive. Raw data is often stored as lossless JPEG,
/// which this passes over.
({int end, int area, bool exif})? _jpeg(Uint8List b, int start) {
  var at = start + 2;
  var area = 0;
  var exif = false;
  while (at + 4 <= b.length) {
    if (b[at] != 0xff) return null;
    final marker = b[at + 1];
    if (marker == 0xff) {
      at++;
      continue;
    }
    final length = b[at + 2] << 8 | b[at + 3];
    if (length < 2 || at + 2 + length > b.length) return null;
    if (marker == 0xc0 || marker == 0xc1 || marker == 0xc2) {
      if (length < 8 || b[at + 4] != 8) return null;
      area = (b[at + 5] << 8 | b[at + 6]) * (b[at + 7] << 8 | b[at + 8]);
    } else if (marker >= 0xc3 && marker <= 0xcf && marker != 0xc4) {
      if (marker != 0xcc) return null;
    } else if (marker == 0xe1 && length > 8 && b[at + 4] == 0x45) {
      exif = true;
    } else if (marker == 0xda) {
      if (area == 0) return null;
      final end = _endOfScan(b, at + 2 + length);
      return end == null ? null : (end: end, area: area, exif: exif);
    }
    at += 2 + length;
  }
  return null;
}

/// Where the picture that has its coded data at [from] ends.
int? _endOfScan(Uint8List b, int from) {
  var at = from;
  while (true) {
    at = b.indexOf(0xff, at);
    if (at < 0 || at + 1 >= b.length) return null;
    final marker = b[at + 1];
    if (marker == 0xd9) return at + 2;
    if (marker == 0x00 || (marker >= 0xd0 && marker <= 0xd7)) {
      at += 2;
    } else if (marker == 0xff) {
      at++;
    } else {
      // A progressive picture has more tables and scans between.
      if (at + 3 >= b.length) return null;
      at += 2 + (b[at + 2] << 8 | b[at + 3]);
    }
  }
}

/// The camera's turn, from the TIFF structure most RAW files are, or the one a
/// CR3 file keeps in its `CMT1` box.
int? _orientation(Uint8List b) {
  var base = 0;
  if (b.length > 12 && String.fromCharCodes(b, 4, 8) == 'ftyp') {
    base = -1;
    final limit = b.length < 1 << 16 ? b.length : 1 << 16;
    for (var i = 8; i + 12 < limit; i++) {
      if (String.fromCharCodes(b, i, i + 4) == 'CMT1') {
        base = i + 4;
        break;
      }
    }
    if (base < 0) return null;
  }
  if (base + 8 > b.length) return null;
  final endian = switch ((b[base], b[base + 1])) {
    (0x49, 0x49) => Endian.little,
    (0x4d, 0x4d) => Endian.big,
    _ => null,
  };
  if (endian == null) return null;
  final data = ByteData.sublistView(b, base);
  final directory = data.getUint32(4, endian);
  if (directory + 2 > data.lengthInBytes) return null;
  final count = data.getUint16(directory, endian);
  for (var i = 0; i < count; i++) {
    final at = directory + 2 + i * 12;
    if (at + 12 > data.lengthInBytes) break;
    if (data.getUint16(at, endian) == 274) {
      final value = data.getUint16(at + 8, endian);
      return value >= 1 && value <= 8 ? value : null;
    }
  }
  return null;
}

/// [jpeg] with a note of its turn, which the engine follows when decoding.
Uint8List _turned(Uint8List jpeg, int orientation) {
  final note = <int>[
    0xff, 0xe1, 0x00, 0x22, // APP1, 34 bytes.
    0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // "Exif".
    0x4d, 0x4d, 0x00, 0x2a, 0x00, 0x00, 0x00, 0x08, // A big-endian TIFF.
    0x00, 0x01, // One tag: orientation, one short.
    0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01,
    0x00, orientation, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00,
  ];
  return Uint8List(jpeg.length + note.length)
    ..setRange(0, 2, jpeg)
    ..setRange(2, 2 + note.length, note)
    ..setRange(2 + note.length, jpeg.length + note.length, jpeg, 2);
}
