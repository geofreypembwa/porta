import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Plain text pulled out of an Office package for reader mode and speaker
/// notes. Nothing is run or fetched: only the text of a few XML parts is read,
/// each with a size cap. The package was already admitted by
/// `inspectOfficePackage`, which bounds its size and entry count.

/// One paragraph of a Word document.
class WordParagraph {
  const WordParagraph(this.text, {this.heading = 0, this.listItem = false});

  final String text;

  /// 0 for body text, 1 for a title or top heading, 2 and 3 for lower ones.
  final int heading;
  final bool listItem;
}

const _maxPartBytes = 16 * 1024 * 1024;
const maxWordParagraphs = 20000;
const maxWordCharacters = 2 * 1024 * 1024;
const maxNotesCharacters = 20000;

XmlDocument? _xml(Archive archive, String name) {
  final file = archive.findFile(name);
  if (file == null || !file.isFile || file.size > _maxPartBytes) return null;
  try {
    return XmlDocument.parse(
      utf8.decode(file.content as List<int>, allowMalformed: true),
    );
  } on Object {
    return null;
  }
}

/// The paragraphs of a DOCX, in reading order, as plain text. Returns an
/// empty list when the package has no readable body.
List<WordParagraph> readWordParagraphs(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } on Object {
    return const [];
  }
  final document = _xml(archive, 'word/document.xml');
  if (document == null) return const [];
  final result = <WordParagraph>[];
  var characters = 0;
  for (final paragraph in document.descendantElements) {
    if (paragraph.name.local != 'p') continue;
    if (paragraph.name.prefix != 'w') continue;
    final text = _paragraphText(paragraph);
    if (text.trim().isEmpty) continue;
    var heading = 0;
    var listItem = false;
    final properties = paragraph.getElement('pPr', namespace: '*');
    if (properties != null) {
      final style = properties
          .getElement('pStyle', namespace: '*')
          ?.attributes
          .where((a) => a.name.local == 'val')
          .firstOrNull
          ?.value;
      if (style != null) {
        final lowered = style.toLowerCase();
        if (lowered == 'title') {
          heading = 1;
        } else if (lowered.startsWith('heading')) {
          final level = int.tryParse(lowered.substring(7)) ?? 3;
          heading = level.clamp(1, 3);
        }
      }
      listItem = properties.getElement('numPr', namespace: '*') != null;
    }
    result.add(WordParagraph(text, heading: heading, listItem: listItem));
    characters += text.length;
    if (result.length >= maxWordParagraphs || characters >= maxWordCharacters) {
      break;
    }
  }
  return result;
}

String _paragraphText(XmlElement paragraph) {
  final buffer = StringBuffer();
  void walk(XmlElement element) {
    for (final child in element.children.whereType<XmlElement>()) {
      switch (child.name.local) {
        case 't':
          buffer.write(child.innerText);
        case 'tab':
          buffer.write('\t');
        case 'br' || 'cr':
          buffer.write('\n');
        case 'del' || 'delText' || 'instrText' || 'pPr' || 'rPr':
          break;
        default:
          walk(child);
      }
    }
  }

  walk(paragraph);
  return buffer.toString();
}

/// Speaker notes of a PPTX, by slide position (first slide is 0). Slides with
/// no notes are absent.
Map<int, String> readSpeakerNotes(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } on Object {
    return const {};
  }
  final presentation = _xml(archive, 'ppt/presentation.xml');
  final presentationRels = _xml(archive, 'ppt/_rels/presentation.xml.rels');
  if (presentation == null || presentationRels == null) return const {};
  final slideTargets = _relationships(presentationRels, base: 'ppt/');
  final order = <String>[
    for (final element in presentation.descendantElements)
      if (element.name.local == 'sldId')
        if (element.attributes
                .where((a) => a.name.local == 'id' && a.name.prefix == 'r')
                .firstOrNull
                ?.value
            case final id?)
          if (slideTargets[id] case final path?) path.target,
  ];
  final notes = <int, String>{};
  for (var index = 0; index < order.length; index++) {
    final slide = order[index];
    final slash = slide.lastIndexOf('/');
    final rels = _xml(
      archive,
      '${slide.substring(0, slash)}/_rels/${slide.substring(slash + 1)}.rels',
    );
    if (rels == null) continue;
    final notesPath = _relationships(
      rels,
      base: slide.substring(0, slash + 1),
      type: 'notesSlide',
    ).values.firstOrNull?.target;
    if (notesPath == null) continue;
    final notesXml = _xml(archive, notesPath);
    if (notesXml == null) continue;
    final text = _notesText(notesXml);
    if (text.isNotEmpty) notes[index] = text;
  }
  return notes;
}

class _Relationship {
  const _Relationship(this.target);
  final String target;
}

Map<String, _Relationship> _relationships(
  XmlDocument rels, {
  required String base,
  String? type,
}) {
  final result = <String, _Relationship>{};
  for (final element in rels.descendantElements) {
    if (element.name.local != 'Relationship') continue;
    if (element.getAttribute('TargetMode') == 'External') continue;
    final id = element.getAttribute('Id');
    final target = element.getAttribute('Target');
    final kind = element.getAttribute('Type') ?? '';
    if (id == null || target == null) continue;
    if (type != null && !kind.endsWith('/$type')) continue;
    final resolved = target.startsWith('/')
        ? target.substring(1)
        : Uri.parse(base).resolve(target).path;
    result[id] = _Relationship(resolved);
  }
  return result;
}

String _notesText(XmlDocument notes) {
  final lines = <String>[];
  for (final shape in notes.descendantElements) {
    if (shape.name.local != 'sp') continue;
    final placeholder = shape.descendantElements
        .where((e) => e.name.local == 'ph')
        .firstOrNull;
    if (placeholder?.getAttribute('type') != 'body') continue;
    for (final paragraph in shape.descendantElements) {
      if (paragraph.name.local != 'p') continue;
      final line = paragraph.descendantElements
          .where((e) => e.name.local == 't')
          .map((e) => e.innerText)
          .join();
      lines.add(line.trimRight());
    }
  }
  final text = lines.join('\n').trim();
  return text.length > maxNotesCharacters
      ? text.substring(0, maxNotesCharacters)
      : text;
}
