/// An EPUB book. A book locked with DRM is refused; PORTA never removes it.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import '../simple/compound_file.dart';
import '../simple/zip_parts.dart';
import 'book.dart';
import 'html_blocks.dart';

const _maxChapterBytes = 4 * 1024 * 1024;

/// Ways a book may scramble its fonts, which leaves its words readable.
const _fontScrambling = {
  'http://www.idpf.org/2008/embedding',
  'http://ns.adobe.com/pdf/enc#RC',
};

/// Where [href] written in the part [from] leads, as a name in the book.
String _resolve(String from, String href) {
  var path = href.split('#').first;
  try {
    path = Uri.decodeComponent(path);
  } on ArgumentError {
    // A name with a stray percent sign is taken as written.
  }
  final names = path.startsWith('/') ? <String>[] : from.split('/')
    ..removeLast();
  for (final name in path.split('/')) {
    if (name == '..') {
      if (names.isNotEmpty) names.removeLast();
    } else if (name.isNotEmpty && name != '.') {
      names.add(name);
    }
  }
  return names.join('/');
}

/// The words of each chapter's name, from the book's own contents page.
Map<String, String> _contents(ZipParts parts, String path) {
  final names = <String, String>{};
  final text = StringBuffer();
  String? target;
  var reading = false;
  // The two kinds of contents: an NCX file, or a page of links.
  final ncx = path.endsWith('.ncx');
  for (final event in parts.events(path)) {
    if (event is XmlStartElementEvent) {
      final name = localName(event.name);
      if (ncx && name == 'text') {
        reading = true;
        text.clear();
      } else if (ncx && name == 'content') {
        final source = attribute(event, 'src');
        if (source != null && text.isNotEmpty) {
          names.putIfAbsent(_resolve(path, source), () => text.toString());
        }
      } else if (!ncx && name == 'a') {
        target = attribute(event, 'href');
        reading = true;
        text.clear();
      }
    } else if (event is XmlEndElementEvent) {
      final name = localName(event.name);
      if (ncx && name == 'text') reading = false;
      if (!ncx && name == 'a') {
        reading = false;
        if (target != null && text.isNotEmpty) {
          names.putIfAbsent(_resolve(path, target), () => text.toString());
        }
      }
    } else if (reading && event is XmlTextEvent && text.length < 500) {
      text.write(event.value);
    }
  }
  return names;
}

Book readEpub(Uint8List bytes) => readSimple(() {
  final parts = ZipParts.parse(bytes);

  if (parts.has('META-INF/encryption.xml')) {
    for (final event in parts.events('META-INF/encryption.xml')) {
      if (event is XmlStartElementEvent &&
          localName(event.name) == 'EncryptionMethod' &&
          !_fontScrambling.contains(attribute(event, 'Algorithm'))) {
        failSimple(SimpleViewProblem.protected);
      }
    }
  }

  String? package;
  for (final event in parts.events('META-INF/container.xml')) {
    if (event is XmlStartElementEvent && localName(event.name) == 'rootfile') {
      package ??= attribute(event, 'full-path');
    }
  }
  final opf = package ?? failSimple();

  final items = <String, String>{};
  final spine = <String>[];
  String? contentsPage;
  String? ncx;
  String? title;
  String? author;
  var reading = '';
  for (final event in parts.events(opf)) {
    if (event is XmlStartElementEvent) {
      final name = localName(event.name);
      switch (name) {
        case 'item':
          final id = attribute(event, 'id');
          final href = attribute(event, 'href');
          if (id == null || href == null) continue;
          final path = _resolve(opf, href);
          items[id] = path;
          if ((attribute(event, 'properties') ?? '')
              .split(' ')
              .contains('nav')) {
            contentsPage = path;
          }
          if (attribute(event, 'media-type') == 'application/x-dtbncx+xml') {
            ncx = path;
          }
        case 'itemref':
          if (attribute(event, 'idref') case final id?) spine.add(id);
        case 'title' || 'creator':
          reading = name;
      }
    } else if (event is XmlEndElementEvent) {
      reading = '';
    } else if (event is XmlTextEvent) {
      if (reading == 'title') title ??= event.value.trim();
      if (reading == 'creator') author ??= event.value.trim();
    }
  }

  final contents = contentsPage ?? ncx;
  final names = contents != null && parts.has(contents)
      ? _contents(parts, contents)
      : <String, String>{};

  final book = BookBuilder();
  var read = 0;
  for (final id in spine) {
    final path = items[id];
    if (path == null) continue;
    final part = parts.read(path);
    if (part == null) continue;
    if (part.length > _maxChapterBytes ||
        (read += part.length) > 8 * maxBookCharacters) {
      failSimple(SimpleViewProblem.tooLarge);
    }
    book.add(names[path], htmlBlocks(utf8.decode(part, allowMalformed: true)));
  }
  return book.build(title: title, author: author);
});
