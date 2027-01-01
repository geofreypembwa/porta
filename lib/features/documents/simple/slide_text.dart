/// The words on the slides of a PowerPoint 97 to 2003 presentation, slide by
/// slide. Drawings, pictures and notes are left out, and macros are never read.
library;

import 'dart:typed_data';

import 'compound_file.dart';

const _maxCharacters = 4 * 1024 * 1024;
const _maxDepth = 32;
const _maxSlides = 5000;
// Looking at records, however often a file points back at them.
const _maxRecords = 2000000;

const _document = 0x03e8;
const _slide = 0x03ee;
const _slidePersist = 0x03f3;
const _outlineRef = 0x0f9e;
const _textChars = 0x0fa0;
const _textBytes = 0x0fa8;
const _slideList = 0x0ff0;
const _userEdit = 0x0ff5;
const _persistDirectory = 0x1772;
const _textbox = 0xf00d;

class _Record {
  const _Record(this.type, this.version, this.instance, this.start, this.end);

  final int type;
  final int version;
  final int instance;

  /// Where its contents begin and end.
  final int start;
  final int end;

  bool get container => version == 0xf;
}

String slideText(Uint8List bytes) => readSimple(() => _slideText(bytes));

String _slideText(Uint8List bytes) {
  final file = CompoundFile.parse(bytes);
  final stream = file.stream('PowerPoint Document') ?? failSimple();
  final user = file.stream('Current User') ?? failSimple();
  if (user.length < 20) failSimple();
  final data = ByteData.sublistView(stream);
  int u32(int at) => data.getUint32(at, Endian.little);

  _Record record(int at, int end) {
    if (at < 0 || at + 8 > end) failSimple();
    final head = data.getUint16(at, Endian.little);
    final length = u32(at + 4);
    if (at + 8 + length > end) failSimple();
    return _Record(
      data.getUint16(at + 2, Endian.little),
      head & 0xf,
      head >> 4,
      at + 8,
      at + 8 + length,
    );
  }

  var visited = 0;
  Iterable<_Record> children(_Record parent) sync* {
    for (var at = parent.start; at < parent.end;) {
      if (++visited > _maxRecords) failSimple(SimpleViewProblem.tooLarge);
      final child = record(at, parent.end);
      yield child;
      at = child.end;
    }
  }

  final current = ByteData.sublistView(user);
  if (current.getUint32(12, Endian.little) == 0xf3d1c4df) {
    failSimple(SimpleViewProblem.protected);
  }

  // Each save adds a list of where things are; the newest comes first.
  final places = <int, int>{};
  int? document;
  final seen = <int>{};
  var edit = current.getUint32(16, Endian.little);
  while (edit != 0 && seen.add(edit)) {
    final atom = record(edit, stream.length);
    if (atom.type != _userEdit || atom.end - atom.start < 20) failSimple();
    if (atom.end - atom.start >= 32 && u32(atom.start + 28) != 0) {
      failSimple(SimpleViewProblem.protected);
    }
    document ??= u32(atom.start + 16);
    final directory = record(u32(atom.start + 12), stream.length);
    if (directory.type != _persistDirectory) failSimple();
    for (var at = directory.start; at + 4 <= directory.end;) {
      final head = u32(at);
      var id = head & 0xfffff;
      var count = head >> 20;
      at += 4;
      while (count-- > 0 && at + 4 <= directory.end) {
        places.putIfAbsent(id++, () => u32(at));
        at += 4;
      }
    }
    edit = u32(atom.start + 8);
  }

  _Record placed(int? id, int type) {
    final at = places[id];
    if (at == null) failSimple();
    final found = record(at, stream.length);
    if (found.type != type) failSimple();
    return found;
  }

  var total = 0;
  String text(_Record atom) {
    final length = atom.end - atom.start;
    total += length;
    if (total > _maxCharacters) failSimple(SimpleViewProblem.tooLarge);
    final codes = atom.type == _textBytes
        ? stream.sublist(atom.start, atom.end)
        : [
            for (var at = atom.start; at + 2 <= atom.end; at += 2)
              data.getUint16(at, Endian.little),
          ];
    return String.fromCharCodes([
      for (final code in codes)
        if (code == 0x0d || code == 0x0b) 0x0a else code,
    ]).trim();
  }

  // The list of slides, in their order, with the words of their outline.
  final slides = <(int, List<String>)>[];
  for (final list in children(placed(document, _document))) {
    if (list.type != _slideList || list.instance != 0) continue;
    for (final atom in children(list)) {
      if (atom.type == _slidePersist && atom.end - atom.start >= 4) {
        if (slides.length >= _maxSlides) failSimple(SimpleViewProblem.tooLarge);
        slides.add((u32(atom.start), []));
      } else if (slides.isNotEmpty &&
          (atom.type == _textChars || atom.type == _textBytes)) {
        slides.last.$2.add(text(atom));
      }
    }
  }

  final out = StringBuffer();
  for (var i = 0; i < slides.length; i++) {
    final (id, outline) = slides[i];
    final words = <String>[];
    final used = <int>{};
    void walk(_Record parent, int depth) {
      if (depth > _maxDepth) failSimple();
      for (final child in children(parent)) {
        if (child.type == _textbox) {
          for (final atom in children(child)) {
            if (atom.type == _textChars || atom.type == _textBytes) {
              words.add(text(atom));
            } else if (atom.type == _outlineRef && atom.end - atom.start >= 4) {
              final index = u32(atom.start);
              if (index < outline.length && used.add(index)) {
                words.add(outline[index]);
              }
            }
          }
        } else if (child.container) {
          walk(child, depth + 1);
        }
      }
    }

    walk(placed(id, _slide), 0);
    final shown = words.toSet();
    for (var index = 0; index < outline.length; index++) {
      if (!used.contains(index) && shown.add(outline[index])) {
        words.add(outline[index]);
      }
    }
    out.writeln('Slide ${i + 1}');
    for (final line in words) {
      if (line.isNotEmpty) out.writeln(line);
    }
    out.writeln();
  }
  return out.toString().trimRight();
}
