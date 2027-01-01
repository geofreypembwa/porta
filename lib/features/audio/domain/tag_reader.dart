import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_track.dart';
import 'lyrics.dart';

/// Random access to the bytes of one audio file.
abstract interface class TagSource {
  Future<int> length();

  /// Reads up to [count] bytes at [offset]. Returns fewer bytes at the end.
  Future<Uint8List> read(int offset, int count);
}

class MemoryTagSource implements TagSource {
  const MemoryTagSource(this.bytes);

  final Uint8List bytes;

  @override
  Future<int> length() async => bytes.length;

  @override
  Future<Uint8List> read(int offset, int count) async {
    if (offset >= bytes.length || offset < 0) return Uint8List(0);
    return Uint8List.sublistView(
      bytes,
      offset,
      math.min(bytes.length, offset + count),
    );
  }
}

/// Opens [path] read-only for the duration of [use].
Future<T> withFileTagSource<T>(
  String path,
  Future<T> Function(TagSource source) use,
) async {
  final handle = await File(path).open();
  try {
    return await use(_FileTagSource(handle));
  } finally {
    await handle.close();
  }
}

class _FileTagSource implements TagSource {
  _FileTagSource(this._handle);

  final RandomAccessFile _handle;

  @override
  Future<int> length() => _handle.length();

  @override
  Future<Uint8List> read(int offset, int count) async {
    if (offset < 0 || count <= 0) return Uint8List(0);
    await _handle.setPosition(offset);
    return _handle.read(count);
  }
}

class ParsedAudio {
  const ParsedAudio(this.tags, {this.duration, this.artwork});

  static const empty = ParsedAudio(AudioTags.empty);

  final AudioTags tags;
  final Duration? duration;

  /// Encoded image bytes of the embedded cover, when requested and present.
  final Uint8List? artwork;
}

/// Largest metadata block PORTA reads. Larger tags are skipped, not truncated.
const maxTagBytes = 16 * 1024 * 1024;

/// Largest embedded image PORTA decodes.
const maxArtworkBytes = 8 * 1024 * 1024;

const _maxLyrics = 64 * 1024;
const _maxOggPages = 256;

/// Reads embedded tags from [source] without decoding audio.
///
/// Metadata is untrusted input. Malformed or oversized structures produce
/// empty fields rather than errors. Read failures from [source] propagate so
/// the caller can tell an unreadable file from one without tags.
Future<ParsedAudio> readAudioTags(
  TagSource source, {
  bool artwork = false,
}) async {
  final builder = _TagBuilder(artwork);
  try {
    final length = await source.length();
    var offset = 0;
    final head = await source.read(0, 10);
    if (_ascii(head, 0, 3) == 'ID3') {
      offset = await _readId3(source, 0, builder);
    }
    final magic = await source.read(offset, 12);
    if (magic.length < 12) return builder.build();
    if (_ascii(magic, 0, 4) == 'fLaC') {
      await _readFlac(source, offset + 4, builder);
    } else if (_ascii(magic, 0, 4) == 'OggS') {
      await _readOgg(source, offset, builder);
    } else if (_ascii(magic, 4, 4) == 'ftyp') {
      await _readMp4(source, offset, length, builder);
    } else if (_ascii(magic, 0, 4) == 'RIFF' && _ascii(magic, 8, 4) == 'WAVE') {
      await _readRiff(source, offset + 12, length, builder);
    } else if (_ascii(magic, 0, 4) == 'FORM' &&
        ['AIFF', 'AIFC'].contains(_ascii(magic, 8, 4))) {
      await _readAiff(source, offset + 12, length, builder);
    } else {
      await _readMpegDuration(source, offset, length, builder);
    }
  } on FormatException {
    // Keep the fields parsed before the malformed structure.
  } on RangeError {
    // A length field pointed outside its block.
  }
  return builder.build();
}

class _TagBuilder {
  _TagBuilder(this.wantArtwork);

  final bool wantArtwork;
  final _values = <String, String>{};
  int? year;
  int? track;
  int? disc;
  double? replayGainTrackDb;
  double? replayGainAlbumDb;
  bool hasArtwork = false;
  Uint8List? artwork;
  int artworkRank = -1;
  Duration? duration;

  /// Timed lyrics from a frame of their own, as `.lrc` text.
  String? timedLyrics;

  /// Lyrics with times win over plain ones; between two with times, the
  /// ordinary lyrics frame does, as it is the one PORTA writes.
  String? get _lyrics {
    final plain = _values['lyrics'];
    final timed = timedLyrics;
    if (timed == null) return plain;
    return plain != null && _timeTagged.hasMatch(plain) ? plain : timed;
  }

  void text(String key, String? value) {
    final clean = value?.replaceAll('\u0000', '; ').trim();
    if (clean == null || clean.isEmpty || _values.containsKey(key)) return;
    _values[key] = key == 'lyrics' && clean.length > _maxLyrics
        ? clean.substring(0, _maxLyrics)
        : clean;
  }

  /// Adds another value for a key that may legitimately repeat.
  void addValue(String key, String? value) {
    final clean = value?.trim();
    if (clean == null || clean.isEmpty) return;
    final existing = _values[key];
    if (existing == null) {
      text(key, clean);
    } else if (!splitTagValues(existing).contains(clean)) {
      _values[key] = '$existing; $clean';
    }
  }

  void yearFrom(String? value) {
    final match = RegExp(r'^\s*(\d{4})').firstMatch(value ?? '');
    final parsed = match == null ? null : int.parse(match.group(1)!);
    if (year == null && parsed != null && parsed > 0) year = parsed;
  }

  void trackFrom(String? value) => track ??= _leadingNumber(value);
  void discFrom(String? value) => disc ??= _leadingNumber(value);

  void replayGain(String key, String? value) {
    final normalized = key.trim().toUpperCase();
    if (normalized == 'R128_TRACK_GAIN' || normalized == 'R128_ALBUM_GAIN') {
      final q78 = int.tryParse((value ?? '').trim());
      if (q78 == null) return;
      // RFC 7845 stores gain in Q7.8 dB relative to -23 LUFS; shift +5 dB
      // to align with standard ReplayGain (-18 LUFS).
      final db = ((q78 / 256.0) + 5.0).clamp(-30.0, 30.0).toDouble();
      if (normalized == 'R128_TRACK_GAIN') {
        replayGainTrackDb ??= db;
      } else {
        replayGainAlbumDb ??= db;
      }
      return;
    }
    final db = parseReplayGainDb(value);
    if (db == null) return;
    if (normalized == 'REPLAYGAIN_TRACK_GAIN') {
      replayGainTrackDb ??= db;
    } else if (normalized == 'REPLAYGAIN_ALBUM_GAIN') {
      replayGainAlbumDb ??= db;
    }
  }

  /// Records a picture. Front covers (type 3) win over other pictures.
  void picture(Uint8List? data, int type) {
    if (data == null || data.isEmpty) return;
    hasArtwork = true;
    if (!wantArtwork || data.length > maxArtworkBytes) return;
    final rank = type == 3 ? 2 : (type == 0 ? 1 : 0);
    if (rank > artworkRank) {
      artworkRank = rank;
      artwork = Uint8List.fromList(data);
    }
  }

  ParsedAudio build() => ParsedAudio(
    AudioTags(
      title: _values['title'],
      artist: _values['artist'],
      album: _values['album'],
      albumArtist: _values['albumArtist'],
      composer: _values['composer'],
      genre: _values['genre'],
      year: year,
      track: track,
      disc: disc,
      lyrics: _lyrics,
      hasArtwork: hasArtwork,
      replayGainTrackDb: replayGainTrackDb,
      replayGainAlbumDb: replayGainAlbumDb,
    ),
    duration: duration,
    artwork: artwork,
  );
}

int? _leadingNumber(String? value) {
  final match = RegExp(r'^\s*(\d{1,4})').firstMatch(value ?? '');
  final number = match == null ? null : int.parse(match.group(1)!);
  return number == null || number == 0 ? null : number;
}

/// Parses a ReplayGain text value such as `"-6.45 dB"` or `"+1.2"`.
double? parseReplayGainDb(String? value) {
  final match = RegExp(
    r'^\s*([+-]?\d+(?:[.,]\d+)?)\s*(?:dB)?\s*$',
    caseSensitive: false,
  ).firstMatch(value ?? '');
  if (match == null) return null;
  final parsed = double.tryParse(match.group(1)!.replaceAll(',', '.'));
  if (parsed == null || !parsed.isFinite) return null;
  return parsed.clamp(-30.0, 30.0).toDouble();
}

String _ascii(Uint8List bytes, int start, int length) {
  if (start + length > bytes.length) return '';
  return String.fromCharCodes(bytes, start, start + length);
}

int _be32(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

int _le32(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

int _syncsafe(Uint8List b, int o) =>
    ((b[o] & 0x7f) << 21) |
    ((b[o + 1] & 0x7f) << 14) |
    ((b[o + 2] & 0x7f) << 7) |
    (b[o + 3] & 0x7f);

String _utf8(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

/// Reads exactly [count] bytes or throws [FormatException].
Future<Uint8List> _readExactly(TagSource source, int offset, int count) async {
  if (count < 0 || count > maxTagBytes) throw const FormatException();
  final bytes = await source.read(offset, count);
  if (bytes.length != count) throw const FormatException();
  return bytes;
}

// ---------------------------------------------------------------------------
// ID3v2

/// Parses an ID3v2 tag at [offset] and returns the offset after it.
Future<int> _readId3(TagSource source, int offset, _TagBuilder builder) async {
  final header = await _readExactly(source, offset, 10);
  final major = header[3];
  final flags = header[5];
  final size = _syncsafe(header, 6);
  final end = offset + 10 + size + (major == 4 && flags & 0x10 != 0 ? 10 : 0);
  if (major < 2 || major > 4) return end;
  final unsync = flags & 0x80 != 0;
  // Tag-wide unsynchronisation in v2.2 and v2.3 changes frame boundaries, so
  // those tags are read whole. Others are read frame by frame, which lets a
  // library scan skip large embedded pictures.
  final TagSource body;
  final int bodyLength;
  if (unsync && major < 4) {
    if (size > maxTagBytes) return end;
    final bytes = _removeUnsync(await _readExactly(source, offset + 10, size));
    body = MemoryTagSource(bytes);
    bodyLength = bytes.length;
  } else {
    body = _OffsetSource(source, offset + 10);
    bodyLength = size;
  }
  var position = 0;
  if (flags & 0x40 != 0 && major >= 3) {
    // Extended header. Its size excludes itself in v2.3 and includes it in v2.4.
    final extended = await _readExactly(body, 0, 4);
    position = major == 3 ? 4 + _be32(extended, 0) : _syncsafe(extended, 0);
  }
  final idLength = major == 2 ? 3 : 4;
  final headerLength = major == 2 ? 6 : 10;
  for (var frames = 0; frames < 1024; frames++) {
    if (position + headerLength > bodyLength) break;
    final frameHeader = await _readExactly(body, position, headerLength);
    final id = _ascii(frameHeader, 0, idLength);
    if (id.isEmpty || id.codeUnitAt(0) == 0) break;
    final frameSize = switch (major) {
      2 => (frameHeader[3] << 16) | (frameHeader[4] << 8) | frameHeader[5],
      3 => _be32(frameHeader, 4),
      _ => _syncsafe(frameHeader, 4),
    };
    final start = position + headerLength;
    if (frameSize <= 0 || start + frameSize > bodyLength) break;
    position = start + frameSize;
    final normalized = _normalizeId(id);
    final picture = normalized == 'APIC' || normalized == 'PIC';
    if (picture && !builder.wantArtwork) {
      builder.hasArtwork = true;
      continue;
    }
    if (!picture && !_id3Wanted.contains(normalized)) continue;
    if (frameSize > (picture ? maxArtworkBytes + 4096 : 1 << 20)) continue;
    var data = await _readExactly(body, start, frameSize);
    if (major == 3) {
      final format = frameHeader[9];
      // Compressed or encrypted frames are not decoded.
      if (format & 0xc0 != 0) continue;
      if (format & 0x20 != 0) data = Uint8List.sublistView(data, 1);
    } else if (major == 4) {
      final format = frameHeader[9];
      if (format & 0x0c != 0) continue;
      if (format & 0x40 != 0) data = Uint8List.sublistView(data, 1);
      if (format & 0x01 != 0) data = Uint8List.sublistView(data, 4);
      if (format & 0x02 != 0 || unsync) data = _removeUnsync(data);
    }
    if (data.isEmpty) continue;
    _id3Frame(normalized, data, builder);
  }
  return end;
}

const _id3Wanted = {
  'TIT2',
  'TPE1',
  'TPE2',
  'TALB',
  'TCOM',
  'TCON',
  'TYER',
  'TDRC',
  'TDOR',
  'TRCK',
  'TPOS',
  'USLT',
  'SYLT',
  'TXXX',
};

/// A view of [source] that starts at [offset].
class _OffsetSource implements TagSource {
  const _OffsetSource(this._source, this._offset);

  final TagSource _source;
  final int _offset;

  @override
  Future<int> length() async => await _source.length() - _offset;

  @override
  Future<Uint8List> read(int offset, int count) =>
      _source.read(_offset + offset, count);
}

/// Maps ID3v2.2 identifiers to their v2.3 equivalents.
String _normalizeId(String id) => switch (id) {
  'TT2' => 'TIT2',
  'TP1' => 'TPE1',
  'TP2' => 'TPE2',
  'TAL' => 'TALB',
  'TCO' => 'TCON',
  'TCM' => 'TCOM',
  'TYE' => 'TYER',
  'TRK' => 'TRCK',
  'TPA' => 'TPOS',
  'ULT' => 'USLT',
  'SLT' => 'SYLT',
  'PIC' => 'PIC',
  _ => id,
};

void _id3Frame(String id, Uint8List data, _TagBuilder builder) {
  switch (id) {
    case 'TIT2':
      builder.text('title', _id3Text(data));
    case 'TPE1':
      builder.text('artist', _id3Text(data));
    case 'TPE2':
      builder.text('albumArtist', _id3Text(data));
    case 'TALB':
      builder.text('album', _id3Text(data));
    case 'TCOM':
      builder.text('composer', _id3Text(data));
    case 'TCON':
      builder.text('genre', _id3Genre(_id3Text(data)));
    case 'TYER' || 'TDRC' || 'TDOR':
      builder.yearFrom(_id3Text(data));
    case 'TRCK':
      builder.trackFrom(_id3Text(data));
    case 'TPOS':
      builder.discFrom(_id3Text(data));
    case 'USLT':
      if (data.length < 5) return;
      final encoding = data[0];
      final (_, next) = _terminated(data, 4, encoding);
      builder.text('lyrics', _decode(data.sublist(next), encoding));
    case 'SYLT':
      final timed = _syncedText(data);
      if (timed != null) builder.timedLyrics ??= timed;
    case 'TXXX':
      if (data.length < 2) return;
      final encoding = data[0];
      final (description, next) = _terminated(data, 1, encoding);
      if (next >= data.length) return;
      final value = _decode(data.sublist(next), encoding).split('\u0000').first;
      builder.replayGain(description, value);
    case 'APIC':
      final encoding = data[0];
      final position = data.indexOf(0, 1);
      if (position < 0 || position + 2 > data.length) return;
      final type = data[position + 1];
      final (_, next) = _terminated(data, position + 2, encoding);
      builder.picture(Uint8List.sublistView(data, next), type);
    case 'PIC':
      if (data.length < 6) return;
      final encoding = data[0];
      final type = data[4];
      final (_, next) = _terminated(data, 5, encoding);
      builder.picture(Uint8List.sublistView(data, next), type);
  }
}

final _timeTagged = RegExp(r'\[\d{1,3}:\d{1,2}');

/// Whether a synchronised-text frame with this content type holds words to
/// sing: other (0), lyrics (1) or a transcription (2), not chords or events.
bool isSungSyncedText(int contentType) => contentType <= 2;

/// A SYLT frame as `.lrc` text, or null when it holds no words PORTA can time:
/// only times in milliseconds are read. Entries may be whole lines, or words
/// and syllables with a newline where a line begins.
String? _syncedText(Uint8List data) {
  if (data.length < 7) return null;
  final encoding = data[0];
  // The time format: 2 is milliseconds, 1 counts audio frames.
  if (encoding > 3 || data[4] != 2 || !isSungSyncedText(data[5])) return null;
  var (_, position) = _terminated(data, 6, encoding);
  final entries = <(String, int)>[];
  while (position < data.length && entries.length < 4096) {
    final (text, next) = _terminated(data, position, encoding);
    if (next + 4 > data.length) break;
    entries.add((text.replaceAll('\r', '\n'), _be32(data, next)));
    position = next + 4;
  }
  final inPieces = entries.any((entry) => entry.$1.contains('\n'));
  final lines = <(int, StringBuffer)>[];
  var fresh = true;
  for (final (text, at) in entries) {
    if (!inPieces || fresh || text.startsWith('\n')) {
      lines.add((at, StringBuffer()));
    }
    lines.last.$2.write(text);
    fresh = text.endsWith('\n');
  }
  // Past 999 minutes is not a time in a song.
  final timed = [
    for (final (at, text) in lines)
      if (at < 60000000)
        LyricLine(
          text.toString().replaceAll(RegExp(r'\s+'), ' ').trim(),
          Duration(milliseconds: at),
        ),
  ];
  if (timed.every((line) => line.text.isEmpty)) return null;
  return formatLrc(Lyrics(timed, synced: true)).trim();
}

String? _id3Text(Uint8List data) {
  if (data.isEmpty) return null;
  final text = _decode(data.sublist(1), data[0]);
  // v2.4 separates multiple values with NUL. Trailing NULs end the string.
  final values = text.split('\u0000').where((part) => part.trim().isNotEmpty);
  return values.isEmpty ? null : values.join('\u0000');
}

/// Resolves numeric ID3 genre references such as "(17)" and "17".
String? _id3Genre(String? value) {
  if (value == null) return null;
  final names = <String>[];
  for (final part in value.split('\u0000')) {
    var rest = part.trim();
    final references = RegExp(r'^\((\d+|RX|CR)\)');
    for (
      var match = references.firstMatch(rest);
      match != null;
      match = references.firstMatch(rest)
    ) {
      final genre = _genreName(match.group(1)!);
      if (genre != null) names.add(genre);
      rest = rest.substring(match.end).trim();
    }
    // "((" escapes a refinement that begins with a literal parenthesis.
    if (rest.startsWith('((')) rest = rest.substring(1);
    if (rest.isNotEmpty) names.add(_genreName(rest) ?? rest);
  }
  final unique = names.toSet();
  return unique.isEmpty ? null : unique.join('; ');
}

String? _genreName(String reference) {
  if (reference == 'RX') return 'Remix';
  if (reference == 'CR') return 'Cover';
  final index = int.tryParse(reference);
  return index != null && index >= 0 && index < id3Genres.length
      ? id3Genres[index]
      : null;
}

/// Reads a terminated string at [start]. Returns the text and the offset
/// after its terminator.
(String, int) _terminated(Uint8List data, int start, int encoding) {
  if (start >= data.length) return ('', data.length);
  final wide = encoding == 1 || encoding == 2;
  var end = start;
  if (wide) {
    while (end + 1 < data.length && (data[end] != 0 || data[end + 1] != 0)) {
      end += 2;
    }
    final next = math.min(end + 2, data.length);
    return (
      _decode(data.sublist(start, math.min(end, data.length)), encoding),
      next,
    );
  }
  while (end < data.length && data[end] != 0) {
    end++;
  }
  return (
    _decode(data.sublist(start, end), encoding),
    math.min(end + 1, data.length),
  );
}

String _decode(List<int> bytes, int encoding) => switch (encoding) {
  0 => latin1.decode(bytes),
  1 => _utf16(bytes, bigEndian: null),
  2 => _utf16(bytes, bigEndian: true),
  _ => _utf8(bytes),
};

/// Decodes UTF-16. A byte-order mark decides endianness when [bigEndian] is
/// null. Without a mark, little-endian is used as most taggers write it.
String _utf16(List<int> bytes, {required bool? bigEndian}) {
  var start = 0;
  var big = bigEndian ?? false;
  if (bigEndian == null && bytes.length >= 2) {
    if (bytes[0] == 0xfe && bytes[1] == 0xff) {
      big = true;
      start = 2;
    } else if (bytes[0] == 0xff && bytes[1] == 0xfe) {
      start = 2;
    }
  }
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    final unit = big
        ? (bytes[i] << 8) | bytes[i + 1]
        : bytes[i] | (bytes[i + 1] << 8);
    // A BOM can repeat at the start of each value in a multi-value frame.
    if (unit == 0xfeff) continue;
    if (unit == 0xfffe) {
      big = !big;
      continue;
    }
    units.add(unit);
  }
  return String.fromCharCodes(units);
}

/// Reverses ID3 unsynchronisation, which inserts 0x00 after each 0xFF.
Uint8List _removeUnsync(Uint8List data) {
  final output = BytesBuilder(copy: false);
  var start = 0;
  for (var i = 0; i + 1 < data.length; i++) {
    if (data[i] == 0xff && data[i + 1] == 0) {
      output.add(Uint8List.sublistView(data, start, i + 1));
      start = i + 2;
      i++;
    }
  }
  if (start == 0) return data;
  output.add(Uint8List.sublistView(data, math.min(start, data.length)));
  return output.takeBytes();
}

// ---------------------------------------------------------------------------
// FLAC and Vorbis comments

Future<void> _readFlac(
  TagSource source,
  int offset,
  _TagBuilder builder,
) async {
  var position = offset;
  for (var blocks = 0; blocks < 128; blocks++) {
    final header = await _readExactly(source, position, 4);
    final last = header[0] & 0x80 != 0;
    final type = header[0] & 0x7f;
    final size = (header[1] << 16) | (header[2] << 8) | header[3];
    position += 4;
    if (type == 0 && size >= 18) {
      final info = await _readExactly(source, position, 18);
      final rate = (info[10] << 12) | (info[11] << 4) | (info[12] >> 4);
      final samples =
          ((info[13] & 0x0f) * 0x100000000) +
          ((info[14] << 24) | (info[15] << 16) | (info[16] << 8) | info[17]);
      if (rate > 0 && samples > 0) {
        builder.duration = Duration(microseconds: samples * 1000000 ~/ rate);
      }
    } else if (type == 4 && size <= maxTagBytes) {
      _vorbisComments(await _readExactly(source, position, size), 0, builder);
    } else if (type == 6 && size <= maxTagBytes) {
      // Reading the picture is only needed to extract it.
      if (builder.wantArtwork) {
        _flacPicture(await _readExactly(source, position, size), builder);
      } else {
        builder.hasArtwork = true;
      }
    }
    position += size;
    if (last) break;
  }
}

void _flacPicture(Uint8List data, _TagBuilder builder) {
  var position = 0;
  final type = _be32(data, position);
  position += 4;
  position += 4 + _be32(data, position); // MIME type
  position += 4 + _be32(data, position); // description
  position += 16; // width, height, depth and palette size
  final length = _be32(data, position);
  position += 4;
  if (length < 0 || position + length > data.length) return;
  builder.picture(
    Uint8List.sublistView(data, position, position + length),
    type,
  );
}

void _vorbisComments(Uint8List data, int offset, _TagBuilder builder) {
  var position = offset;
  position += 4 + _le32(data, position); // vendor string
  final count = _le32(data, position);
  position += 4;
  for (var i = 0; i < count && position + 4 <= data.length; i++) {
    final length = _le32(data, position);
    position += 4;
    if (length < 0 || position + length > data.length) return;
    final comment = _utf8(
      Uint8List.sublistView(data, position, position + length),
    );
    position += length;
    final separator = comment.indexOf('=');
    if (separator <= 0) continue;
    final key = comment.substring(0, separator).toUpperCase();
    final value = comment.substring(separator + 1);
    switch (key) {
      case 'TITLE':
        builder.text('title', value);
      case 'ARTIST':
        builder.addValue('artist', value);
      case 'ALBUM':
        builder.text('album', value);
      case 'ALBUMARTIST' || 'ALBUM ARTIST':
        builder.text('albumArtist', value);
      case 'COMPOSER':
        builder.addValue('composer', value);
      case 'GENRE':
        builder.addValue('genre', value);
      case 'DATE' || 'YEAR' || 'ORIGINALDATE':
        builder.yearFrom(value);
      case 'TRACKNUMBER':
        builder.trackFrom(value);
      case 'DISCNUMBER':
        builder.discFrom(value);
      case 'LYRICS' || 'UNSYNCEDLYRICS':
        builder.text('lyrics', value);
      case 'REPLAYGAIN_TRACK_GAIN' ||
          'REPLAYGAIN_ALBUM_GAIN' ||
          'R128_TRACK_GAIN' ||
          'R128_ALBUM_GAIN':
        builder.replayGain(key, value);
      case 'METADATA_BLOCK_PICTURE':
        if (!builder.wantArtwork) {
          builder.hasArtwork = true;
        } else {
          try {
            _flacPicture(base64.decode(value.trim()), builder);
          } on FormatException {
            // An invalid picture is ignored.
          }
        }
      case 'COVERART':
        if (!builder.wantArtwork) {
          builder.hasArtwork = true;
        } else {
          try {
            builder.picture(base64.decode(value.trim()), 3);
          } on FormatException {
            // An invalid picture is ignored.
          }
        }
    }
  }
}

// ---------------------------------------------------------------------------
// Ogg Vorbis and Opus

Future<void> _readOgg(TagSource source, int offset, _TagBuilder builder) async {
  var position = offset;
  int? serial;
  int? rate;
  var preSkip = 0;
  final packet = BytesBuilder(copy: false);
  var packets = 0;
  for (var page = 0; page < _maxOggPages; page++) {
    final header = await source.read(position, 27);
    if (header.length < 27 || _ascii(header, 0, 4) != 'OggS') return;
    final pageSerial = _le32(header, 14);
    final segments = header[26];
    final table = await _readExactly(source, position + 27, segments);
    final bodyLength = table.fold<int>(0, (sum, value) => sum + value);
    final body = await _readExactly(
      source,
      position + 27 + segments,
      bodyLength,
    );
    position += 27 + segments + bodyLength;
    serial ??= pageSerial;
    if (pageSerial != serial) continue;
    var start = 0;
    for (final lacing in table) {
      packet.add(Uint8List.sublistView(body, start, start + lacing));
      start += lacing;
      if (packet.length > maxTagBytes) return;
      if (lacing < 255) {
        final complete = packet.takeBytes();
        packets++;
        if (packets == 1) {
          if (_ascii(complete, 0, 8) == 'OpusHead' && complete.length >= 12) {
            // Opus timestamps always count 48 kHz samples.
            rate = 48000;
            preSkip = complete[10] | (complete[11] << 8);
          } else if (complete.length >= 16 &&
              complete[0] == 1 &&
              _ascii(complete, 1, 6) == 'vorbis') {
            rate = _le32(complete, 12);
          }
        }
        if (packets == 2) {
          if (rate != null && rate > 0) {
            await _oggDuration(source, serial, rate, preSkip, builder);
          }
          if (_ascii(complete, 0, 8) == 'OpusTags') {
            _vorbisComments(complete, 8, builder);
          } else if (complete.isNotEmpty &&
              complete[0] == 3 &&
              _ascii(complete, 1, 6) == 'vorbis') {
            _vorbisComments(complete, 7, builder);
          }
          return;
        }
      }
    }
  }
}

/// The duration from the last page's granule position: the number of
/// samples decoded by the end of the stream.
Future<void> _oggDuration(
  TagSource source,
  int serial,
  int rate,
  int preSkip,
  _TagBuilder builder,
) async {
  final length = await source.length();
  const window = 65536;
  final start = length > window ? length - window : 0;
  final tail = await source.read(start, length - start);
  for (var i = tail.length - 27; i >= 0; i--) {
    if (tail[i] != 0x4f || _ascii(tail, i, 4) != 'OggS') continue;
    if (_le32(tail, i + 14) != serial) continue;
    final granule = _le32(tail, i + 6) + _le32(tail, i + 10) * 0x100000000;
    final samples = granule - preSkip;
    if (granule > 0 && samples > 0) {
      builder.duration = Duration(microseconds: samples * 1000000 ~/ rate);
    }
    return;
  }
}

// ---------------------------------------------------------------------------
// MPEG audio (MP3)

const _mpeg1Layer3Rates = [
  0,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  160,
  192,
  224,
  256,
  320,
];
const _mpeg2Layer3Rates = [
  0,
  8,
  16,
  24,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  144,
  160,
];
const _mpegSampleRates = {
  3: [44100, 48000, 32000], // MPEG-1
  2: [22050, 24000, 16000], // MPEG-2
  0: [11025, 12000, 8000], // MPEG-2.5
};

/// The duration of an MP3 file without decoding it. A Xing, Info or VBRI
/// header gives the exact frame count, which also covers variable bitrate.
/// Without one, the file is constant bitrate and the length follows from the
/// audio size and bitrate. Only Layer III is handled.
Future<void> _readMpegDuration(
  TagSource source,
  int offset,
  int length,
  _TagBuilder builder,
) async {
  final head = await source.read(offset, 4096);
  for (var i = 0; i + 4 <= head.length; i++) {
    if (head[i] != 0xff || head[i + 1] & 0xe0 != 0xe0) continue;
    final version = head[i + 1] >> 3 & 3;
    final layer = head[i + 1] >> 1 & 3;
    final bitrateIndex = head[i + 2] >> 4;
    final rateIndex = head[i + 2] >> 2 & 3;
    if (version == 1 ||
        layer != 1 ||
        bitrateIndex == 0 ||
        bitrateIndex == 15 ||
        rateIndex == 3) {
      continue;
    }
    final sampleRate = _mpegSampleRates[version]![rateIndex];
    final mono = head[i + 3] >> 6 == 3;
    final samplesPerFrame = version == 3 ? 1152 : 576;
    final sideInfo = version == 3 ? (mono ? 17 : 32) : (mono ? 9 : 17);
    final frame = await source.read(offset + i, 4 + sideInfo + 120);
    final xing = 4 + sideInfo;
    int? frames;
    final tag = _ascii(frame, xing, 4);
    if ((tag == 'Xing' || tag == 'Info') && frame.length >= xing + 12) {
      final flags = _be32(frame, xing + 4);
      if (flags & 1 != 0) frames = _be32(frame, xing + 8);
    } else if (_ascii(frame, 36, 4) == 'VBRI' && frame.length >= 54) {
      frames = _be32(frame, 50);
    }
    if (frames != null && frames > 0) {
      builder.duration = Duration(
        microseconds: frames * samplesPerFrame * 1000000 ~/ sampleRate,
      );
      return;
    }
    final kbps = (version == 3
        ? _mpeg1Layer3Rates
        : _mpeg2Layer3Rates)[bitrateIndex];
    final audioBytes = length - offset - i;
    if (kbps > 0 && audioBytes > 0) {
      builder.duration = Duration(microseconds: audioBytes * 8000 ~/ kbps);
    }
    return;
  }
}

// ---------------------------------------------------------------------------
// MP4 and M4A

typedef _Atom = ({String type, int start, int end});

Future<List<_Atom>> _atoms(TagSource source, int start, int end) async {
  final atoms = <_Atom>[];
  var position = start;
  while (position + 8 <= end && atoms.length < 512) {
    final header = await source.read(position, 16);
    if (header.length < 8) break;
    var size = _be32(header, 0);
    final type = latin1.decode(header.sublist(4, 8));
    var headerLength = 8;
    if (size == 1) {
      if (header.length < 16) break;
      size = _be32(header, 8) * 0x100000000 + _be32(header, 12);
      headerLength = 16;
    } else if (size == 0) {
      size = end - position;
    }
    if (size < headerLength || position + size > end) break;
    atoms.add((
      type: type,
      start: position + headerLength,
      end: position + size,
    ));
    position += size;
  }
  return atoms;
}

Future<void> _readMp4(
  TagSource source,
  int offset,
  int length,
  _TagBuilder builder,
) async {
  for (final moov in await _atoms(source, offset, length)) {
    if (moov.type != 'moov') continue;
    for (final child in await _atoms(source, moov.start, moov.end)) {
      if (child.type == 'mvhd') {
        final header = await source.read(child.start, 32);
        if (header.length < 20) continue;
        final version = header[0];
        final timescale = version == 1 ? _be32(header, 20) : _be32(header, 12);
        final duration = version == 1 && header.length >= 32
            ? _be32(header, 24) * 0x100000000 + _be32(header, 28)
            : _be32(header, 16);
        if (timescale > 0 && duration > 0) {
          builder.duration = Duration(
            microseconds: duration * 1000000 ~/ timescale,
          );
        }
      } else if (child.type == 'udta') {
        for (final meta in await _atoms(source, child.start, child.end)) {
          if (meta.type != 'meta') continue;
          final probe = await source.read(meta.start, 12);
          // Most files use a full box with four bytes of version and flags.
          final start = _ascii(probe, 4, 4) == 'hdlr'
              ? meta.start
              : meta.start + 4;
          for (final ilst in await _atoms(source, start, meta.end)) {
            if (ilst.type != 'ilst') continue;
            for (final item in await _atoms(source, ilst.start, ilst.end)) {
              if (item.type == 'covr' && !builder.wantArtwork) {
                builder.hasArtwork = true;
                continue;
              }
              if (item.end - item.start > maxTagBytes) continue;
              final data = await _readExactly(
                source,
                item.start,
                item.end - item.start,
              );
              _mp4Item(item.type, data, builder);
            }
          }
        }
      }
    }
    return;
  }
}

void _mp4Item(String type, Uint8List data, _TagBuilder builder) {
  if (type == '----') {
    var position = 0;
    String? name;
    Uint8List? value;
    while (position + 8 <= data.length) {
      final size = _be32(data, position);
      if (size < 8 || position + size > data.length) return;
      final atom = _ascii(data, position + 4, 4);
      if (atom == 'name' && size >= 12) {
        name = _utf8(
          Uint8List.sublistView(data, position + 12, position + size),
        );
      } else if (atom == 'data' && size >= 16) {
        value = Uint8List.sublistView(data, position + 16, position + size);
      }
      position += size;
    }
    if (name != null && value != null) {
      builder.replayGain(name, _utf8(value));
    }
    return;
  }
  var position = 0;
  while (position + 16 <= data.length) {
    final size = _be32(data, position);
    if (size < 16 || position + size > data.length) return;
    if (_ascii(data, position + 4, 4) == 'data') {
      final kind = _be32(data, position + 8) & 0xffffff;
      final value = Uint8List.sublistView(data, position + 16, position + size);
      _mp4Value(type, kind, value, builder);
    }
    position += size;
  }
}

void _mp4Value(String type, int kind, Uint8List value, _TagBuilder builder) {
  String text() => _utf8(value);
  switch (type) {
    case '©nam':
      builder.text('title', text());
    case '©ART':
      builder.addValue('artist', text());
    case 'aART':
      builder.text('albumArtist', text());
    case '©alb':
      builder.text('album', text());
    case '©wrt':
      builder.text('composer', text());
    case '©gen':
      builder.addValue('genre', text());
    case 'gnre':
      if (value.length >= 2) {
        final index = ((value[0] << 8) | value[1]) - 1;
        if (index >= 0 && index < id3Genres.length) {
          builder.addValue('genre', id3Genres[index]);
        }
      }
    case '©day':
      builder.yearFrom(text());
    case 'trkn':
      if (value.length >= 4) {
        builder.trackFrom('${(value[2] << 8) | value[3]}');
      }
    case 'disk':
      if (value.length >= 4) {
        builder.discFrom('${(value[2] << 8) | value[3]}');
      }
    case '©lyr':
      builder.text('lyrics', text());
    case 'covr':
      if (kind == 13 || kind == 14 || kind == 27 || kind == 0) {
        builder.picture(value, 3);
      }
  }
}

// ---------------------------------------------------------------------------
// WAV and AIFF

Future<void> _readRiff(
  TagSource source,
  int offset,
  int length,
  _TagBuilder builder,
) async {
  var position = offset;
  int? byteRate;
  int? dataSize;
  for (var chunks = 0; chunks < 256 && position + 8 <= length; chunks++) {
    final header = await _readExactly(source, position, 8);
    final id = _ascii(header, 0, 4);
    final size = _le32(header, 4) & 0xffffffff;
    final start = position + 8;
    if (id == 'fmt ' && size >= 12) {
      byteRate = _le32(await _readExactly(source, start, 12), 8);
    } else if (id == 'data') {
      dataSize = size;
    } else if (id == 'LIST' && size <= maxTagBytes && size >= 4) {
      final list = await _readExactly(source, start, size);
      if (_ascii(list, 0, 4) == 'INFO') _riffInfo(list, builder);
    } else if ((id == 'id3 ' || id == 'ID3 ') && size <= maxTagBytes) {
      await _readId3(source, start, builder);
    }
    position = start + size + (size.isOdd ? 1 : 0);
  }
  if (byteRate != null && byteRate > 0 && dataSize != null && dataSize > 0) {
    builder.duration = Duration(microseconds: dataSize * 1000000 ~/ byteRate);
  }
}

void _riffInfo(Uint8List list, _TagBuilder builder) {
  var position = 4;
  while (position + 8 <= list.length) {
    final id = _ascii(list, position, 4);
    final size = _le32(list, position + 4);
    final start = position + 8;
    if (size < 0 || start + size > list.length) return;
    final value = _utf8(Uint8List.sublistView(list, start, start + size))
        .replaceAll('\u0000', '');
    switch (id) {
      case 'INAM':
        builder.text('title', value);
      case 'IART':
        builder.text('artist', value);
      case 'IPRD':
        builder.text('album', value);
      case 'IGNR':
        builder.text('genre', value);
      case 'ICRD':
        builder.yearFrom(value);
      case 'ITRK' || 'IPRT':
        builder.trackFrom(value);
      case 'IMUS':
        builder.text('composer', value);
    }
    position = start + size + (size.isOdd ? 1 : 0);
  }
}

Future<void> _readAiff(
  TagSource source,
  int offset,
  int length,
  _TagBuilder builder,
) async {
  var position = offset;
  for (var chunks = 0; chunks < 256 && position + 8 <= length; chunks++) {
    final header = await _readExactly(source, position, 8);
    final id = _ascii(header, 0, 4);
    final size = _be32(header, 4) & 0xffffffff;
    final start = position + 8;
    if (id == 'ID3 ' && size <= maxTagBytes) {
      await _readId3(source, start, builder);
    } else if ((id == 'NAME' || id == 'AUTH') && size <= 4096) {
      final value = _utf8(await _readExactly(source, start, size));
      builder.text(id == 'NAME' ? 'title' : 'artist', value);
    }
    position = start + size + (size.isOdd ? 1 : 0);
  }
}

/// The standard ID3v1 genre list (indices 0 to 79).
const id3Genres = [
  'Blues',
  'Classic Rock',
  'Country',
  'Dance',
  'Disco',
  'Funk',
  'Grunge',
  'Hip-Hop',
  'Jazz',
  'Metal',
  'New Age',
  'Oldies',
  'Other',
  'Pop',
  'R&B',
  'Rap',
  'Reggae',
  'Rock',
  'Techno',
  'Industrial',
  'Alternative',
  'Ska',
  'Death Metal',
  'Pranks',
  'Soundtrack',
  'Euro-Techno',
  'Ambient',
  'Trip-Hop',
  'Vocal',
  'Jazz+Funk',
  'Fusion',
  'Trance',
  'Classical',
  'Instrumental',
  'Acid',
  'House',
  'Game',
  'Sound Clip',
  'Gospel',
  'Noise',
  'Alternative Rock',
  'Bass',
  'Soul',
  'Punk',
  'Space',
  'Meditative',
  'Instrumental Pop',
  'Instrumental Rock',
  'Ethnic',
  'Gothic',
  'Darkwave',
  'Techno-Industrial',
  'Electronic',
  'Pop-Folk',
  'Eurodance',
  'Dream',
  'Southern Rock',
  'Comedy',
  'Cult',
  'Gangsta',
  'Top 40',
  'Christian Rap',
  'Pop-Funk',
  'Jungle',
  'Native American',
  'Cabaret',
  'New Wave',
  'Psychedelic',
  'Rave',
  'Showtunes',
  'Trailer',
  'Lo-Fi',
  'Tribal',
  'Acid Punk',
  'Acid Jazz',
  'Polka',
  'Retro',
  'Musical',
  'Rock & Roll',
  'Hard Rock',
];
