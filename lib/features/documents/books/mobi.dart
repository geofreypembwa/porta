/// A MOBI or AZW3 book, and the older PalmDOC. A book locked with DRM is
/// refused; PORTA never removes it.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../formats/markdown.dart';
import '../simple/compound_file.dart';
import 'book.dart';
import 'html_blocks.dart';

const _maxText = 16 * 1024 * 1024;

bool isPalmBook(List<int> prefix) {
  if (prefix.length < 68) return false;
  final kind = String.fromCharCodes(prefix, 60, 68);
  return kind == 'BOOKMOBI' || kind == 'TEXtREAd';
}

/// Takes off what follows the words in a record: a byte or two shared with
/// the next one, and notes about them.
int _trimmed(Uint8List record, int flags) {
  var end = record.length;
  for (var bit = 15; bit > 0; bit--) {
    if (flags & (1 << bit) == 0) continue;
    // A size written backwards, seven bits to a byte.
    var size = 0;
    for (var i = math.max(0, end - 4); i < end; i++) {
      if (record[i] & 0x80 != 0) size = 0;
      size = size << 7 | record[i] & 0x7f;
    }
    end -= size;
    if (end < 0) failSimple();
  }
  if (flags & 1 != 0 && end > 0) end -= (record[end - 1] & 3) + 1;
  if (end < 0) failSimple();
  return end;
}

/// PalmDOC packing: plain bytes, runs of them, and copies of earlier ones.
void _unpack(Uint8List data, int end, List<int> out) {
  final start = out.length;
  var i = 0;
  while (i < end) {
    final byte = data[i++];
    if (byte >= 1 && byte <= 8) {
      for (var n = 0; n < byte && i < end; n++) {
        out.add(data[i++]);
      }
    } else if (byte < 0x80) {
      out.add(byte);
    } else if (byte >= 0xc0) {
      out
        ..add(0x20)
        ..add(byte ^ 0x80);
    } else {
      if (i >= end) failSimple();
      final pair = (byte << 8 | data[i++]) & 0x3fff;
      final distance = pair >> 3;
      if (distance == 0 || distance > out.length - start) failSimple();
      for (var n = (pair & 7) + 3; n > 0; n--) {
        out.add(out[out.length - distance]);
      }
    }
    // A record holds 4096 bytes of words; far more means a false one.
    if (out.length - start > 64 * 1024) failSimple();
  }
}

Book readMobi(Uint8List bytes) => readSimple(() {
  if (!isPalmBook(bytes)) failSimple();
  final data = ByteData.sublistView(bytes);
  final count = data.getUint16(76);
  if (count < 2 || 78 + count * 8 > bytes.length) failSimple();

  Uint8List record(int index) {
    if (index >= count) failSimple();
    final from = data.getUint32(78 + index * 8);
    final to = index + 1 < count
        ? data.getUint32(86 + index * 8)
        : bytes.length;
    if (from > to || to > bytes.length) failSimple();
    return Uint8List.sublistView(bytes, from, to);
  }

  final first = record(0);
  final head = ByteData.sublistView(first);
  final packing = head.getUint16(0);
  final textRecords = head.getUint16(8);
  if (head.getUint16(12) != 0) failSimple(SimpleViewProblem.protected);
  if (packing != 1 && packing != 2) failSimple(SimpleViewProblem.unsupported);

  final mobi =
      first.length >= 132 && String.fromCharCodes(first, 16, 20) == 'MOBI';
  var utf = false;
  var flags = 0;
  String? title;
  if (mobi) {
    final length = head.getUint32(20);
    utf = head.getUint32(28) == 65001;
    if (length >= 0xe4 && first.length >= 0xf4) flags = head.getUint16(0xf2);
    final at = head.getUint32(0x54);
    final size = head.getUint32(0x58);
    if (size > 0 && size < 1000 && at + size <= first.length) {
      title = utf8.decode(first.sublist(at, at + size), allowMalformed: true);
    }
  }

  final out = <int>[];
  for (var i = 1; i <= textRecords; i++) {
    final part = record(i);
    final end = _trimmed(part, flags);
    if (packing == 2) {
      _unpack(part, end, out);
    } else {
      out.addAll(Uint8List.sublistView(part, 0, end));
    }
    if (out.length > _maxText) failSimple(SimpleViewProblem.tooLarge);
  }
  final text = utf
      ? utf8.decode(out, allowMalformed: true)
      : String.fromCharCodes([for (final byte in out) windows1252(byte)]);

  final book = BookBuilder();
  if (!mobi) {
    // PalmDOC is plain text.
    book.add(title, [
      for (final line in const LineSplitter().convert(text))
        if (line.trim().isNotEmpty)
          Block(BlockKind.paragraph, runs: [Run(line.trim())]),
    ]);
  } else {
    // Chapters are parted by a mark of their own.
    for (final chapter in text.split(
      RegExp(r'<\s*mbp:pagebreak[^>]*>', caseSensitive: false),
    )) {
      if (chapter.length > 4 * 1024 * 1024) {
        failSimple(SimpleViewProblem.tooLarge);
      }
      book.add(null, htmlBlocks(chapter));
    }
  }
  return book.build(title: title);
});
