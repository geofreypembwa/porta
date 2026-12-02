import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/images/exif_info.dart';

/// A JPEG header with one EXIF APP1 segment holding [orientation] and,
/// optionally, a camera date.
Uint8List jpegWithExif({
  int? orientation,
  String? date,
  Endian endian = Endian.little,
}) {
  final tiff = BytesBuilder();
  void u16(int v) =>
      tiff.add((ByteData(2)..setUint16(0, v, endian)).buffer.asUint8List());
  void u32(int v) =>
      tiff.add((ByteData(4)..setUint32(0, v, endian)).buffer.asUint8List());
  tiff.add(endian == Endian.little ? [0x49, 0x49] : [0x4D, 0x4D]);
  u16(42);
  u32(8);
  final entries = [if (orientation != null) 1, if (date != null) 1].length;
  u16(entries);
  final dateOffset = 8 + 2 + entries * 12 + 4;
  if (orientation != null) {
    u16(0x0112);
    u16(3);
    u32(1);
    u16(orientation);
    u16(0);
  }
  if (date != null) {
    u16(0x0132);
    u16(2);
    u32(date.length + 1);
    u32(dateOffset);
  }
  u32(0);
  if (date != null) {
    tiff.add(date.codeUnits);
    tiff.addByte(0);
  }
  final body = [0x45, 0x78, 0x69, 0x66, 0, 0, ...tiff.toBytes()];
  final length = body.length + 2;
  return Uint8List.fromList([
    0xFF, 0xD8, //
    0xFF, 0xE1, length >> 8, length & 0xFF, ...body,
    0xFF, 0xDA, 0, 2,
  ]);
}

void main() {
  test('reads orientation from little and big endian EXIF', () {
    for (final endian in [Endian.little, Endian.big]) {
      final info = readExif(jpegWithExif(orientation: 6, endian: endian));
      expect(info.orientation, 6, reason: '$endian');
      expect(info.orientationLabel, 'Rotated 90° clockwise');
    }
  });

  test('reads the camera date and formats it', () {
    final info = readExif(
      jpegWithExif(orientation: 3, date: '2026:05:01 14:30:00'),
    );
    expect(info.orientationLabel, 'Rotated 180°');
    expect(info.dateLabel, '2026-05-01 14:30');
  });

  test('upright and missing orientation have no label', () {
    expect(readExif(jpegWithExif(orientation: 1)).orientationLabel, isNull);
    expect(
      readExif(jpegWithExif(date: '2026:05:01 14:30:00')).orientation,
      isNull,
    );
  });

  test('ignores values outside 1 to 8, non-JPEG data and truncation', () {
    expect(readExif(jpegWithExif(orientation: 9)).orientation, isNull);
    expect(readExif(Uint8List.fromList([1, 2, 3])).isEmpty, isTrue);
    final cut = jpegWithExif(orientation: 6).sublist(0, 14);
    expect(readExif(cut).isEmpty, isTrue);
    // A date that is not a date is not shown.
    expect(readExif(jpegWithExif(date: 'not a date at all')).dateLabel, isNull);
  });
}
