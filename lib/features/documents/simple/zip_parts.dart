/// Single parts of a ZIP document, read with their sizes bounded.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart'
    show ArchiveException, InputMemoryStream, ZipDirectory, ZipFileHeader;
import 'package:xml/xml_events.dart';

import '../../../shared/decode_text.dart';
import 'compound_file.dart';

const _maxPartBytes = 64 * 1024 * 1024;
const _maxEntries = 20000;
const _maxDepth = 128;

class _Capped implements Sink<List<int>> {
  _Capped(this.limit);

  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > limit) {
      failSimple(SimpleViewProblem.tooLarge);
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

class ZipParts {
  ZipParts._(this._bytes, this._entries);

  final Uint8List _bytes;
  final Map<String, ZipFileHeader> _entries;

  static ZipParts parse(Uint8List bytes) {
    final entries = <String, ZipFileHeader>{};
    try {
      for (final header in ZipDirectory().headers(InputMemoryStream(bytes))) {
        if (entries.length >= _maxEntries) {
          failSimple(SimpleViewProblem.tooLarge);
        }
        entries[header.filename] = header;
      }
    } on ArchiveException {
      failSimple();
    } on FormatException {
      failSimple();
    }
    if (entries.isEmpty) failSimple();
    return ZipParts._(bytes, entries);
  }

  bool has(String name) => _entries.containsKey(name);

  /// The bytes of one part, or null if there is none by that name.
  Uint8List? read(String name) {
    final header = _entries[name];
    if (header == null) return null;
    if (header.generalPurposeBitFlag & 1 != 0) {
      failSimple(SimpleViewProblem.protected);
    }
    final at = header.localHeaderOffset;
    if (at < 0 || at + 30 > _bytes.length) failSimple();
    final local = ByteData.sublistView(_bytes, at, at + 30);
    if (local.getUint32(0, Endian.little) != 0x04034b50) failSimple();
    final start =
        at +
        30 +
        local.getUint16(26, Endian.little) +
        local.getUint16(28, Endian.little);
    final end = start + header.compressedSize;
    if (header.compressedSize < 0 || end > _bytes.length) failSimple();
    final packed = Uint8List.sublistView(_bytes, start, end);
    if (header.compressionMethod == 0) {
      if (packed.length > _maxPartBytes) {
        failSimple(SimpleViewProblem.tooLarge);
      }
      return packed;
    }
    if (header.compressionMethod != 8) failSimple();
    final out = _Capped(_maxPartBytes);
    try {
      final inflate = ZLibDecoder(raw: true).startChunkedConversion(out);
      // In small steps, so that a part that swells is stopped early.
      for (var i = 0; i < packed.length; i += 16 * 1024) {
        inflate.add(
          Uint8List.sublistView(
            packed,
            i,
            i + 16 * 1024 > packed.length ? packed.length : i + 16 * 1024,
          ),
        );
      }
      inflate.close();
    } on FormatException {
      failSimple();
    }
    return out.bytes.takeBytes();
  }

  /// The XML events of a part, which must be there.
  Iterable<XmlEvent> events(String name) sync* {
    final bytes = read(name) ?? failSimple();
    // XPS parts may be UTF-16.
    var text = decodeText(bytes).text;
    if (text.startsWith('﻿')) text = text.substring(1);
    var depth = 0;
    try {
      for (final event in parseEvents(text)) {
        // Where XML defines its own entities, which can swell without end.
        if (event is XmlDoctypeEvent) failSimple();
        if (event is XmlStartElementEvent && !event.isSelfClosing) {
          if (++depth > _maxDepth) failSimple();
        } else if (event is XmlEndElementEvent) {
          depth--;
        }
        yield event;
      }
    } on FormatException {
      failSimple();
    }
  }
}

/// Where [href] written in the part [from] leads, as a name in the book.
String resolvePart(String from, String href) {
  var path = href.split('#').first;
  try {
    path = Uri.decodeComponent(path);
  } on ArgumentError {
    // A name with a stray percent sign is taken as written.
  }
  // From the top if it says so, else from the folder of [from].
  final names = path.startsWith('/')
      ? <String>[]
      : (from.split('/')..removeLast());
  for (final name in path.split('/')) {
    if (name == '..') {
      if (names.isNotEmpty) names.removeLast();
    } else if (name.isNotEmpty && name != '.') {
      names.add(name);
    }
  }
  return names.join('/');
}

/// A name without its namespace prefix.
String localName(String name) => name.substring(name.indexOf(':') + 1);

/// The value of the attribute with this local name, or null.
String? attribute(XmlStartElementEvent event, String name) {
  for (final attribute in event.attributes) {
    if (localName(attribute.name) == name) return attribute.value;
  }
  return null;
}
