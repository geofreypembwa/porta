import 'dart:typed_data';

import '../../shared/file_labels.dart';

/// The few EXIF facts PORTA shows. Read from the first bytes of a JPEG; the
/// pixels are never touched and the file is never modified.
class ExifInfo {
  const ExifInfo({this.orientation, this.dateTime, this.dateTaken});

  static const empty = ExifInfo();

  /// EXIF orientation 1 to 8, or null when the file has none.
  final int? orientation;

  /// The `DateTime` tag as written by the camera, such as `2026:05:01 14:30:00`.
  /// Editors change it, so [dateTaken] is trusted first.
  final String? dateTime;

  /// The `DateTimeOriginal` tag: when the picture was taken.
  final String? dateTaken;

  bool get isEmpty =>
      orientation == null && dateTime == null && dateTaken == null;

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
        .firstMatch(dateTaken ?? dateTime ?? '');
    if (match == null) return null;
    final [year, month, day, hour, minute] = [
      for (var i = 1; i <= 5; i++) int.parse(match[i]!),
    ];
    // UTC, so an hour the phone's own clock skips in spring stays as it is.
    final date = DateTime.utc(year, month, day, hour, minute);
    // DateTime turns 31 February into March; such a date is damaged.
    if (date.month != month ||
        date.day != day ||
        date.hour != hour ||
        date.minute != minute) {
      return null;
    }
    return dateTimeLabel(date);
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
  int? orientation;
  String? dateTime;
  String? dateTaken;
  int? details;
  _eachEntry(tiff, endian, ifd, (entry, tag, type, items) {
    if (tag == 0x0112 && type == 3 && items >= 1) {
      final value = tiff.getUint16(entry + 8, endian);
      if (value >= 1 && value <= 8) orientation = value;
    } else if (tag == 0x0132) {
      dateTime = _text(tiff, endian, entry, type, items);
    } else if (tag == 0x8769 && type == 4 && items == 1) {
      details = tiff.getUint32(entry + 8, endian);
    }
  });
  if (details case final at?) {
    _eachEntry(tiff, endian, at, (entry, tag, type, items) {
      if (tag == 0x9003) dateTaken = _text(tiff, endian, entry, type, items);
    });
  }
  return ExifInfo(
    orientation: orientation,
    dateTime: dateTime,
    dateTaken: dateTaken,
  );
}

void _eachEntry(
  ByteData tiff,
  Endian endian,
  int ifd,
  void Function(int entry, int tag, int type, int items) visit,
) {
  if (ifd < 8 || ifd + 2 > tiff.lengthInBytes) return;
  final count = tiff.getUint16(ifd, endian);
  for (var i = 0; i < count && i < 256; i++) {
    final entry = ifd + 2 + i * 12;
    if (entry + 12 > tiff.lengthInBytes) break;
    visit(
      entry,
      tiff.getUint16(entry, endian),
      tiff.getUint16(entry + 2, endian),
      tiff.getUint32(entry + 4, endian),
    );
  }
}

/// A short printable ASCII value. Longer than four bytes, so it is always
/// stored at an offset.
String? _text(ByteData tiff, Endian endian, int entry, int type, int items) {
  if (type != 2 || items <= 4 || items > 64) return null;
  final at = tiff.getUint32(entry + 8, endian);
  if (at + items > tiff.lengthInBytes) return null;
  final text = String.fromCharCodes(
    tiff.buffer.asUint8List(tiff.offsetInBytes + at, items - 1),
  );
  return text.codeUnits.every((c) => c >= 32 && c < 127) ? text : null;
}

/// Reads a camera's `2026:05:01 14:30:00` as local time, or null when it is
/// not a real date. Cameras without a clock write zeros.
DateTime? parseExifDate(String? text) {
  final match = RegExp(r'^(\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})')
      .firstMatch(text ?? '');
  return match == null ? null : _realDate(match);
}

/// The date many cameras and chat apps put in a name, such as
/// `IMG_20260501_143000.jpg` or `IMG-20260501-WA0004.jpg`.
DateTime? dateFromName(String name) {
  final match = RegExp(
    r'(?<!\d)(\d{4})[-_.]?(\d{2})[-_.]?(\d{2})(?:[-_ T.]?(\d{2})[-_.]?(\d{2})[-_.]?(\d{2}))?(?!\d{1,2}(?!\d))',
  ).firstMatch(name);
  return match == null ? null : _realDate(match);
}

DateTime? _realDate(RegExpMatch match) {
  int part(int group) => int.parse(match[group] ?? '0');
  final date = DateTime(part(1), part(2), part(3), part(4), part(5), part(6));
  // DateTime rolls 31 February over into March; a real date keeps its month.
  final real =
      date.month == part(2) && part(4) < 24 && part(5) < 60 && part(6) < 60;
  final now = DateTime.now();
  return real &&
          date.year >= 1990 &&
          date.isBefore(now.add(const Duration(days: 2)))
      ? date
      : null;
}
