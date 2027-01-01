/// Writes lyrics into an MP3 or FLAC file: the one place PORTA changes the
/// contents of a file the listener already has.
///
/// The original is never written to. A new copy is made beside it, read back
/// from disk and checked (the audio identical, every other detail kept, the
/// lyrics there), and only then renamed over the original. Anything that fails
/// or is interrupted before that rename leaves the original as it was.
///
/// The file is untrusted input: a shape that cannot be rewritten without
/// losing something is refused, not guessed at.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../domain/audio_track.dart';
import '../domain/tag_reader.dart';

enum EmbedResult {
  written,

  /// Not an MP3 or FLAC file, or tags PORTA cannot rewrite safely.
  unsupported,

  /// More text than PORTA can read back, so it could not be checked.
  tooLong,

  /// Writing or checking failed. The original is as it was.
  failed,
}

/// The longest lyrics written: what the tag reader gives back whole.
const maxEmbedChars = 64 * 1024;

/// Whether [path] has the name of a file lyrics can be written into.
bool canEmbedLyrics(String path) {
  final name = path.toLowerCase();
  return name.endsWith('.mp3') || name.endsWith('.flac');
}

class _Unsupported implements Exception {}

/// The new start of the file, and where the audio starts in the old one.
class _Rewrite {
  const _Rewrite(this.head, this.audioStart, this.kept);

  final Uint8List head;
  final int audioStart;

  /// The frames or blocks carried over, byte for byte.
  final List<Uint8List> kept;
}

const _chunk = 256 * 1024;

/// Puts [lyrics] into the file at [path], replacing any lyrics already in it.
///
/// [tamper] is for tests: it runs on the finished copy before it is checked, to
/// break the copy or the write.
Future<EmbedResult> embedLyrics(
  String path,
  String lyrics, {
  Future<void> Function(File copy)? tamper,
}) async {
  final text = lyrics.trim();
  if (text.isEmpty || !canEmbedLyrics(path)) return EmbedResult.unsupported;
  if (text.length > maxEmbedChars || text.contains('\u0000')) {
    return EmbedResult.tooLong;
  }
  final original = File(path);
  File? copy;
  try {
    // A link would be replaced by a file, leaving what it points at alone.
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return EmbedResult.unsupported;
    }
    final flac = path.toLowerCase().endsWith('.flac');
    final _Rewrite rewrite;
    // The old tag, to see at the end that nothing else has changed it.
    final Uint8List old;
    final reader = await original.open();
    try {
      rewrite = flac ? await _flac(reader, text) : await _mp3(reader, text);
      await reader.setPosition(0);
      old = await _exactly(reader, rewrite.audioStart);
    } finally {
      await reader.close();
    }
    final was = await withFileTagSource(path, readAudioTags);

    copy = await _unused(original);
    // Copied first, so that it keeps the original's permissions.
    await original.copy(copy.path);
    await _write(copy, rewrite, original);
    await tamper?.call(copy);

    if (!await _readsBack(copy, flac, rewrite, was, text) ||
        !await _sameAudio(original, rewrite, copy)) {
      return EmbedResult.failed;
    }
    // Something else changed the song meanwhile: its change wins.
    if (!await _startsWith(original, old)) return EmbedResult.failed;
    await copy.rename(path);
    copy = null;
    return EmbedResult.written;
  } on _Unsupported {
    return EmbedResult.unsupported;
  } on FileSystemException {
    return EmbedResult.failed;
  } finally {
    try {
      if (copy != null && await copy.exists()) await copy.delete();
    } on FileSystemException {
      // A hidden leftover; the original is untouched.
    }
  }
}

/// A hidden name beside [original] that nothing else has.
Future<File> _unused(File original) async {
  final random = math.Random.secure();
  final name = [
    for (var i = 0; i < 12; i++) random.nextInt(16).toRadixString(16),
  ].join();
  final path = '${original.parent.path}/.porta-lyrics-$name.tmp';
  if (await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw FileSystemException('The name is taken');
  }
  return File(path);
}

Future<void> _write(File copy, _Rewrite rewrite, File original) async {
  final source = await original.open();
  try {
    // Write mode empties the copy first and keeps its permissions.
    final target = await copy.open(mode: FileMode.write);
    try {
      await target.writeFrom(rewrite.head);
      await source.setPosition(rewrite.audioStart);
      while (true) {
        final bytes = await source.read(_chunk);
        if (bytes.isEmpty) break;
        await target.writeFrom(bytes);
      }
      await target.flush();
    } finally {
      await target.close();
    }
  } finally {
    await source.close();
  }
}

Future<bool> _sameAudio(File original, _Rewrite rewrite, File copy) async {
  final length = await original.length() - rewrite.audioStart;
  if (await copy.length() - rewrite.head.length != length) return false;
  final a = await original.open();
  try {
    final b = await copy.open();
    try {
      await a.setPosition(rewrite.audioStart);
      await b.setPosition(rewrite.head.length);
      var left = length;
      while (left > 0) {
        final count = math.min(left, _chunk);
        final one = await _exactly(a, count);
        if (!listEquals(one, await _exactly(b, count))) return false;
        left -= count;
      }
      return true;
    } finally {
      await b.close();
    }
  } finally {
    await a.close();
  }
}

Future<bool> _startsWith(File file, Uint8List start) async {
  final reader = await file.open();
  try {
    return listEquals(await _exactly(reader, start.length), start);
  } on _Unsupported {
    return false;
  } finally {
    await reader.close();
  }
}

Future<bool> _readsBack(
  File copy,
  bool flac,
  _Rewrite rewrite,
  ParsedAudio was,
  String text,
) async {
  // The copy's head must be what was built, and carry what was kept.
  final reader = await copy.open();
  try {
    final head = await _exactly(reader, rewrite.head.length);
    if (!listEquals(head, rewrite.head)) return false;
    await reader.setPosition(0);
    final again = flac ? await _flac(reader, text) : await _mp3(reader, text);
    if (again.audioStart != rewrite.head.length) return false;
    if (again.kept.length != rewrite.kept.length) return false;
    for (var i = 0; i < again.kept.length; i++) {
      if (!listEquals(again.kept[i], rewrite.kept[i])) return false;
    }
  } on _Unsupported {
    return false;
  } finally {
    await reader.close();
  }
  final now = await withFileTagSource(copy.path, readAudioTags);
  if (now.tags.lyrics != text) return false;
  return _kept(was.tags, now.tags);
}

/// Whether every detail [was] had is still there.
bool _kept(AudioTags was, AudioTags now) {
  bool same(Object? before, Object? after) => before == null || before == after;
  return same(was.title, now.title) &&
      same(was.artist, now.artist) &&
      same(was.album, now.album) &&
      same(was.albumArtist, now.albumArtist) &&
      same(was.composer, now.composer) &&
      same(was.genre, now.genre) &&
      same(was.year, now.year) &&
      same(was.track, now.track) &&
      same(was.disc, now.disc) &&
      same(was.replayGainTrackDb, now.replayGainTrackDb) &&
      same(was.replayGainAlbumDb, now.replayGainAlbumDb) &&
      (!was.hasArtwork || now.hasArtwork);
}

Future<Uint8List> _exactly(RandomAccessFile file, int count) async {
  final bytes = Uint8List(count);
  var filled = 0;
  while (filled < count) {
    final read = await file.readInto(bytes, filled, count);
    if (read <= 0) throw _Unsupported();
    filled += read;
  }
  return bytes;
}

Uint8List _bytes(Iterable<List<int>> parts) {
  final builder = BytesBuilder(copy: false);
  for (final part in parts) {
    builder.add(part);
  }
  return builder.takeBytes();
}

List<int> _be32(int value) => [
  (value >> 24) & 0xff,
  (value >> 16) & 0xff,
  (value >> 8) & 0xff,
  value & 0xff,
];

List<int> _le32(int value) => _be32(value).reversed.toList();

int _readBe32(Uint8List b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

int _readLe32(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

// ---------------------------------------------------------------------------
// MP3: an ID3v2.3 or 2.4 tag in front of the audio.

List<int> _syncsafe(int value) => [
  (value >> 21) & 0x7f,
  (value >> 14) & 0x7f,
  (value >> 7) & 0x7f,
  value & 0x7f,
];

int _readSyncsafe(Uint8List b, int o) {
  if (b[o] > 0x7f || b[o + 1] > 0x7f || b[o + 2] > 0x7f || b[o + 3] > 0x7f) {
    throw _Unsupported();
  }
  return (b[o] << 21) | (b[o + 1] << 14) | (b[o + 2] << 7) | b[o + 3];
}

final _frameId = RegExp(r'^[A-Z0-9]{4}$');

List<int> _utf16(String text) => [
  0xff,
  0xfe,
  for (final unit in text.codeUnits) ...[unit & 0xff, unit >> 8],
];

Uint8List _frame(int major, String id, List<int> data) => _bytes([
  ascii.encode(id),
  major == 4 ? _syncsafe(data.length) : _be32(data.length),
  const [0, 0],
  data,
]);

/// A text frame. Version 2.3 has no UTF-8.
Uint8List _textFrame(int major, String id, String text) => _frame(
  major,
  id,
  major == 4 ? [3, ...utf8.encode(text)] : [1, ..._utf16(text)],
);

Uint8List _lyricsFrame(int major, String text) => _frame(
  major,
  'USLT',
  major == 4
      ? [3, ...ascii.encode('und'), 0, ...utf8.encode(text)]
      : [1, ...ascii.encode('und'), 0xff, 0xfe, 0, 0, ..._utf16(text)],
);

Future<_Rewrite> _mp3(RandomAccessFile file, String text) async {
  await file.setPosition(0);
  final length = await file.length();
  if (length < 10) throw _Unsupported();
  final header = await _exactly(file, 10);
  var major = 3;
  var audioStart = 0;
  final kept = <Uint8List>[];
  final tagged = header[0] == 0x49 && header[1] == 0x44 && header[2] == 0x33;
  if (tagged) {
    major = header[3];
    // Unsynchronisation, an extended header or a footer would all have to
    // be redone, and version 2.2 has other frames altogether.
    if (major < 3 || major > 4 || header[5] & 0xdf != 0) throw _Unsupported();
    final size = _readSyncsafe(header, 6);
    audioStart = 10 + size;
    if (size > maxTagBytes || audioStart >= length) throw _Unsupported();
    final body = await _exactly(file, size);
    var position = 0;
    while (position + 10 <= size && body[position] != 0) {
      final id = String.fromCharCodes(body, position, position + 4);
      if (!_frameId.hasMatch(id)) throw _Unsupported();
      final frameSize = major == 4
          ? _readSyncsafe(body, position + 4)
          : _readBe32(body, position + 4);
      final end = position + 10 + frameSize;
      if (frameSize <= 0 || end > size) throw _Unsupported();
      final frame = Uint8List.sublistView(body, position, end);
      if (id != 'USLT' && !(id == 'SYLT' && _isSungText(major, frame))) {
        kept.add(Uint8List.fromList(frame));
      }
      position = end;
    }
    // What follows the frames must be padding, or something would be lost.
    for (var i = position; i < size; i++) {
      if (body[i] != 0) throw _Unsupported();
    }
  }
  await _requireMpeg(file, audioStart, length);
  // A file with only the old tag at its end: its words go into the new one,
  // or players would stop showing them.
  final old = tagged ? const <Uint8List>[] : await _fromId3v1(file, length);
  final frames = [...kept, ...old, _lyricsFrame(major, text)];
  const padding = 1024;
  final size = frames.fold<int>(padding, (sum, frame) => sum + frame.length);
  final head = _bytes([
    ascii.encode('ID3'),
    [major, 0, 0],
    _syncsafe(size),
    ...frames,
    Uint8List(padding),
  ]);
  return _Rewrite(head, audioStart, [...kept, ...old]);
}

/// Whether a SYLT [frame] holds the words, which the new lyrics replace:
/// left in place, other players would go on showing the old ones.
bool _isSungText(int major, Uint8List frame) {
  final format = frame[9];
  // Compressed or encrypted: nothing can be said of it, so it stays.
  if (format & (major == 3 ? 0xc0 : 0x0c) != 0) return false;
  var at = 10;
  if (format & (major == 3 ? 0x20 : 0x40) != 0) at += 1;
  if (major == 4 && format & 0x01 != 0) at += 4;
  // Encoding, language, time format, then the content type.
  return at + 5 < frame.length && isSungSyncedText(frame[at + 5]);
}

/// An MPEG audio frame must begin soon after [start].
Future<void> _requireMpeg(RandomAccessFile file, int start, int length) async {
  await file.setPosition(start);
  final bytes = await _exactly(file, math.min(64 * 1024, length - start));
  // Another kind of file under an MP3's name: a tag in front would break it.
  final magic = String.fromCharCodes(bytes.take(8));
  if (['fLaC', 'RIFF', 'OggS', 'FORM'].any(magic.startsWith) ||
      magic.endsWith('ftyp')) {
    throw _Unsupported();
  }
  for (var i = 0; i + 2 < bytes.length; i++) {
    if (bytes[i] == 0xff &&
        bytes[i + 1] & 0xe0 == 0xe0 &&
        bytes[i + 1] & 0x06 != 0 &&
        bytes[i + 2] & 0xf0 != 0xf0) {
      return;
    }
  }
  throw _Unsupported();
}

Future<List<Uint8List>> _fromId3v1(RandomAccessFile file, int length) async {
  if (length < 128) return const [];
  await file.setPosition(length - 128);
  final tag = await _exactly(file, 128);
  if (String.fromCharCodes(tag, 0, 3) != 'TAG') return const [];
  String field(int start, int count) {
    final bytes = tag.sublist(start, start + count);
    final end = bytes.indexOf(0);
    return latin1.decode(end < 0 ? bytes : bytes.sublist(0, end)).trim();
  }

  final track = tag[125] == 0 && tag[126] != 0 ? '${tag[126]}' : '';
  return [
    for (final (id, value) in [
      ('TIT2', field(3, 30)),
      ('TPE1', field(33, 30)),
      ('TALB', field(63, 30)),
      ('TYER', field(93, 4)),
      ('TRCK', track),
    ])
      if (value.isNotEmpty) _textFrame(3, id, value),
  ];
}

// ---------------------------------------------------------------------------
// FLAC: metadata blocks, then the audio frames.

const _vorbis = 4;
const _padding = 1;
const _maxBlock = 0xffffff;

Uint8List _block(int type, List<int> data, {bool last = false}) {
  if (data.length > _maxBlock) throw _Unsupported();
  return _bytes([
    [
      (last ? 0x80 : 0) | type,
      (data.length >> 16) & 0xff,
      (data.length >> 8) & 0xff,
      data.length & 0xff,
    ],
    data,
  ]);
}

/// The comment block with [text] as its lyrics, and everything else in it as
/// it was. Null [data] makes a new one.
Uint8List _comments(Uint8List? data, String text) {
  final entries = <Uint8List>[];
  Uint8List vendor = Uint8List.fromList(utf8.encode('PORTA'));
  if (data != null) {
    var position = 0;
    Uint8List next() {
      if (position + 4 > data.length) throw _Unsupported();
      final length = _readLe32(data, position);
      position += 4;
      if (length > data.length - position) throw _Unsupported();
      final value = Uint8List.sublistView(data, position, position + length);
      position += length;
      return value;
    }

    vendor = next();
    if (position + 4 > data.length) throw _Unsupported();
    final count = _readLe32(data, position);
    position += 4;
    for (var i = 0; i < count; i++) {
      final entry = next();
      final equals = entry.indexOf(0x3d);
      final key = equals < 0
          ? ''
          : String.fromCharCodes(entry, 0, equals).toUpperCase();
      if (key != 'LYRICS' && key != 'UNSYNCEDLYRICS') entries.add(entry);
    }
    if (position != data.length) throw _Unsupported();
  }
  entries.add(Uint8List.fromList(utf8.encode('LYRICS=$text')));
  return _bytes([
    _le32(vendor.length),
    vendor,
    _le32(entries.length),
    for (final entry in entries) ...[_le32(entry.length), entry],
  ]);
}

Future<_Rewrite> _flac(RandomAccessFile file, String text) async {
  await file.setPosition(0);
  final length = await file.length();
  if (length < 42) throw _Unsupported();
  final magic = await _exactly(file, 4);
  if (String.fromCharCodes(magic) != 'fLaC') throw _Unsupported();
  var position = 4;
  var total = 0;
  var last = false;
  final blocks = <(int, Uint8List)>[];
  Uint8List? comments;
  while (!last) {
    if (blocks.length >= 128 || position + 4 > length) throw _Unsupported();
    final header = await _exactly(file, 4);
    last = header[0] & 0x80 != 0;
    final type = header[0] & 0x7f;
    final size = (header[1] << 16) | (header[2] << 8) | header[3];
    position += 4 + size;
    total += size;
    if (type == 127 || position > length || total > maxTagBytes) {
      throw _Unsupported();
    }
    final data = await _exactly(file, size);
    if (blocks.isEmpty && (type != 0 || size != 34)) throw _Unsupported();
    if (type == _vorbis) {
      if (comments != null) throw _Unsupported();
      comments = data;
      blocks.add((type, data));
    } else if (type != _padding) {
      blocks.add((type, data));
    }
  }
  // The audio starts with a frame's sync code.
  if (position + 2 > length) throw _Unsupported();
  final sync = await _exactly(file, 2);
  if (sync[0] != 0xff || sync[1] & 0xfe != 0xf8) throw _Unsupported();

  final kept = <Uint8List>[];
  final out = <List<int>>[ascii.encode('fLaC')];
  for (final (type, data) in blocks) {
    if (type == _vorbis) {
      out.add(_block(type, _comments(data, text)));
    } else {
      final block = _block(type, data);
      kept.add(block);
      out.add(block);
    }
  }
  // Every other comment has to survive too: compared with no lyrics in it.
  kept.add(_comments(comments, ''));
  if (comments == null) out.add(_block(_vorbis, _comments(null, text)));
  out.add(_block(_padding, Uint8List(4096), last: true));
  return _Rewrite(_bytes(out), position, kept);
}
