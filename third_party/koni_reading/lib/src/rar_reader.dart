// Adapted by PORTA from koni_rar 0.9.0, lib/src/rar5_container.dart,
// rar4_container.dart and rar_reader.dart (MIT, see ../../LICENSE). What
// changed is listed in ../../PORTA_CHANGES.md.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'byte_reader.dart';
import 'crc32.dart';
import 'errors.dart';
import 'rar4_decoder.dart';
import 'rar5_decoder.dart';

const int _maxEntries = 100000;
const int _maxBlocks = 300000;
const int _maxRar5Header = 2 * 1024 * 1024;
const int _maxName = 4096;

class RarEntry {
  RarEntry._({
    required this.name,
    required this.size,
    required this.folder,
    required this.rar4,
    required this.method,
    required this.solid,
    required this.offset,
    required this.packed,
    required this.crc,
    this.blocked,
  });

  /// As stored. Never to be used as a path.
  final String name;
  final int size;
  final bool folder;

  /// Why its content cannot be read, when it cannot.
  UnreadableProblem? blocked;

  final bool rar4;
  final int method;
  final bool solid;
  final int offset;
  final int packed;
  final int? crc;
}

/// The table of contents of a RAR4 or RAR5 file, and its files on request.
class RarArchive {
  RarArchive._(this._file, this.entries, this._limit);

  final RandomAccessFile _file;
  final List<RarEntry> entries;
  final int _limit;

  /// Reads the table of contents of [file], which stays open for [read].
  /// [limit] is the most held in memory: one file, or a solid run up to and
  /// with the file wanted.
  static RarArchive open(
    RandomAccessFile file, {
    int limit = 256 * 1024 * 1024,
  }) {
    final length = file.lengthSync();
    if (length < 8) throw InvalidHeaderException('too short');
    final mark = _bytes(file, 0, 8);
    const signature = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07];
    for (var i = 0; i < signature.length; i++) {
      if (mark[i] != signature[i]) {
        throw InvalidHeaderException('no signature');
      }
    }
    final entries = switch ((mark[6], mark[7])) {
      (0x00, _) => _rar4(file, length),
      (0x01, 0x00) => _rar5(file, length),
      _ => throw UnsupportedFeatureException('a newer RAR format'),
    };
    _judge(entries, limit);
    return RarArchive._(file, entries, limit);
  }

  /// Marks what cannot be read: too large, or behind something in its solid
  /// run that cannot be.
  static void _judge(List<RarEntry> entries, int limit) {
    var run = 0;
    var broken = false;
    for (final entry in entries) {
      if (entry.folder) continue;
      if (!entry.solid) {
        run = 0;
        broken = false;
      }
      run += entry.size;
      if (entry.solid && broken) {
        entry.blocked ??= UnreadableProblem.unsupported;
      }
      if (entry.size > limit || entry.solid && run > limit) {
        entry.blocked ??= UnreadableProblem.tooLarge;
      }
      broken = broken || entry.blocked != null;
    }
  }

  /// The content of [entry], with its checksum tested.
  Uint8List read(RarEntry entry) {
    if (entry.blocked case final problem?) {
      throw UnreadableException(problem, 'blocked entry');
    }
    final index = entries.indexOf(entry);
    if (index < 0) throw InvalidHeaderException('not an entry of this file');
    // A solid file needs those before it, back to the run's first.
    var start = index;
    while (start > 0 && (entries[start].solid || entries[start].folder)) {
      start--;
    }
    final run = [
      for (var i = start; i <= index; i++)
        if (!entries[i].folder) entries[i],
    ];
    var total = 0;
    for (final member in run) {
      total += member.size;
      if (total > _limit) {
        throw UnreadableException(UnreadableProblem.tooLarge, 'solid run');
      }
    }
    var window = 0x20000;
    while (window < total) {
      window <<= 1;
    }

    try {
      final output = Uint8List(window);
      final rar5 = Rar5Decoder(output);
      final rar4 = Rar4Decoder(output);
      var at = 0;
      for (final member in run) {
        if (member.packed > 2 * _limit) {
          throw UnreadableException(UnreadableProblem.tooLarge, 'packed');
        }
        final packed = _bytes(_file, member.offset, member.packed);
        if (member.method == 0) {
          if (packed.length != member.size) {
            throw InvalidHeaderException('stored sizes differ');
          }
          output.setRange(at, at + member.size, packed);
        } else if (member.rar4) {
          rar4.writePtr = at;
          rar4.decompressFile(
            packed,
            member.size,
            parseTable: !member.solid || !rar4.hasTables,
          );
        } else {
          rar5.writePtr = at;
          rar5.beginFileFilters();
          rar5.decompressFile(packed, member.size);
        }
        at += member.size;
      }
      final content = Uint8List.sublistView(output, at - entry.size, at);
      if (entry.crc != null && crc32(content) != entry.crc) {
        throw InvalidHeaderException('file checksum');
      }
      return content;
    } on FormatException catch (error) {
      throw InvalidHeaderException('bad compressed data: ${error.message}');
    }
  }
}

Uint8List _bytes(RandomAccessFile file, int offset, int length) {
  file.setPositionSync(offset);
  final bytes = file.readSync(length);
  if (bytes.length != length) throw UnexpectedEofException('file cut short');
  return bytes;
}

void _add(List<RarEntry> entries, RarEntry entry) {
  if (entries.length >= _maxEntries) {
    throw UnreadableException(UnreadableProblem.tooLarge, 'too many entries');
  }
  entries.add(entry);
}

/// RAR5's number: seven bits a byte, the high bit saying more follow.
int _varInt(ByteReader reader) {
  var value = 0;
  var scale = 1;
  for (var i = 0; i < 8; i++) {
    final byte = reader.readUint8();
    value += (byte & 0x7f) * scale;
    if (value > 0x1fffffffffffff) break;
    if (byte & 0x80 == 0) return value;
    scale *= 128;
  }
  throw InvalidHeaderException('a number too long');
}

List<RarEntry> _rar5(RandomAccessFile file, int length) {
  final entries = <RarEntry>[];
  var offset = 8;
  for (var block = 0; offset < length; block++) {
    if (block >= _maxBlocks) {
      throw UnreadableException(UnreadableProblem.tooLarge, 'too many blocks');
    }
    // CRC, then the header's size, then the header itself.
    final start = _bytes(
      file,
      offset,
      length - offset < 11 ? length - offset : 11,
    );
    final opening = ByteReader(start)..skip(4);
    final headerSize = _varInt(opening);
    if (headerSize == 0 || headerSize > _maxRar5Header) {
      throw InvalidHeaderException('header size');
    }
    final total = opening.position + headerSize;
    if (total > length - offset) {
      throw UnexpectedEofException('header past the end');
    }
    final bytes = _bytes(file, offset, total);
    final header = ByteReader(bytes)..position = opening.position;
    final type = _varInt(header);
    final flags = _varInt(header);
    final extraSize = flags & 0x01 != 0 ? _varInt(header) : 0;
    final dataSize = flags & 0x02 != 0 ? _varInt(header) : 0;
    final data = offset + total;
    if (dataSize > length - data) {
      throw UnexpectedEofException('data past the end');
    }
    offset = data + dataSize;

    if (type == 5) break; // end of archive
    if (type == 4) {
      // Every later header is encrypted.
      throw UnreadableException(UnreadableProblem.encrypted, 'headers');
    }
    if (type != 2) continue; // main header and service data

    final fileFlags = _varInt(header);
    final size = _varInt(header);
    final attributes = _varInt(header);
    if (fileFlags & 0x02 != 0) header.skip(4); // time
    final crc = fileFlags & 0x04 != 0 ? header.readUint32le() : null;
    final info = _varInt(header);
    final method = (info >> 7) & 7;
    final hostOs = _varInt(header);
    final nameLength = _varInt(header);
    if (nameLength > _maxName) throw InvalidHeaderException('a name too long');
    final name = utf8.decode(
      header.readBytes(nameLength),
      allowMalformed: true,
    );

    var encrypted = false;
    var link = false;
    if (extraSize > 0 && extraSize <= bytes.length - header.position) {
      final extra = ByteReader(
        Uint8List.sublistView(bytes, bytes.length - extraSize),
      );
      while (extra.remaining > 0) {
        final recordSize = _varInt(extra);
        final recordStart = extra.position;
        if (recordSize == 0 || recordSize > extra.length - recordStart) break;
        final record = _varInt(extra);
        if (record == 0x01) encrypted = true;
        if (record == 0x05) link = true;
        extra.position = recordStart + recordSize;
      }
    }
    final folder =
        fileFlags & 0x01 != 0 || hostOs == 0 && attributes & 0x10 != 0;
    _add(
      entries,
      RarEntry._(
        name: name,
        size: folder ? 0 : size,
        folder: folder,
        rar4: false,
        method: method,
        solid: info & 0x40 != 0,
        offset: data,
        packed: dataSize,
        crc: crc,
        blocked:
            encrypted
                ? UnreadableProblem.encrypted
                // Split over several files, of unknown size, a link, or packed
                // by the newer method of RAR 7.
                : flags & 0x18 != 0 ||
                    fileFlags & 0x08 != 0 ||
                    link ||
                    method > 5 ||
                    info & 0x3f != 0
                ? UnreadableProblem.unsupported
                : null,
      ),
    );
  }
  return entries;
}

List<RarEntry> _rar4(RandomAccessFile file, int length) {
  final entries = <RarEntry>[];
  var offset = 7;
  for (var block = 0; offset + 7 <= length; block++) {
    if (block >= _maxBlocks) {
      throw UnreadableException(UnreadableProblem.tooLarge, 'too many blocks');
    }
    final head = _bytes(file, offset, 7);
    final type = head[2];
    final flags = head[3] | head[4] << 8;
    final headerSize = head[5] | head[6] << 8;
    if (headerSize < 7 || headerSize > length - offset) {
      throw InvalidHeaderException('header size');
    }
    if (type == 0x7b) break; // end of archive
    final header = ByteReader(_bytes(file, offset, headerSize))..position = 7;

    if (type != 0x74) {
      // Another block, with data after it when a flag says so.
      if (type == 0x73 && flags & 0x0080 != 0) {
        throw UnreadableException(UnreadableProblem.encrypted, 'headers');
      }
      final added = flags & 0x8000 != 0 ? header.readUint32le() : 0;
      offset += headerSize + added;
      continue;
    }

    var packed = header.readUint32le();
    var size = header.readUint32le();
    final hostOs = header.readUint8();
    final crc = header.readUint32le();
    header.skip(4); // time
    final version = header.readUint8();
    final method = header.readUint8() - 0x30;
    final nameLength = header.readUint16le();
    final attributes = header.readUint32le();
    if (flags & 0x0100 != 0) {
      final packedHigh = header.readUint32le();
      final sizeHigh = header.readUint32le();
      if (packedHigh > 0xffff || sizeHigh > 0xffff) {
        throw InvalidHeaderException('impossible sizes');
      }
      packed += packedHigh * 0x100000000;
      size += sizeHigh * 0x100000000;
    }
    if (nameLength > _maxName) throw InvalidHeaderException('a name too long');
    var nameBytes = header.readBytes(nameLength);
    if (flags & 0x0200 != 0) {
      // A packed Unicode form may follow the plain name.
      final end = nameBytes.indexOf(0);
      if (end >= 0) nameBytes = Uint8List.sublistView(nameBytes, 0, end);
    }
    final data = offset + headerSize;
    if (packed > length - data) {
      throw UnexpectedEofException('data past the end');
    }
    offset = data + packed;

    final folder = flags & 0xe0 == 0xe0;
    final link = hostOs == 3 && attributes & 0xf000 == 0xa000;
    _add(
      entries,
      RarEntry._(
        name: utf8.decode(nameBytes, allowMalformed: true),
        size: folder ? 0 : size,
        folder: folder,
        rar4: true,
        method: method,
        solid: flags & 0x0010 != 0,
        offset: data,
        packed: packed,
        crc: crc,
        blocked:
            flags & 0x0004 != 0
                ? UnreadableProblem.encrypted
                // Split, a link, or packed by a version PORTA does not read.
                : flags & 0x0003 != 0 ||
                    link ||
                    method < 0 ||
                    method > 5 ||
                    method != 0 && version != 29 && version != 36
                ? UnreadableProblem.unsupported
                : null,
      ),
    );
  }
  return entries;
}
