/// Looking inside ZIP, TAR, 7z and RAR archives, and GZIP, BZIP2 and XZ files. An
/// archive is untrusted: every size is checked against the file and against a
/// limit, a name inside it is only ever shown (never used as a path), links
/// are not followed and passwords are not asked for.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive_io.dart'
    show BZip2Decoder, InputFileStream, OutputFileStream, XZDecoder, getCrc32;
import 'package:koni_reading/rar.dart';
import 'package:koni_reading/sevenz.dart';

enum ArchiveKind {
  zip('ZIP archive'),
  sevenZip('7-Zip archive'),
  rar('RAR archive'),
  tar('TAR archive'),
  gzip('GZIP'),
  bzip2('BZIP2'),
  xz('XZ');

  const ArchiveKind(this.label);
  final String label;
}

class ArchiveLimits {
  const ArchiveLimits({
    this.entries = 20000,
    this.entryBytes = 256 * 1024 * 1024,
    this.containerBytes = 512 * 1024 * 1024,
    this.directoryBytes = 16 * 1024 * 1024,
  });

  /// The most entries listed.
  final int entries;

  /// The largest single entry that is taken out to be looked at.
  final int entryBytes;

  /// The most a compressed file may grow to before it is listed.
  final int containerBytes;

  /// The largest ZIP table of contents.
  final int directoryBytes;
}

enum ArchiveProblem {
  damaged('This archive is damaged or not what its name says.'),
  tooLarge('This is larger than PORTA opens from an archive.'),
  encrypted('This is protected by a password.'),
  unsupported('This entry is packed in a way PORTA cannot read.'),
  slow('This took too long to unpack, so PORTA stopped.');

  const ArchiveProblem(this.message);
  final String message;
}

class ArchiveProblemException implements Exception {
  const ArchiveProblemException(this.problem);
  final ArchiveProblem problem;

  @override
  String toString() => 'ArchiveProblemException(${problem.name})';
}

Never _fail([ArchiveProblem problem = ArchiveProblem.damaged]) =>
    throw ArchiveProblemException(problem);

/// The longest the 7z and RAR readers may work on one request.
const archiveTimeLimit = Duration(minutes: 1);

/// As [Isolate.run], but stopped after [limit]: however a file is made, it
/// does not keep PORTA busy for longer.
Future<T> runWithin<T>(T Function() work, Duration limit) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(
    _answer<T>,
    (port.sendPort, work),
    onError: port.sendPort,
    onExit: port.sendPort,
  );
  try {
    final message = await port.first.timeout(limit);
    return switch (message) {
      (true, final Object? value) => value as T,
      (false, final Object error) => throw error,
      // It died without answering, for one for want of memory.
      _ => throw const ArchiveProblemException(ArchiveProblem.tooLarge),
    };
  } on TimeoutException {
    throw const ArchiveProblemException(ArchiveProblem.slow);
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _answer<T>((SendPort, T Function()) request) {
  final (reply, work) = request;
  try {
    Isolate.exit(reply, (true, work()));
  } on Exception catch (error) {
    Isolate.exit(reply, (false, error));
  }
}

class ArchiveItem {
  const ArchiveItem({
    required this.parts,
    required this.size,
    required this.offset,
    this.packed = 0,
    this.method = 0,
    this.crc,
    this.folder = false,
    this.blocked,
  });

  /// The folders down to the entry and its name, cleaned for showing.
  final List<String> parts;

  String get name => parts.last;

  /// Its size once unpacked.
  final int size;

  /// Where it starts in the file that is read.
  final int offset;

  /// Its size in the archive.
  final int packed;

  final int method;
  final int? crc;
  final bool folder;

  /// Why it cannot be opened, when it cannot.
  final ArchiveProblem? blocked;
}

class ArchiveListing {
  const ArchiveListing({
    required this.kind,
    required this.items,
    required this.path,
    this.cut = false,
  });

  final ArchiveKind kind;
  final List<ArchiveItem> items;

  /// The file the entries are read from: the archive, or what a compressed
  /// one unpacked to.
  final String path;

  /// Whether there are more entries than were listed.
  final bool cut;
}

ArchiveKind? detectArchive(Uint8List prefix, String? extension) {
  bool starts(List<int> mark) {
    if (prefix.length < mark.length) return false;
    for (var i = 0; i < mark.length; i++) {
      if (prefix[i] != mark[i]) return false;
    }
    return true;
  }

  if (starts(const [0x50, 0x4b, 0x03, 0x04]) ||
      starts(const [0x50, 0x4b, 0x05, 0x06])) {
    return ArchiveKind.zip;
  }
  if (starts(const [0x1f, 0x8b, 0x08])) return ArchiveKind.gzip;
  if (starts(const [0x42, 0x5a, 0x68]) &&
      prefix.length > 3 &&
      prefix[3] >= 0x31 &&
      prefix[3] <= 0x39) {
    return ArchiveKind.bzip2;
  }
  if (starts(const [0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00])) {
    return ArchiveKind.xz;
  }
  if (starts(const [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c])) {
    return ArchiveKind.sevenZip;
  }
  if (starts(const [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07])) {
    return ArchiveKind.rar;
  }
  // TAR's own mark is past what is read to tell files apart.
  if (extension == 'tar') return ArchiveKind.tar;
  return null;
}

/// The parts of a stored name that are safe to show.
List<String> _parts(String name) => [
  for (final part in name.split(RegExp(r'[/\\]')))
    if (part.isNotEmpty && part != '.' && part != '..')
      part.replaceAll(
        RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'),
        '_',
      ),
];

String _text(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Reads the table of contents of the archive at [path]. A compressed file is
/// first unpacked into [workspace]. [name] is the archive's own name.
ArchiveListing listArchive(
  String path,
  ArchiveKind kind, {
  required String workspace,
  required String name,
  ArchiveLimits limits = const ArchiveLimits(),
}) {
  try {
    switch (kind) {
      case ArchiveKind.zip:
        return _listZip(path, limits);
      case ArchiveKind.tar:
        return _listTar(path, kind, limits);
      case ArchiveKind.sevenZip:
        return _sevenZ(
          path,
          limits,
          (archive) => _listSevenZ(path, archive, limits),
        );
      case ArchiveKind.rar:
        return _rar(path, limits, (archive) => _listRar(path, archive, limits));
      case ArchiveKind.gzip || ArchiveKind.bzip2 || ArchiveKind.xz:
        final unpacked = '$workspace/unpacked';
        _decompress(path, unpacked, kind, limits.containerBytes);
        if (_isTar(unpacked)) return _listTar(unpacked, kind, limits);
        final size = File(unpacked).lengthSync();
        // The one file inside takes the archive's name without its ending.
        var inner = name.replaceFirst(
          RegExp(r'\.(gz|gzip|bz2|xz)$', caseSensitive: false),
          '',
        );
        if (inner == name) inner = '$name contents';
        final parts = _parts(inner);
        return ArchiveListing(
          kind: kind,
          path: unpacked,
          items: [
            ArchiveItem(
              parts: parts.isEmpty ? ['contents'] : [parts.last],
              size: size,
              offset: 0,
              packed: size,
              blocked: size > limits.entryBytes
                  ? ArchiveProblem.tooLarge
                  : null,
            ),
          ],
        );
    }
  } on ArchiveProblemException {
    rethrow;
  } on Object {
    // A damaged file can trip a decoder in any way.
    _fail();
  }
}

// --- ZIP ---------------------------------------------------------------

Uint8List _read(RandomAccessFile file, int offset, int length) {
  if (offset < 0 || length < 0 || offset + length > file.lengthSync()) _fail();
  file.setPositionSync(offset);
  final bytes = file.readSync(length);
  if (bytes.length != length) _fail();
  return bytes;
}

ArchiveListing _listZip(String path, ArchiveLimits limits) {
  final file = File(path).openSync();
  try {
    final length = file.lengthSync();
    // The table's end record sits behind a comment of at most 64 KB.
    final tail = math.min(length, 22 + 0xffff);
    if (tail < 22) _fail();
    final end = _read(file, length - tail, tail);
    final data = ByteData.sublistView(end);
    var at = tail - 22;
    while (at >= 0 && data.getUint32(at, Endian.little) != 0x06054b50) {
      at--;
    }
    if (at < 0) _fail();
    var count = data.getUint16(at + 10, Endian.little);
    var size = data.getUint32(at + 12, Endian.little);
    var start = data.getUint32(at + 16, Endian.little);
    // A large archive keeps the true numbers in a second record.
    final endAt = length - tail + at;
    if ((count == 0xffff || size == 0xffffffff || start == 0xffffffff) &&
        endAt >= 20) {
      final locator = ByteData.sublistView(_read(file, endAt - 20, 20));
      if (locator.getUint32(0, Endian.little) == 0x07064b50) {
        final record = ByteData.sublistView(
          _read(file, locator.getUint64(8, Endian.little), 56),
        );
        if (record.getUint32(0, Endian.little) != 0x06064b50) _fail();
        count = record.getUint64(32, Endian.little);
        size = record.getUint64(40, Endian.little);
        start = record.getUint64(48, Endian.little);
      }
    }
    if (size > limits.directoryBytes) _fail(ArchiveProblem.tooLarge);
    final table = _read(file, start, size);
    final view = ByteData.sublistView(table);
    final items = <ArchiveItem>[];
    var offset = 0;
    var cut = false;
    for (var i = 0; i < count && offset + 46 <= table.length; i++) {
      if (view.getUint32(offset, Endian.little) != 0x02014b50) _fail();
      if (items.length >= limits.entries) {
        cut = true;
        break;
      }
      final flags = view.getUint16(offset + 8, Endian.little);
      final method = view.getUint16(offset + 10, Endian.little);
      final crc = view.getUint32(offset + 16, Endian.little);
      var packed = view.getUint32(offset + 20, Endian.little);
      var plain = view.getUint32(offset + 24, Endian.little);
      final nameLength = view.getUint16(offset + 28, Endian.little);
      final extraLength = view.getUint16(offset + 30, Endian.little);
      final commentLength = view.getUint16(offset + 32, Endian.little);
      final mode = view.getUint32(offset + 38, Endian.little) >> 16;
      var local = view.getUint32(offset + 42, Endian.little);
      final next = offset + 46 + nameLength + extraLength + commentLength;
      if (next > table.length) _fail();
      final name = _text(
        Uint8List.sublistView(table, offset + 46, offset + 46 + nameLength),
      );
      // The second record's sizes, in the order they were left out above.
      var extra = offset + 46 + nameLength;
      final extraEnd = extra + extraLength;
      while (extra + 4 <= extraEnd) {
        final id = view.getUint16(extra, Endian.little);
        final fieldLength = view.getUint16(extra + 2, Endian.little);
        var field = extra + 4;
        extra += 4 + fieldLength;
        if (id != 1 || extra > extraEnd) continue;
        int take() {
          if (field + 8 > extra) _fail();
          final value = view.getUint64(field, Endian.little);
          field += 8;
          return value;
        }

        if (plain == 0xffffffff) plain = take();
        if (packed == 0xffffffff) packed = take();
        if (local == 0xffffffff) local = take();
      }
      offset = next;
      final parts = _parts(name);
      if (parts.isEmpty) continue;
      final folder = name.endsWith('/') || name.endsWith(r'\');
      items.add(
        ArchiveItem(
          parts: parts,
          size: plain,
          packed: packed,
          method: method,
          crc: crc,
          offset: local,
          folder: folder,
          blocked: flags & 1 != 0
              ? ArchiveProblem.encrypted
              // A link holds only the place it points to.
              : mode & 0xf000 == 0xa000 || (method != 0 && method != 8)
              ? ArchiveProblem.unsupported
              : plain > limits.entryBytes
              ? ArchiveProblem.tooLarge
              : null,
        ),
      );
    }
    return ArchiveListing(
      kind: ArchiveKind.zip,
      items: items,
      path: path,
      cut: cut,
    );
  } finally {
    file.closeSync();
  }
}

// --- TAR ---------------------------------------------------------------

/// A number field: octal digits, or binary when the top bit is set.
int _number(Uint8List header, int start, int length) {
  if (header[start] & 0x80 != 0) {
    var value = header[start] & 0x7f;
    for (var i = start + 1; i < start + length; i++) {
      if (value > 1 << 45) _fail();
      value = value * 256 + header[i];
    }
    return value;
  }
  var value = 0;
  for (var i = start; i < start + length; i++) {
    final byte = header[i];
    if (byte == 0 || byte == 0x20) {
      if (value > 0) break;
      continue;
    }
    if (byte < 0x30 || byte > 0x37) _fail();
    value = value * 8 + byte - 0x30;
  }
  return value;
}

/// Whether a header's own sum holds, which tells a TAR from other files.
bool _checks(Uint8List header) {
  var sum = 0;
  for (var i = 0; i < 512; i++) {
    sum += i >= 148 && i < 156 ? 0x20 : header[i];
  }
  try {
    return _number(header, 148, 8) == sum;
  } on ArchiveProblemException {
    return false;
  }
}

bool _isTar(String path) {
  final file = File(path).openSync();
  try {
    if (file.lengthSync() < 512) return false;
    return _checks(file.readSync(512));
  } finally {
    file.closeSync();
  }
}

String _field(Uint8List header, int start, int length) {
  var end = start;
  while (end < start + length && header[end] != 0) {
    end++;
  }
  return _text(Uint8List.sublistView(header, start, end));
}

/// The `path` of a pax record, made of "length key=value" lines.
String? _paxPath(Uint8List data) {
  var at = 0;
  while (at < data.length) {
    final space = data.indexOf(0x20, at);
    if (space < 0) break;
    final length = int.tryParse(latin1.decode(data.sublist(at, space)));
    if (length == null || length <= space - at || at + length > data.length) {
      break;
    }
    final record = _text(data.sublist(space + 1, at + length - 1));
    if (record.startsWith('path=')) return record.substring(5);
    at += length;
  }
  return null;
}

ArchiveListing _listTar(String path, ArchiveKind kind, ArchiveLimits limits) {
  final file = File(path).openSync();
  try {
    final length = file.lengthSync();
    final items = <ArchiveItem>[];
    var offset = 0;
    var cut = false;
    String? longName;
    var first = true;
    var headers = 0;
    while (offset + 512 <= length) {
      final header = _read(file, offset, 512);
      if (header.every((byte) => byte == 0)) break;
      if (!_checks(header)) _fail();
      first = false;
      // Records that only name others are bounded too.
      if (++headers > limits.entries * 3) {
        cut = true;
        break;
      }
      final size = _number(header, 124, 12);
      final data = offset + 512;
      if (size < 0 || data + size > length) _fail();
      offset = data + (size + 511) ~/ 512 * 512;
      final type = header[156];
      // 'L' and 'x' carry the next entry's long name.
      if (type == 0x4c || type == 0x78) {
        if (size > 64 * 1024) _fail();
        final bytes = _read(file, data, size);
        if (type == 0x4c) {
          var end = bytes.indexOf(0);
          if (end < 0) end = bytes.length;
          longName = _text(bytes.sublist(0, end));
        } else {
          longName = _paxPath(bytes) ?? longName;
        }
        continue;
      }
      if (type == 0x67 || type == 0x4b) continue;
      var name = longName;
      longName = null;
      if (name == null) {
        name = _field(header, 0, 100);
        final prefix = _field(header, 257, 5) == 'ustar'
            ? _field(header, 345, 155)
            : '';
        if (prefix.isNotEmpty) name = '$prefix/$name';
      }
      final parts = _parts(name);
      if (parts.isEmpty) continue;
      if (items.length >= limits.entries) {
        cut = true;
        break;
      }
      final folder = type == 0x35 || name.endsWith('/');
      final plain = type == 0 || type == 0x30 || type == 0x37;
      items.add(
        ArchiveItem(
          parts: parts,
          size: plain ? size : 0,
          packed: plain ? size : 0,
          offset: data,
          folder: folder,
          blocked: !plain && !folder
              ? ArchiveProblem.unsupported
              : plain && size > limits.entryBytes
              ? ArchiveProblem.tooLarge
              : null,
        ),
      );
    }
    if (first && length > 0 && items.isEmpty && offset == 0) {
      // Nothing but zeros is an empty archive; anything shorter is not one.
      if (length < 512) _fail();
    }
    return ArchiveListing(kind: kind, items: items, path: path, cut: cut);
  } finally {
    file.closeSync();
  }
}

// --- 7z and RAR --------------------------------------------------------

T _sevenZ<T>(
  String path,
  ArchiveLimits limits,
  T Function(SevenZArchive archive) action,
) => _copied(
  path,
  (file) => action(
    SevenZArchive.open(
      file,
      limits: SevenZLimits(folderBytes: limits.entryBytes),
    ),
  ),
);

T _rar<T>(
  String path,
  ArchiveLimits limits,
  T Function(RarArchive archive) action,
) => _copied(
  path,
  (file) => action(RarArchive.open(file, limit: limits.entryBytes)),
);

/// Runs [action] on the file at [path] with the copied readers, giving their
/// errors PORTA's names.
T _copied<T>(String path, T Function(RandomAccessFile file) action) {
  final file = File(path).openSync();
  try {
    return action(file);
  } on UnreadableException catch (error) {
    _fail(_problemOf(error.problem));
  } on ArchiveProblemException {
    rethrow;
  } on Object {
    // Copied code: whatever else a damaged file trips in it.
    _fail();
  } finally {
    file.closeSync();
  }
}

ArchiveProblem _problemOf(UnreadableProblem problem) => switch (problem) {
  UnreadableProblem.damaged => ArchiveProblem.damaged,
  UnreadableProblem.tooLarge => ArchiveProblem.tooLarge,
  UnreadableProblem.encrypted => ArchiveProblem.encrypted,
  UnreadableProblem.unsupported => ArchiveProblem.unsupported,
};

ArchiveListing _listSevenZ(
  String path,
  SevenZArchive archive,
  ArchiveLimits limits,
) {
  final items = <ArchiveItem>[];
  var cut = false;
  for (var i = 0; i < archive.entries.length; i++) {
    final entry = archive.entries[i];
    final parts = _parts(entry.name);
    if (parts.isEmpty) continue;
    if (items.length >= limits.entries) {
      cut = true;
      break;
    }
    items.add(
      ArchiveItem(
        parts: parts,
        size: entry.size,
        // Its place in the archive's own list.
        offset: i,
        folder: entry.folder,
        blocked: switch (entry.blocked) {
          final problem? => _problemOf(problem),
          null when entry.size > limits.entryBytes => ArchiveProblem.tooLarge,
          null => null,
        },
      ),
    );
  }
  return ArchiveListing(
    kind: ArchiveKind.sevenZip,
    items: items,
    path: path,
    cut: cut,
  );
}

ArchiveListing _listRar(String path, RarArchive archive, ArchiveLimits limits) {
  final items = <ArchiveItem>[];
  var cut = false;
  for (var i = 0; i < archive.entries.length; i++) {
    final entry = archive.entries[i];
    final parts = _parts(entry.name);
    if (parts.isEmpty) continue;
    if (items.length >= limits.entries) {
      cut = true;
      break;
    }
    items.add(
      ArchiveItem(
        parts: parts,
        size: entry.size,
        offset: i,
        folder: entry.folder,
        blocked: switch (entry.blocked) {
          final problem? => _problemOf(problem),
          null => null,
        },
      ),
    );
  }
  return ArchiveListing(
    kind: ArchiveKind.rar,
    items: items,
    path: path,
    cut: cut,
  );
}

// --- unpacking ---------------------------------------------------------

/// Inflates the [length] bytes of deflate data where [source] stands into
/// [target], stopping as soon as more than [limit] comes out.
int _inflate(
  RandomAccessFile source,
  RandomAccessFile target,
  int length, {
  required int limit,
}) {
  final filter = RawZLibFilter.inflateFilter(raw: true);
  var left = length;
  var written = 0;

  void drain({bool end = false}) {
    while (true) {
      final out = filter.processed(flush: false, end: end);
      if (out == null) return;
      written += out.length;
      if (written > limit) _fail(ArchiveProblem.tooLarge);
      target.writeFromSync(out);
    }
  }

  while (left > 0) {
    final chunk = source.readSync(math.min(left, 16 * 1024));
    if (chunk.isEmpty) _fail();
    left -= chunk.length;
    filter.process(chunk, 0, chunk.length);
    drain();
  }
  drain(end: true);
  return written;
}

/// Writes what it is given to a file, up to a limit.
class _LimitedFile implements Sink<List<int>> {
  _LimitedFile(this.file, this.limit);

  final RandomAccessFile file;
  final int limit;
  int written = 0;

  @override
  void add(List<int> data) {
    written += data.length;
    if (written > limit) _fail(ArchiveProblem.tooLarge);
    file.writeFromSync(data);
  }

  @override
  void close() {}
}

/// Unpacks a GZIP file of one or more parts. Dart's decoder says nothing of a
/// file that was cut short, so the last part's own sum and size are checked.
void _gunzip(String from, String to, int limit) {
  final source = File(from).openSync();
  final target = File(to).openSync(mode: FileMode.write);
  final output = _LimitedFile(target, limit);
  try {
    // `gzip` reads every part; a plain ZLibDecoder stops after the first.
    final decoder = gzip.decoder.startChunkedConversion(output);
    while (true) {
      final chunk = source.readSync(16 * 1024);
      if (chunk.isEmpty) break;
      decoder.add(chunk);
    }
    decoder.close();
    if (source.lengthSync() < 18) _fail();
    final trailer = ByteData.sublistView(
      _read(source, source.lengthSync() - 8, 8),
    );
    final size = trailer.getUint32(4, Endian.little);
    if (size > output.written) _fail();
    target.flushSync();
    if (_crcOf(to, from: output.written - size) !=
        trailer.getUint32(0, Endian.little)) {
      _fail();
    }
  } finally {
    source.closeSync();
    target.closeSync();
  }
}

void _decompress(String from, String to, ArchiveKind kind, int limit) {
  switch (kind) {
    case ArchiveKind.gzip:
      _gunzip(from, to, limit);
    case ArchiveKind.bzip2 || ArchiveKind.xz:
      final input = InputFileStream(from);
      final output = OutputFileStream(to);
      try {
        final done = kind == ArchiveKind.xz
            ? XZDecoder(
                maxDictionarySize: 64 * 1024 * 1024,
              ).decodeStream(input, output, verify: true, maxOutputSize: limit)
            : BZip2Decoder().decodeStream(
                input,
                output,
                verify: true,
                maxOutputSize: limit,
              );
        if (!done) _fail();
      } finally {
        input.closeSync();
        output.closeSync();
      }
    case ArchiveKind.zip ||
        ArchiveKind.tar ||
        ArchiveKind.sevenZip ||
        ArchiveKind.rar:
      _fail();
  }
}

/// Writes one entry of [listing] to [target].
void extractEntry(
  ArchiveListing listing,
  ArchiveItem item,
  String target, {
  ArchiveLimits limits = const ArchiveLimits(),
}) {
  if (item.blocked case final problem?) _fail(problem);
  if (item.folder) _fail(ArchiveProblem.unsupported);
  if (listing.kind case ArchiveKind.sevenZip || ArchiveKind.rar) {
    // Read and checked whole before anything is written.
    final content = listing.kind == ArchiveKind.sevenZip
        ? _sevenZ(
            listing.path,
            limits,
            (archive) => archive.read(archive.entries[item.offset]),
          )
        : _rar(
            listing.path,
            limits,
            (archive) => archive.read(archive.entries[item.offset]),
          );
    File(target).writeAsBytesSync(content);
    return;
  }
  RandomAccessFile? source;
  RandomAccessFile? out;
  var complete = false;
  try {
    source = File(listing.path).openSync();
    out = File(target).openSync(mode: FileMode.write);
    var start = item.offset;
    final zip = listing.kind == ArchiveKind.zip;
    if (zip) {
      final header = ByteData.sublistView(_read(source, item.offset, 30));
      if (header.getUint32(0, Endian.little) != 0x04034b50) _fail();
      start +=
          30 +
          header.getUint16(26, Endian.little) +
          header.getUint16(28, Endian.little);
    }
    if (start + item.packed > source.lengthSync()) _fail();
    source.setPositionSync(start);
    if (zip && item.method == 8) {
      final written = _inflate(
        source,
        out,
        item.packed,
        limit: math.min(item.size, limits.entryBytes),
      );
      if (written != item.size) _fail();
    } else {
      if (item.packed > limits.entryBytes) _fail(ArchiveProblem.tooLarge);
      var left = item.packed;
      while (left > 0) {
        final chunk = source.readSync(math.min(left, 256 * 1024));
        if (chunk.isEmpty) _fail();
        left -= chunk.length;
        out.writeFromSync(chunk);
      }
    }
    if (zip) {
      out.closeSync();
      out = null;
      if (_crcOf(target) != item.crc) _fail();
    }
    complete = true;
  } on ArchiveProblemException {
    rethrow;
  } on Object {
    _fail();
  } finally {
    source?.closeSync();
    out?.closeSync();
    if (!complete) {
      final partial = File(target);
      if (partial.existsSync()) partial.deleteSync();
    }
  }
}

int _crcOf(String path, {int from = 0}) {
  final file = File(path).openSync();
  try {
    file.setPositionSync(from);
    var crc = 0;
    while (true) {
      final chunk = file.readSync(256 * 1024);
      if (chunk.isEmpty) return crc;
      crc = getCrc32(chunk, crc);
    }
  } finally {
    file.closeSync();
  }
}
