// Adapted by PORTA from koni_sevenz 0.9.0, lib/src/sevenz_reader.dart (MIT,
// see ../../LICENSE). What changed is listed in ../../PORTA_CHANGES.md.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'byte_reader.dart';
import 'crc32.dart';
import 'errors.dart';
import 'filters.dart';
import 'header.dart';
import 'lzma.dart';
import 'lzma2.dart';

const int _chunk = 64 * 1024;

/// No real data shrinks further than this, so a folder that claims to is not
/// given the memory it asks for.
const int _maxRatio = 20000;

class SevenZLimits {
  const SevenZLimits({
    this.headerBytes = 16 * 1024 * 1024,
    this.folderBytes = 256 * 1024 * 1024,
  });

  /// The largest table of contents, packed or not.
  final int headerBytes;

  /// The most one solid block may unpack to: it is held in memory.
  final int folderBytes;
}

class SevenZEntry {
  const SevenZEntry._({
    required this.name,
    required this.size,
    this.folder = false,
    this.blocked,
    this.crc,
    this.block = -1,
    this.offset = 0,
  });

  /// As stored. Never to be used as a path.
  final String name;
  final int size;
  final bool folder;

  /// Why its content cannot be read, when it cannot.
  final UnreadableProblem? blocked;
  final int? crc;

  /// The solid block holding it, and where in that block; -1 when empty.
  final int block;
  final int offset;
}

/// The table of contents of a 7z file, and its files on request.
class SevenZArchive {
  SevenZArchive._(this._file, this._limits, this._streams, this.entries);

  final RandomAccessFile _file;
  final SevenZLimits _limits;
  final SevenZStreamsInfo? _streams;
  final List<SevenZEntry> entries;

  /// Reads the table of contents of [file], which stays open for [read].
  static SevenZArchive open(
    RandomAccessFile file, {
    SevenZLimits limits = const SevenZLimits(),
  }) {
    final length = file.lengthSync();
    if (length < 32) throw InvalidHeaderException('too short');
    final start = _bytes(file, 0, 32);
    const magic = [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c];
    for (var i = 0; i < magic.length; i++) {
      if (start[i] != magic[i]) throw InvalidHeaderException('no signature');
    }
    final fields = ByteReader(Uint8List.sublistView(start, 8));
    final startCrc = fields.readUint32le();
    if (crc32(start, 12, 32) != startCrc) {
      throw InvalidHeaderException('start header checksum');
    }
    final offset = fields.readUint64le();
    final size = fields.readUint64le();
    final headerCrc = fields.readUint32le();
    if (size == 0) return SevenZArchive._(file, limits, null, const []);
    if (size > limits.headerBytes) {
      throw UnreadableException(UnreadableProblem.tooLarge, 'header');
    }
    if (offset > length - 32 || size > length - 32 - offset) {
      throw InvalidHeaderException('header outside the file');
    }
    var bytes = _bytes(file, 32 + offset, size);
    if (crc32(bytes) != headerCrc) {
      throw InvalidHeaderException('header checksum');
    }

    var header = ByteReader(bytes);
    var id = readSevenZipNumber(header);
    if (id == SevenZId.encodedHeader) {
      // The table of contents is itself compressed.
      final streams = SevenZStreamsInfo.read(header);
      if (streams.folders.length != 1) {
        throw InvalidHeaderException('a packed header of several blocks');
      }
      bytes = _decode(file, streams, 0, limits.headerBytes);
      header = ByteReader(bytes);
      id = readSevenZipNumber(header);
    }
    if (id != SevenZId.header) throw InvalidHeaderException('no header');

    SevenZStreamsInfo? streams;
    SevenZFileInfo? files;
    id = readSevenZipNumber(header);
    if (id == SevenZId.archiveProperties) {
      var type = readSevenZipNumber(header);
      while (type != SevenZId.end) {
        header.skip(readSevenZipNumber(header));
        type = readSevenZipNumber(header);
      }
      id = readSevenZipNumber(header);
    }
    if (id == SevenZId.additionalStreamsInfo) {
      throw UnsupportedFeatureException('additional streams');
    }
    if (id == SevenZId.mainStreamsInfo) {
      streams = SevenZStreamsInfo.read(header);
      id = readSevenZipNumber(header);
    }
    if (id == SevenZId.filesInfo) {
      files = SevenZFileInfo.read(header);
      id = readSevenZipNumber(header);
    }
    if (id != SevenZId.end) throw InvalidHeaderException('no end of header');

    return SevenZArchive._(file, limits, streams, _entries(streams, files));
  }

  static List<SevenZEntry> _entries(
    SevenZStreamsInfo? streams,
    SevenZFileInfo? files,
  ) {
    // Where each file with content lies: its block and the place in it.
    final places = <(int, int)>[];
    if (streams != null) {
      var stream = 0;
      for (var f = 0; f < streams.folders.length; f++) {
        var offset = 0;
        for (var i = 0; i < streams.numUnpackStreams[f]; i++) {
          places.add((f, offset));
          offset += streams.substreamSizes[stream++];
        }
      }
    }
    final problems = [
      if (streams != null)
        for (final folder in streams.folders) _problem(folder),
    ];

    final entries = <SevenZEntry>[];
    var stream = 0;
    var empty = 0;
    for (var i = 0; i < (files?.count ?? places.length); i++) {
      final name =
          files != null && i < files.names.length ? files.names[i] : 'file$i';
      final attributes =
          files != null && i < files.attributes.length
              ? files.attributes[i] ?? 0
              : 0;
      final link =
          attributes & 0x8000 != 0 && (attributes >> 16) & 0xf000 == 0xa000;
      if (files != null &&
          i < files.emptyStream.length &&
          files.emptyStream[i]) {
        final emptyFile =
            empty < files.emptyFile.length && files.emptyFile[empty];
        empty++;
        entries.add(
          SevenZEntry._(
            name: name,
            size: 0,
            folder: !emptyFile || attributes & 0x10 != 0,
          ),
        );
        continue;
      }
      if (streams == null || stream >= places.length) {
        throw InvalidHeaderException('a file without content');
      }
      final (block, offset) = places[stream];
      entries.add(
        SevenZEntry._(
          name: name,
          size: streams.substreamSizes[stream],
          crc: streams.substreamCrcs[stream],
          block: block,
          offset: offset,
          // A link holds only the place it points to.
          blocked: link ? UnreadableProblem.unsupported : problems[block],
        ),
      );
      stream++;
    }
    return entries;
  }

  /// The content of [entry], with its checksum tested.
  Uint8List read(SevenZEntry entry) {
    if (entry.blocked case final problem?) {
      throw UnreadableException(problem, 'blocked entry');
    }
    if (entry.block < 0) return Uint8List(0);
    final data = _decode(_file, _streams!, entry.block, _limits.folderBytes);
    final end = entry.offset + entry.size;
    if (entry.offset < 0 || end < entry.offset || end > data.length) {
      throw InvalidHeaderException('a file past the end of its block');
    }
    final content = Uint8List.sublistView(data, entry.offset, end);
    if (entry.crc != null && crc32(content) != entry.crc) {
      throw InvalidHeaderException('file checksum');
    }
    return content;
  }
}

const String _aes = '06f10701';
const Set<String> _known = {'00', '030101', '21', '040108', '03', '03030103'};

/// Why PORTA cannot unpack [folder], when it cannot.
UnreadableProblem? _problem(SevenZFolder folder) {
  if (folder.coders.any((coder) => coder.idHex == _aes)) {
    return UnreadableProblem.encrypted;
  }
  final simple =
      folder.packedIndices.length == 1 &&
      folder.coders.every(
        (coder) =>
            coder.numInStreams == 1 &&
            coder.numOutStreams == 1 &&
            _known.contains(coder.idHex),
      );
  return simple ? null : UnreadableProblem.unsupported;
}

Uint8List _bytes(RandomAccessFile file, int offset, int length) {
  file.setPositionSync(offset);
  final bytes = file.readSync(length);
  if (bytes.length != length) throw UnexpectedEofException('file cut short');
  return bytes;
}

/// Unpacks one solid block of at most [limit] bytes.
Uint8List _decode(
  RandomAccessFile file,
  SevenZStreamsInfo streams,
  int index,
  int limit,
) {
  final folder = streams.folders[index];
  if (_problem(folder) case final problem?) {
    throw UnreadableException(problem, 'block');
  }

  // Where the packed bytes are, never trusting a sum that could overflow.
  final length = file.lengthSync();
  var first = 0;
  for (var i = 0; i < index; i++) {
    first += streams.folders[i].packedIndices.length;
  }
  if (first >= streams.packSizes.length || streams.packPos > length) {
    throw InvalidHeaderException('no packed stream');
  }
  var offset = 32 + streams.packPos;
  for (var i = 0; i <= first; i++) {
    final size = streams.packSizes[i];
    if (size > length - offset) {
      throw UnexpectedEofException('packed stream past the end');
    }
    if (i < first) offset += size;
  }
  final packed = streams.packSizes[first];

  // The coders, from the packed bytes to the block's output.
  final chain = <SevenZCoder>[];
  var at = folder.packedIndices.single;
  while (true) {
    chain.add(folder.coders[at]);
    if (chain.length > folder.coders.length) {
      throw InvalidHeaderException('coders in a circle');
    }
    final next = folder.bindPairs.where((pair) => pair.$2 == at);
    if (next.isEmpty) break;
    at = next.first.$1;
  }
  if (chain.length != folder.coders.length ||
      folder.unpackSizes.length != folder.coders.length) {
    throw InvalidHeaderException('unused coders');
  }
  // Everything after the first coder keeps the size.
  final size = folder.unpackSizes[at];
  if (folder.unpackSizes.any((other) => other != size)) {
    throw InvalidHeaderException('filter sizes disagree');
  }
  if (size > limit)
    throw UnreadableException(UnreadableProblem.tooLarge, 'block');
  if (size > packed * _maxRatio + 1024 * 1024) {
    throw InvalidHeaderException('a block larger than its bytes can hold');
  }

  try {
    final output = _decompress(file, offset, packed, chain.first, size);
    for (final coder in chain.skip(1)) {
      switch (coder.idHex) {
        case '03':
          deltaDecode(output, coder.props.isEmpty ? 1 : coder.props[0] + 1);
        case '03030103' when coder.props.isEmpty:
          bcjX86Decode(output);
        default:
          throw UnsupportedFeatureException('filter');
      }
    }
    if (folder.crc != null && crc32(output) != folder.crc) {
      throw InvalidHeaderException('block checksum');
    }
    return output;
  } on FormatException catch (error) {
    throw InvalidHeaderException('bad compressed data: ${error.message}');
  }
}

Uint8List _decompress(
  RandomAccessFile file,
  int offset,
  int packed,
  SevenZCoder coder,
  int size,
) {
  final output = Uint8List(size);
  var left = packed;
  file.setPositionSync(offset);
  Uint8List next() {
    final chunk = file.readSync(math.min(left, _chunk));
    if (chunk.isEmpty) throw UnexpectedEofException('file cut short');
    left -= chunk.length;
    return chunk;
  }

  // Each decoder is fed until it has its output and no further: bytes offered
  // after that would pile up and be copied over and over.
  switch (coder.idHex) {
    case '00':
      if (packed != size) throw InvalidHeaderException('copy sizes');
      var written = 0;
      while (left > 0) {
        final chunk = next();
        output.setRange(written, written += chunk.length, chunk);
      }
    case '030101':
      final decoder = LzmaDecoder.sevenZip(props: coder.props, output: output);
      while (left > 0 && !decoder.isChunkComplete) {
        decoder.addInput(next());
      }
      if (!decoder.isChunkComplete) decoder.setInputComplete();
      if (!decoder.isChunkComplete) {
        throw InvalidHeaderException('LZMA data cut short');
      }
    case '21':
      final decoder = Lzma2Decoder(
        output: output,
        dictSizeProp: coder.props.isEmpty ? null : coder.props[0],
      );
      while (left > 0 && !decoder.isFinished) {
        decoder.addInput(next());
      }
      if (!decoder.isFinished || decoder.outputPosition < size) {
        throw InvalidHeaderException('LZMA2 data cut short');
      }
    case '040108':
      final filter = RawZLibFilter.inflateFilter(raw: true);
      var written = 0;
      void drain({bool end = false}) {
        while (true) {
          final out = filter.processed(flush: false, end: end);
          if (out == null) return;
          if (out.length > size - written) {
            throw InvalidHeaderException('deflate output too long');
          }
          output.setRange(written, written += out.length, out);
        }
      }

      while (left > 0) {
        final chunk = next();
        filter.process(chunk, 0, chunk.length);
        drain();
      }
      drain(end: true);
      if (written != size) throw InvalidHeaderException('deflate cut short');
    default:
      throw UnsupportedFeatureException('coder');
  }
  return output;
}
