/// An XPS or OpenXPS document: the words of its pages. Layout, pictures and
/// fonts are left out.
library;

import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../formats/markdown.dart';
import '../simple/compound_file.dart';
import '../simple/zip_parts.dart';
import 'book.dart';

const _maxPages = 5000;

/// The values of one attribute of the elements of one name.
Iterable<String> _values(
  ZipParts parts,
  String part,
  String element,
  String name,
) sync* {
  for (final event in parts.events(part)) {
    if (event is XmlStartElementEvent && localName(event.name) == element) {
      if (attribute(event, name) case final value?) yield value;
    }
  }
}

List<Block> _page(ZipParts parts, String part) {
  final lines = <StringBuffer>[];
  var total = 0;
  double? last;
  for (final event in parts.events(part)) {
    if (event is! XmlStartElementEvent || localName(event.name) != 'Glyphs') {
      continue;
    }
    var words = attribute(event, 'UnicodeString') ?? '';
    // "{}" shields a string that begins with a brace.
    if (words.startsWith('{}')) words = words.substring(2);
    if (words.isEmpty) continue;
    if ((total += words.length) > maxBookCharacters) {
      failSimple(SimpleViewProblem.tooLarge);
    }
    final down = double.tryParse(attribute(event, 'OriginY') ?? '');
    // Runs at one height make one line.
    if (lines.isEmpty ||
        down == null ||
        last == null ||
        (down - last).abs() > 1 ||
        lines.last.length > 4000) {
      lines.add(StringBuffer(words));
    } else {
      if (!lines.last.toString().endsWith(' ')) lines.last.write(' ');
      lines.last.write(words);
    }
    last = down;
  }
  return [
    for (final line in lines)
      Block(BlockKind.paragraph, runs: [Run(line.toString())]),
  ];
}

Book readXps(Uint8List bytes) => readSimple(() {
  final parts = ZipParts.parse(bytes);
  String? sequence;
  for (final event in parts.events('_rels/.rels')) {
    if (event is XmlStartElementEvent &&
        localName(event.name) == 'Relationship' &&
        (attribute(event, 'Type') ?? '').endsWith('/fixedrepresentation')) {
      sequence = attribute(event, 'Target');
    }
  }
  final start = resolvePart('', sequence ?? failSimple());
  final book = BookBuilder();
  var pages = 0;
  for (final reference in _values(
    parts,
    start,
    'DocumentReference',
    'Source',
  )) {
    final document = resolvePart(start, reference);
    for (final source in _values(parts, document, 'PageContent', 'Source')) {
      if (++pages > _maxPages) failSimple(SimpleViewProblem.tooLarge);
      book.add('Page $pages', _page(parts, resolvePart(document, source)));
    }
  }
  return book.build();
});
