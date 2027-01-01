/// The words of OpenDocument files and of Word and PowerPoint files that
/// PORTA does not draw, such as the macro-enabled ones. Only XML text parts
/// are read; macros are never opened.
library;

import 'dart:typed_data';

import 'package:xml/xml_events.dart';

import 'compound_file.dart';
import 'zip_parts.dart';

const maxSimpleCharacters = 4 * 1024 * 1024;
const _maxSlides = 5000;

class _Text {
  final buffer = StringBuffer();

  void write(String text) {
    if (buffer.length + text.length > maxSimpleCharacters) {
      failSimple(SimpleViewProblem.tooLarge);
    }
    buffer.write(text);
  }

  @override
  String toString() => buffer.toString().trimRight();
}

/// An OpenDocument whose parts are encrypted says so in its list of parts.
void checkOpenDocument(ZipParts parts) {
  final manifest = parts.read('META-INF/manifest.xml');
  if (manifest != null &&
      String.fromCharCodes(manifest).contains('encryption-data')) {
    failSimple(SimpleViewProblem.protected);
  }
}

/// An OpenDocument text or presentation.
String openDocumentText(Uint8List bytes) => readSimple(() {
  final parts = ZipParts.parse(bytes);
  checkOpenDocument(parts);
  final out = _Text();
  // Elements whose words are not part of the page.
  const hidden = {'annotation', 'tracked-changes', 'note', 'notes', 'forms'};
  var skipped = 0;
  var paragraphs = 0;
  var cells = 0;
  var slides = 0;
  for (final event in parts.events('content.xml')) {
    if (event is XmlStartElementEvent) {
      final name = localName(event.name);
      if (hidden.contains(name) && !event.isSelfClosing) skipped++;
      if (skipped > 0) continue;
      switch (name) {
        case 'p' || 'h':
          if (event.isSelfClosing) {
            out.write(cells > 0 ? ' ' : '\n');
          } else {
            paragraphs++;
          }
        case 'tab' when paragraphs > 0:
          out.write('\t');
        case 'line-break':
          out.write('\n');
        case 's' when paragraphs > 0:
          final count = int.tryParse(attribute(event, 'c') ?? '') ?? 1;
          out.write(' ' * count.clamp(1, 1000));
        case 'table-cell' when !event.isSelfClosing:
          cells++;
        case 'page' when event.name.startsWith('draw:'):
          if (++slides > _maxSlides) failSimple(SimpleViewProblem.tooLarge);
          out.write('${slides > 1 ? '\n' : ''}Slide $slides\n');
      }
    } else if (event is XmlEndElementEvent) {
      final name = localName(event.name);
      if (hidden.contains(name)) {
        skipped--;
        continue;
      }
      if (skipped > 0) continue;
      switch (name) {
        case 'p' || 'h':
          paragraphs--;
          if (cells == 0) out.write('\n');
        case 'table-cell':
          cells--;
          out.write('\t');
        case 'table-row':
          out.write('\n');
      }
    } else if (skipped == 0 && paragraphs > 0) {
      if (event is XmlTextEvent) out.write(event.value);
      if (event is XmlCDATAEvent) out.write(event.value);
    }
  }
  return out.toString();
});

/// Reads the words of one Word or slide part: what stands in `t` elements,
/// with lines where paragraphs and rows end.
void _runs(Iterable<XmlEvent> events, _Text out) {
  var inText = false;
  var tabStops = 0;
  var cells = 0;
  var skipped = 0;
  for (final event in events) {
    if (event is XmlStartElementEvent) {
      final name = localName(event.name);
      // A second copy of a text box, kept for older programs.
      if (name == 'Fallback' && !event.isSelfClosing) skipped++;
      if (skipped > 0) continue;
      switch (name) {
        case 't':
          inText = !event.isSelfClosing;
        case 'tabs' when !event.isSelfClosing:
          tabStops++;
        case 'tab' when tabStops == 0:
          out.write('\t');
        case 'br' || 'cr':
          out.write('\n');
        case 'tc' when !event.isSelfClosing:
          cells++;
      }
    } else if (event is XmlEndElementEvent) {
      final name = localName(event.name);
      if (name == 'Fallback') {
        skipped--;
        continue;
      }
      if (skipped > 0) continue;
      switch (name) {
        case 't':
          inText = false;
        case 'tabs':
          tabStops--;
        case 'p':
          out.write(cells > 0 ? ' ' : '\n');
        case 'tc':
          cells--;
          out.write('\t');
        case 'tr':
          out.write('\n');
      }
    } else if (inText && event is XmlTextEvent) {
      out.write(event.value);
    }
  }
}

/// A Word document or template, macro-enabled or not.
String wordPackageText(Uint8List bytes) => readSimple(() {
  final parts = ZipParts.parse(bytes);
  final out = _Text();
  _runs(parts.events('word/document.xml'), out);
  return out.toString();
});

/// A presentation or show, macro-enabled or not, slide by slide.
String slidesPackageText(Uint8List bytes) => readSimple(() {
  final parts = ZipParts.parse(bytes);
  final targets = <String, String>{};
  for (final event in parts.events('ppt/_rels/presentation.xml.rels')) {
    if (event is XmlStartElementEvent &&
        localName(event.name) == 'Relationship') {
      final id = attribute(event, 'Id');
      final target = attribute(event, 'Target');
      if (id != null && target != null) targets[id] = target;
    }
  }
  final out = _Text();
  var slides = 0;
  for (final event in parts.events('ppt/presentation.xml')) {
    if (event is! XmlStartElementEvent || localName(event.name) != 'sldId') {
      continue;
    }
    final reference = event.attributes
        .where((a) => a.name.endsWith(':id'))
        .firstOrNull;
    final target = targets[reference?.value] ?? failSimple();
    if (++slides > _maxSlides) failSimple(SimpleViewProblem.tooLarge);
    out.write('${slides > 1 ? '\n' : ''}Slide $slides\n');
    _runs(
      parts.events(
        target.startsWith('/') ? target.substring(1) : 'ppt/$target',
      ),
      out,
    );
  }
  return out.toString();
});
