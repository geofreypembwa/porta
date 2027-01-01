/// A bounded reader of the compound file format (OLE2), which Word, Excel and
/// PowerPoint used before 2007. Only the streams at the top are read, so
/// embedded objects and macro storages are never opened.
library;

import 'dart:math' as math;
import 'dart:typed_data';

enum SimpleViewProblem {
  damaged('This file is damaged or incomplete.'),
  protected('This file is password-protected, so PORTA cannot show it.'),
  tooOld('This file is in a format too old for PORTA to read.'),
  unsupported('This file is packed in a way PORTA cannot read yet.'),
  tooLarge('This file holds more than PORTA can show safely.');

  const SimpleViewProblem(this.message);
  final String message;
}

class SimpleViewException implements Exception {
  const SimpleViewException(this.problem);
  final SimpleViewProblem problem;

  @override
  String toString() => 'SimpleViewException(${problem.name})';
}

Never failSimple([SimpleViewProblem problem = SimpleViewProblem.damaged]) =>
    throw SimpleViewException(problem);

/// Runs a reader, taking a number that points outside the file for damage.
T readSimple<T>(T Function() read) {
  try {
    return read();
  } on RangeError {
    failSimple();
  }
}

const _signature = [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1];
const _endOfChain = 0xfffffffe;

bool isCompoundFile(List<int> bytes) {
  if (bytes.length < _signature.length) return false;
  for (var i = 0; i < _signature.length; i++) {
    if (bytes[i] != _signature[i]) return false;
  }
  return true;
}

/// Windows-1252 where it differs from Latin-1, for bytes 0x80 to 0x9F.
const _windows1252 = [
  0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, //
  0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
  0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
  0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
];

int windows1252(int byte) =>
    byte >= 0x80 && byte < 0xa0 ? _windows1252[byte - 0x80] : byte;

class _Entry {
  const _Entry(this.start, this.size);
  final int start;
  final int size;
}

class CompoundFile {
  CompoundFile._(this._bytes, this._sectorSize);

  final Uint8List _bytes;
  final int _sectorSize;
  late final int _sectors =
      (_bytes.length + _sectorSize - 1) ~/ _sectorSize - 1;
  late final Uint32List _fat;
  late final Uint32List _miniFat;
  late final Uint8List _miniStream;
  late final int _miniCutoff;
  final _streams = <String, _Entry>{};

  static CompoundFile parse(Uint8List bytes) {
    if (bytes.length < 512 || !isCompoundFile(bytes)) failSimple();
    final header = ByteData.sublistView(bytes);
    final shift = header.getUint16(0x1e, Endian.little);
    if (shift != 9 && shift != 12) failSimple();
    if (header.getUint16(0x20, Endian.little) != 6) failSimple();
    return CompoundFile._(bytes, 1 << shift).._read(header);
  }

  /// The bytes of a stream at the top of the file, or null if there is none.
  Uint8List? stream(String name) {
    final entry = _streams[name];
    if (entry == null) return null;
    if (entry.size > _bytes.length) failSimple();
    if (entry.size >= _miniCutoff) {
      return _read64(_chain(entry.start, _fat, _sectors), entry.size);
    }
    const mini = 64;
    final out = Uint8List(entry.size);
    var at = 0;
    var sector = entry.start;
    while (at < entry.size) {
      if (sector >= _miniFat.length) failSimple();
      final from = sector * mini;
      final count = math.min(mini, entry.size - at);
      if (from + count > _miniStream.length) failSimple();
      out.setRange(at, at + count, _miniStream, from);
      at += count;
      sector = _miniFat[sector];
    }
    return out;
  }

  Uint8List _sector(int index) {
    if (index >= _sectors) failSimple();
    final from = (index + 1) * _sectorSize;
    return Uint8List.sublistView(
      _bytes,
      from,
      math.min(from + _sectorSize, _bytes.length),
    );
  }

  /// The sectors a chain links, refusing one that runs in a circle.
  List<int> _chain(int start, Uint32List table, int limit) {
    final sectors = <int>[];
    var sector = start;
    while (sector != _endOfChain) {
      if (sector >= table.length || sectors.length >= limit) failSimple();
      sectors.add(sector);
      sector = table[sector];
    }
    return sectors;
  }

  /// [size] bytes of the [sectors], joined.
  Uint8List _read64(List<int> sectors, int size) {
    if (size > sectors.length * _sectorSize) failSimple();
    final out = Uint8List(size);
    var at = 0;
    for (final index in sectors) {
      if (at >= size) break;
      final sector = _sector(index);
      final count = math.min(sector.length, size - at);
      out.setRange(at, at + count, sector);
      at += count;
      if (sector.length < _sectorSize) break;
    }
    if (at < size) failSimple();
    return out;
  }

  Uint32List _table(List<int> sectors) {
    final bytes = _read64(sectors, sectors.length * _sectorSize);
    final data = ByteData.sublistView(bytes);
    return Uint32List.fromList([
      for (var i = 0; i + 4 <= bytes.length; i += 4)
        data.getUint32(i, Endian.little),
    ]);
  }

  void _read(ByteData header) {
    int at(int offset) => header.getUint32(offset, Endian.little);

    // Where the allocation table lies: 109 places in the header, and more in
    // sectors of their own.
    final count = at(0x2c);
    if (count > _sectors) failSimple();
    final places = <int>[
      for (var i = 0; i < 109 && i < count; i++) at(0x4c + i * 4),
    ];
    var next = at(0x44);
    for (var seen = 0; places.length < count; seen++) {
      if (seen >= _sectors) failSimple();
      final sector = _sector(next);
      if (sector.length < _sectorSize) failSimple();
      final data = ByteData.sublistView(sector);
      for (var i = 0; i < _sectorSize - 4 && places.length < count; i += 4) {
        places.add(data.getUint32(i, Endian.little));
      }
      next = data.getUint32(_sectorSize - 4, Endian.little);
    }
    // A table sector listed twice would let a small file claim a huge table.
    if (places.toSet().length != places.length) failSimple();
    _fat = _table(places);

    final directory = _chain(at(0x30), _fat, _sectors);
    final entries = _read64(directory, directory.length * _sectorSize);
    final data = ByteData.sublistView(entries);
    final total = entries.length ~/ 128;
    if (total == 0) failSimple();

    _Entry entry(int index) => _Entry(
      data.getUint32(index * 128 + 0x74, Endian.little),
      data.getUint32(index * 128 + 0x78, Endian.little),
    );

    // The entries at the top form a tree below the first one.
    final pending = [data.getUint32(0x4c, Endian.little)];
    final seen = <int>{};
    while (pending.isNotEmpty) {
      final index = pending.removeLast();
      if (index >= total || !seen.add(index)) continue;
      final offset = index * 128;
      final length = math.min(data.getUint16(offset + 0x40, Endian.little), 64);
      if (data.getUint8(offset + 0x42) == 2) {
        final name = String.fromCharCodes([
          for (var i = 0; i + 2 < length; i += 2)
            data.getUint16(offset + i, Endian.little),
        ]);
        _streams[name] = entry(index);
      }
      pending
        ..add(data.getUint32(offset + 0x44, Endian.little))
        ..add(data.getUint32(offset + 0x48, Endian.little));
    }

    _miniCutoff = at(0x38);
    _miniFat = _table(_chain(at(0x3c), _fat, _sectors));
    final root = entry(0);
    if (root.size > _bytes.length) failSimple();
    _miniStream = root.size == 0
        ? Uint8List(0)
        : _read64(_chain(root.start, _fat, _sectors), root.size);
  }
}
