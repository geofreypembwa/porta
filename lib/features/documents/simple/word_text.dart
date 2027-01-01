/// The words of a Word 6 to 2003 document. Layout, pictures, headers,
/// footers, notes and comments are left out, and macros are never read.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'compound_file.dart';

const _maxCharacters = 4 * 1024 * 1024;

String wordText(Uint8List bytes) => readSimple(() => _wordText(bytes));

String _wordText(Uint8List bytes) {
  final file = CompoundFile.parse(bytes);
  final main = file.stream('WordDocument') ?? failSimple();
  if (main.length < 34) failSimple();
  final data = ByteData.sublistView(main);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);

  final ident = u16(0);
  if (ident != 0xa5ec && ident != 0xa5dc) failSimple();
  final flags = u16(10);
  if (flags & 0x0100 != 0) failSimple(SimpleViewProblem.protected);

  if (u16(2) < 0xc1) {
    // Word 6 and 95 keep the text in one run, unless saved "fast".
    if (flags & 0x0004 != 0) failSimple(SimpleViewProblem.tooOld);
    final from = u32(0x18);
    final to = u32(0x1c);
    if (from > to || to > main.length) failSimple();
    if (to - from > _maxCharacters) failSimple(SimpleViewProblem.tooLarge);
    return _clean([for (var i = from; i < to; i++) windows1252(main[i])]);
  }

  final table =
      file.stream(flags & 0x0200 != 0 ? '1Table' : '0Table') ?? failSimple();
  // The header has three lists, each led by how many items it holds.
  final longs = 34 + u16(32) * 2 + 2;
  final count = u16(longs - 2);
  final pairs = longs + count * 4 + 2;
  if (count < 4 || u16(pairs - 2) < 34) failSimple();
  final length = u32(longs + 12);
  final clxAt = u32(pairs + 33 * 8);
  final clxLength = u32(pairs + 33 * 8 + 4);
  if (clxAt + clxLength > table.length) failSimple();

  final clx = ByteData.sublistView(table, clxAt, clxAt + clxLength);
  var at = 0;
  while (at + 3 <= clxLength && clx.getUint8(at) == 1) {
    at += 3 + clx.getUint16(at + 1, Endian.little);
  }
  if (at + 5 > clxLength || clx.getUint8(at) != 2) failSimple();
  final plcLength = clx.getUint32(at + 1, Endian.little);
  final plc = at + 5;
  if (plcLength < 4 || plc + plcLength > clxLength) failSimple();
  final pieces = (plcLength - 4) ~/ 12;
  final descriptors = plc + (pieces + 1) * 4;

  final codes = <int>[];
  var reached = 0;
  for (var i = 0; i < pieces && reached < length; i++) {
    final start = clx.getUint32(plc + i * 4, Endian.little);
    final end = clx.getUint32(plc + i * 4 + 4, Endian.little);
    if (start != reached || end < start) failSimple();
    final run = math.min(end, length) - start;
    reached = end;
    if (codes.length + run > _maxCharacters) {
      failSimple(SimpleViewProblem.tooLarge);
    }
    final place = clx.getUint32(descriptors + i * 8 + 2, Endian.little);
    final narrow = place & 0x40000000 != 0;
    final offset = (place & 0x3fffffff) ~/ (narrow ? 2 : 1);
    if (offset + run * (narrow ? 1 : 2) > main.length) failSimple();
    for (var c = 0; c < run; c++) {
      codes.add(narrow ? windows1252(main[offset + c]) : u16(offset + c * 2));
    }
  }
  return _clean(codes);
}

/// Turns Word's control characters into lines and tabs, and drops the
/// instructions of fields, keeping what they showed.
String _clean(List<int> codes) {
  final out = <int>[];
  // For each open field, whether its instructions are still being read.
  final fields = <bool>[];
  var instructions = 0;
  var cell = false;
  for (final code in codes) {
    if (code == 0x13) {
      fields.add(true);
      instructions++;
    } else if (code == 0x14) {
      if (fields.isNotEmpty && fields.last) {
        fields.last = false;
        instructions--;
      }
    } else if (code == 0x15) {
      if (fields.isNotEmpty && fields.removeLast()) instructions--;
    } else if (instructions == 0) {
      if (code == 0x07) {
        // One mark ends a cell; a second ends the row.
        if (cell) {
          out.last = 0x0a;
          cell = false;
        } else {
          out.add(0x09);
          cell = true;
        }
        continue;
      }
      cell = false;
      switch (code) {
        case 0x0d || 0x0b || 0x0e:
          out.add(0x0a);
        case 0x0c:
          out
            ..add(0x0a)
            ..add(0x0a);
        case 0x1e:
          out.add(0x2d);
        case 0x09:
          out.add(code);
        case >= 0x20:
          out.add(code);
      }
    }
  }
  return String.fromCharCodes(out).trimRight();
}
