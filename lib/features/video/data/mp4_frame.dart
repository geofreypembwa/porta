import 'dart:io';
import 'dart:typed_data';

import '../../audio/domain/tag_reader.dart';

/// The picture's size and quarter turn from an MP4, MOV or M4V track header,
/// without decoding. Null for anything else. Desktop needs it to tell an
/// upright video from a wide one; Android asks the system.
Future<({int width, int height, int rotation})?> readMp4Frame(
  TagSource source,
) async {
  final length = await source.length();
  final magic = await source.read(0, 8);
  if (magic.length < 8) return null;
  final first = String.fromCharCodes(magic, 4, 8);
  if (first != 'ftyp' && first != 'moov') return null;
  ({int width, int height, int rotation})? best;
  for (final moov in await _boxes(source, 0, length, 'moov')) {
    for (final trak in await _boxes(source, moov.$1, moov.$2, 'trak')) {
      for (final tkhd in await _boxes(source, trak.$1, trak.$2, 'tkhd')) {
        final bytes = await source.read(tkhd.$1, 96);
        if (bytes.length < 84) continue;
        final matrix = bytes[0] == 1 ? 52 : 40;
        if (bytes.length < matrix + 44) continue;
        final data = ByteData.sublistView(bytes);
        // Sizes are 16.16 fixed point; sound tracks have none.
        final width = data.getUint32(matrix + 36) >> 16;
        final height = data.getUint32(matrix + 40) >> 16;
        if (width == 0 || height == 0 || width > 32768 || height > 32768) {
          continue;
        }
        if (best != null && width * height <= best.width * best.height) {
          continue;
        }
        final a = data.getInt32(matrix);
        final b = data.getInt32(matrix + 4);
        final rotation = a == 0
            ? (b > 0 ? 90 : (b < 0 ? 270 : 0))
            : (a < 0 ? 180 : 0);
        best = (width: width, height: height, rotation: rotation);
      }
    }
  }
  return best;
}

/// Whether a video can stand in as a song. No only for what is plainly not
/// one: an empty file, or an MP4, MOV or M4V that is damaged or has no sound
/// track. Other containers, and files that cannot be read now, are kept.
Future<bool> canBeSong(String path) async {
  try {
    return await withFileTagSource(path, (source) async {
      if (await source.length() == 0) return false;
      final name = path.toLowerCase();
      if (!const ['.mp4', '.m4v', '.mov'].any(name.endsWith)) return true;
      return await mp4HasSound(source) ?? false;
    });
  } on FileSystemException {
    return true;
  }
}

/// Whether an MP4 has a sound track, or null when it is not a whole MP4.
Future<bool?> mp4HasSound(TagSource source) async {
  final length = await source.length();
  final moovs = await _boxes(source, 0, length, 'moov');
  if (moovs.isEmpty) return null;
  for (final moov in moovs) {
    for (final trak in await _boxes(source, moov.$1, moov.$2, 'trak')) {
      for (final mdia in await _boxes(source, trak.$1, trak.$2, 'mdia')) {
        for (final hdlr in await _boxes(source, mdia.$1, mdia.$2, 'hdlr')) {
          final bytes = await source.read(hdlr.$1, 12);
          if (bytes.length == 12 &&
              String.fromCharCodes(bytes, 8, 12) == 'soun') {
            return true;
          }
        }
      }
    }
  }
  return false;
}

/// Where the contents of each box of [type] between [from] and [to] lie.
Future<List<(int, int)>> _boxes(
  TagSource source,
  int from,
  int to,
  String type,
) async {
  final found = <(int, int)>[];
  var at = from;
  // A damaged file cannot keep this going.
  for (var seen = 0; seen < 200 && at + 8 <= to; seen++) {
    final header = await source.read(at, 16);
    if (header.length < 8) break;
    final data = ByteData.sublistView(header);
    var size = data.getUint32(0);
    var head = 8;
    if (size == 1) {
      if (header.length < 16) break;
      size = data.getUint64(8);
      head = 16;
    } else if (size == 0) {
      size = to - at;
    }
    if (size < head || size > to - at) break;
    if (String.fromCharCodes(header, 4, 8) == type) {
      found.add((at + head, at + size));
    }
    at += size;
  }
  return found;
}
