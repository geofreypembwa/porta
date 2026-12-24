import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/images/exif_info.dart';

/// A JPEG header with one EXIF APP1 segment holding [orientation] and,
/// optionally, a camera date.
Uint8List jpegWithExif({
  int? orientation,
  String? date,
  String? taken,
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
  final entries = [
    if (orientation != null) 1,
    if (date != null) 1,
    if (taken != null) 1,
  ].length;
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
  // The date taken lives in a second directory, after the first one's text.
  final detailsOffset = dateOffset + (date == null ? 0 : date.length + 1);
  if (taken != null) {
    u16(0x8769);
    u16(4);
    u32(1);
    u32(detailsOffset);
  }
  u32(0);
  if (date != null) {
    tiff.add(date.codeUnits);
    tiff.addByte(0);
  }
  if (taken != null) {
    u16(1);
    u16(0x9003);
    u16(2);
    u32(taken.length + 1);
    u32(detailsOffset + 2 + 12 + 4);
    u32(0);
    tiff.add(taken.codeUnits);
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
    expect(info.dateLabel, '1 May 2026, 14:30');
  });

  test('the date taken is read, and trusted before the date changed', () {
    for (final endian in [Endian.little, Endian.big]) {
      final info = readExif(
        jpegWithExif(
          date: '2026:05:01 14:30:00',
          taken: '2019:12:24 08:05:09',
          endian: endian,
        ),
      );
      expect(info.dateTaken, '2019:12:24 08:05:09');
      expect(info.dateTime, '2026:05:01 14:30:00');
      expect(info.dateLabel, '24 Dec 2019, 08:05');
    }
  });

  test('a second directory outside the data is ignored', () {
    final bytes = jpegWithExif(taken: '2019:12:24 08:05:09');
    // The offset of the second directory: header 12, tiff 8, count 2, entry 8.
    ByteData.sublistView(bytes).setUint32(30, 0xFFFFFF00, Endian.little);
    expect(readExif(bytes).isEmpty, isTrue);
  });

  test('only real camera dates are parsed', () {
    expect(
      parseExifDate('2019:12:24 08:05:09'),
      DateTime(2019, 12, 24, 8, 5, 9),
    );
    for (final text in [
      null,
      '',
      '0000:00:00 00:00:00',
      '2023:02:31 10:00:00',
      '2023:02:11 25:00:00',
      '9999:01:01 00:00:00',
    ]) {
      expect(parseExifDate(text), isNull, reason: '$text');
    }
  });

  test('dates in names are found, other numbers are not', () {
    final cases = {
      'IMG_20240501_143015.jpg': DateTime(2024, 5, 1, 14, 30, 15),
      'IMG-20240501-WA0004.jpg': DateTime(2024, 5, 1),
      'PXL_20240501_143015123.jpg': DateTime(2024, 5, 1, 14, 30, 15),
      'Screenshot_2024-05-01-14-30-15.png': DateTime(2024, 5, 1, 14, 30, 15),
      '2024-05-01 14.30.15.jpg': DateTime(2024, 5, 1, 14, 30, 15),
      'photo.jpg': null,
      'order-12345678.jpg': null,
      '1714567890123.jpg': null,
      'IMG_20241301.jpg': null,
    };
    for (final MapEntry(:key, :value) in cases.entries) {
      expect(dateFromName(key), value, reason: key);
    }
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
    for (final date in ['2026:02:31 10:00:00', '2026:13:01 10:00:00']) {
      expect(readExif(jpegWithExif(date: date)).dateLabel, isNull);
    }
  });
}
