import 'dart:convert';
import 'dart:typed_data';

import 'pixels.dart';
import 'psd.dart' show Found;

/// Files that carry a finished picture inside: Krita and OpenRaster (zip
/// files), and Apple's icons.

const _maxInside = 64 * 1024 * 1024;

/// The flattened picture of a `.kra` or `.ora` file, else its preview.
Found readLayered(Uint8List b) {
  final entries = _zipEntries(b);
  for (final (name, small) in const [
    ('mergedimage.png', false),
    ('preview.png', true),
    ('Thumbnails/thumbnail.png', true),
  ]) {
    final entry = entries[name];
    if (entry != null) {
      return (pixels: null, encoded: _unzip(b, entry), small: small);
    }
  }
  throw PictureError.noPreview;
}

typedef _Entry = ({int method, int packed, int at});

/// The files listed in a zip's directory, by name.
Map<String, _Entry> _zipEntries(Uint8List b) {
  final data = ByteData.sublistView(b);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);
  // The end record is last, after at most a 64 KB comment.
  var end = b.length - 22;
  final stop = end - 0x10000;
  while (end >= 0 && end >= stop && u32(end) != 0x06054b50) {
    end--;
  }
  if (end < 0 || end < stop) throw PictureError.damaged;
  final count = u16(end + 10);
  var at = u32(end + 16);
  final entries = <String, _Entry>{};
  for (var i = 0; i < count; i++) {
    if (u32(at) != 0x02014b50) throw PictureError.damaged;
    final nameLength = u16(at + 28);
    final name = utf8.decode(
      Uint8List.sublistView(b, at + 46, at + 46 + nameLength),
      allowMalformed: true,
    );
    entries[name] = (
      method: u16(at + 10),
      packed: u32(at + 20),
      at: u32(at + 42),
    );
    at += 46 + nameLength + u16(at + 30) + u16(at + 32);
  }
  return entries;
}

Uint8List _unzip(Uint8List b, _Entry entry) {
  final data = ByteData.sublistView(b);
  // The name and extra field before the data have their own lengths here.
  final from =
      entry.at +
      30 +
      data.getUint16(entry.at + 26, Endian.little) +
      data.getUint16(entry.at + 28, Endian.little);
  final packed = Uint8List.sublistView(b, from, from + entry.packed);
  return switch (entry.method) {
    0 => packed,
    8 => inflate(packed, _maxInside, raw: true),
    _ => throw PictureError.notRead,
  };
}

/// The largest PNG inside an `.icns` file. The old run length coded icons are
/// not read.
Found readIcns(Uint8List b) {
  final data = ByteData.sublistView(b);
  Uint8List? best;
  var widest = 0;
  var at = 8;
  while (at + 8 <= b.length) {
    final length = data.getUint32(at + 4);
    if (length < 8 || at + length > b.length) break;
    if (length > 32 && data.getUint32(at + 8) == 0x89504e47) {
      // A PNG's width follows its signature and the name of its first chunk.
      final width = data.getUint32(at + 8 + 16);
      if (width > widest) {
        widest = width;
        best = Uint8List.sublistView(b, at + 8, at + length);
      }
    }
    at += length;
  }
  if (best == null) throw PictureError.noPreview;
  return (pixels: null, encoded: best, small: false);
}
