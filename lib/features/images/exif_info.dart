import 'dart:typed_data';

/// The few EXIF facts PORTA shows. Read from the first bytes of a JPEG; the
/// pixels are never touched and the file is never modified.
class ExifInfo {
  const ExifInfo({this.orientation, this.dateTime});

  static const empty = ExifInfo();

  /// EXIF orientation 1 to 8, or null when the file has none.
  final int? orientation;

  /// The `DateTime` tag as written by the camera, such as `2026:05:01 14:30:00`.
  final String? dateTime;

  bool get isEmpty => orientation == null && dateTime == null;

  /// How the stored pixels differ from the way the picture should be seen.
  String? get orientationLabel => switch (orientation) {
    null || 1 => null,
    2 => 'Mirrored horizontally',
    3 => 'Rotated 180°',
    4 => 'Mirrored vertically',
    5 => 'Transposed',
    6 => 'Rotated 90° clockwise',
    7 => 'Transversed',
    8 => 'Rotated 90° counter-clockwise',
    _ => null,
  };

  /// The camera's date in a readable form, or null if it is not a date.
  String? get dateLabel {
    final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2})')
        .firstMatch(dateTime ?? '');
    if (match == null) return null;
    return '${match[1]}-${match[2]}-${match[3]} ${match[4]}:${match[5]}';
  }
}

/// Reads EXIF orientation and date from [bytes], the start of a JPEG file.
/// Returns [ExifInfo.empty] for anything else or for damaged data.
ExifInfo readExif(Uint8List bytes) {
  if (bytes.length < 12 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
    return ExifInfo.empty;
  }
  var offset = 2;
  while (offset + 4 <= bytes.length) {
    if (bytes[offset] != 0xFF) return ExifInfo.empty;
    final marker = bytes[offset + 1];
    if (marker == 0xFF) {
      offset++;
      continue;
    }
    // Start of scan or end of image: no more metadata segments.
    if (marker == 0xDA || marker == 0xD9) return ExifInfo.empty;
    final length = (bytes[offset + 2] << 8) | bytes[offset + 3];
    if (length < 2) return ExifInfo.empty;
    final start = offset + 4;
    final end = offset + 2 + length;
    if (end > bytes.length) return ExifInfo.empty;
    if (marker == 0xE1 &&
        end - start >= 6 &&
        bytes[start] == 0x45 && // E
        bytes[start + 1] == 0x78 && // x
        bytes[start + 2] == 0x69 && // i
        bytes[start + 3] == 0x66 && // f
        bytes[start + 4] == 0 &&
        bytes[start + 5] == 0) {
      return _readTiff(ByteData.sublistView(bytes, start + 6, end));
    }
    offset = end;
  }
  return ExifInfo.empty;
}

ExifInfo _readTiff(ByteData tiff) {
  if (tiff.lengthInBytes < 8) return ExifInfo.empty;
  final Endian endian;
  switch ((tiff.getUint8(0), tiff.getUint8(1))) {
    case (0x49, 0x49):
      endian = Endian.little;
    case (0x4D, 0x4D):
      endian = Endian.big;
    default:
      return ExifInfo.empty;
  }
  if (tiff.getUint16(2, endian) != 42) return ExifInfo.empty;
  final ifd = tiff.getUint32(4, endian);
  if (ifd < 8 || ifd + 2 > tiff.lengthInBytes) return ExifInfo.empty;
  final count = tiff.getUint16(ifd, endian);
  int? orientation;
  String? dateTime;
  for (var i = 0; i < count && i < 256; i++) {
    final entry = ifd + 2 + i * 12;
    if (entry + 12 > tiff.lengthInBytes) break;
    final tag = tiff.getUint16(entry, endian);
    final type = tiff.getUint16(entry + 2, endian);
    final items = tiff.getUint32(entry + 4, endian);
    if (tag == 0x0112 && type == 3 && items >= 1) {
      final value = tiff.getUint16(entry + 8, endian);
      if (value >= 1 && value <= 8) orientation = value;
    } else if (tag == 0x0132 && type == 2 && items > 1 && items <= 64) {
      // ASCII longer than four bytes is stored at an offset.
      final at = tiff.getUint32(entry + 8, endian);
      if (at + items <= tiff.lengthInBytes) {
        final text = String.fromCharCodes(
          tiff.buffer.asUint8List(tiff.offsetInBytes + at, items - 1),
        );
        if (text.codeUnits.every((c) => c >= 32 && c < 127)) dateTime = text;
      }
    }
  }
  return ExifInfo(orientation: orientation, dateTime: dateTime);
}
