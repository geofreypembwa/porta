/// A FictionBook (FB2), which is one XML file.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../formats/markdown.dart';
import '../simple/compound_file.dart';
import '../simple/zip_parts.dart';
import '../spreadsheet/delimited_reader.dart' show decodeText;
import 'book.dart';

/// Windows-1251, the Cyrillic code page many of these are saved in, for bytes
/// 0x80 to 0xBF. From 0xC0 the letters run on from А.
const _windows1251 = [
  0x0402, 0x0403, 0x201a, 0x0453, 0x201e, 0x2026, 0x2020, 0x2021, //
  0x20ac, 0x2030, 0x0409, 0x2039, 0x040a, 0x040c, 0x040b, 0x040f,
  0x0452, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
  0x0098, 0x2122, 0x0459, 0x203a, 0x045a, 0x045c, 0x045b, 0x045f,
  0x00a0, 0x040e, 0x045e, 0x0408, 0x00a4, 0x0490, 0x00a6, 0x00a7,
  0x0401, 0x00a9, 0x0404, 0x00ab, 0x00ac, 0x00ad, 0x00ae, 0x0407,
  0x00b0, 0x00b1, 0x0406, 0x0456, 0x0491, 0x00b5, 0x00b6, 0x00b7,
  0x0451, 0x2116, 0x0454, 0x00bb, 0x0458, 0x0405, 0x0455, 0x0457,
];

final _declared = RegExp('encoding=["\']([A-Za-z0-9_-]+)["\']');

String decodeWindows1251(Uint8List bytes) => String.fromCharCodes([
  for (final byte in bytes)
    byte < 0x80
        ? byte
        : byte < 0xc0
        ? _windows1251[byte - 0x80]
        : 0x0410 + byte - 0xc0,
]);

String _decode(Uint8List bytes) {
  final head = latin1.decode(
    bytes.sublist(0, bytes.length < 200 ? bytes.length : 200),
  );
  return switch (_declared.firstMatch(head)?.group(1)?.toLowerCase()) {
    'windows-1251' || 'cp1251' => decodeWindows1251(bytes),
    _ => decodeText(bytes).text,
  };
}

Book readFb2(Uint8List bytes) => readSimple(() {
  final book = BookBuilder();
  var blocks = <Block>[];
  final runs = <Run>[];
  final open = <String>[];
  var depth = 0;
  var italic = 0;
  var bold = 0;
  var quote = 0;
  var inBody = false;
  var bodies = 0;
  String? title;
  String? chapter;
  final names = <String>[];
  var length = 0;

  void flush() {
    if (runs.isEmpty) return;
    final text = runs.map((run) => run.text).join().trim();
    final pending = List.of(runs);
    runs.clear();
    length = 0;
    if (text.isEmpty) return;
    final inTitle = open.contains('title');
    if (inTitle && depth <= 1) {
      chapter = chapter == null ? text : '$chapter · $text';
    }
    blocks.add(
      inTitle || open.contains('subtitle')
          ? Block(
              BlockKind.heading,
              runs: pending,
              level: inTitle ? (depth + 1).clamp(1, 6) : 4,
            )
          : Block(BlockKind.paragraph, runs: pending, quote: quote),
    );
  }

  void finishChapter() {
    book.add(chapter, blocks);
    blocks = <Block>[];
    chapter = null;
  }

  var nesting = 0;
  try {
    for (final event in parseEvents(_decode(bytes))) {
      if (event is XmlDoctypeEvent) failSimple();
      if (event is XmlStartElementEvent) {
        final name = localName(event.name);
        if (name == 'body') {
          // A second body holds the notes.
          inBody = ++bodies == 1 && !event.isSelfClosing;
        }
        if (event.isSelfClosing) {
          if (inBody && name == 'empty-line') flush();
          continue;
        }
        if (++nesting > 128) failSimple();
        open.add(name);
        if (name == 'binary') continue;
        switch (name) {
          case 'section' when inBody:
            flush();
            if (depth++ == 0) finishChapter();
          case 'emphasis':
            italic++;
          case 'strong':
            bold++;
          case 'cite' || 'epigraph':
            flush();
            quote++;
          case 'p' || 'v' || 'subtitle' || 'text-author':
            flush();
        }
      } else if (event is XmlEndElementEvent) {
        final name = localName(event.name);
        nesting--;
        switch (name) {
          case 'p' || 'v' || 'subtitle' || 'text-author' when inBody:
            flush();
          case 'section' when inBody:
            flush();
            if (--depth == 0) finishChapter();
          case 'emphasis':
            italic--;
          case 'strong':
            bold--;
          case 'cite' || 'epigraph':
            quote--;
          case 'body':
            inBody = false;
        }
        if (open.isNotEmpty) open.removeLast();
      } else if (event is XmlTextEvent || event is XmlCDATAEvent) {
        final value = event is XmlTextEvent
            ? event.value
            : (event as XmlCDATAEvent).value;
        if (inBody) {
          final text = value.replaceAll(RegExp(r'\s+'), ' ');
          if (text.isEmpty || (runs.isEmpty && text == ' ')) continue;
          runs.add(Run(text, bold: bold > 0, italic: italic > 0));
          // A paragraph without end is cut.
          if ((length += text.length) > 4000) flush();
        } else if (open.contains('title-info') && value.trim().isNotEmpty) {
          if (open.last == 'book-title') title ??= value.trim();
          if (open.contains('author') && names.length < 6) {
            names.add(value.trim());
          }
        }
      }
    }
  } on FormatException {
    failSimple();
  }
  flush();
  finishChapter();
  return book.build(
    title: title,
    author: names.isEmpty ? null : names.join(' '),
  );
});
