import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/office/office_text.dart';

const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _p = 'http://schemas.openxmlformats.org/presentationml/2006/main';
const _a = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const _r =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _rel = 'http://schemas.openxmlformats.org/package/2006/relationships';

Uint8List _zip(Map<String, String> parts) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in parts.entries) {
    archive.addFile(ArchiveFile.string(key, value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _docx(String body) => _zip({
  'word/document.xml':
      '<w:document xmlns:w="$_w"><w:body>$body</w:body></w:document>',
});

String _slideRels(String? notes) =>
    '<Relationships xmlns="$_rel">'
    '<Relationship Id="rId1" Type="$_r/slideLayout" Target="../slideLayouts/l.xml"/>'
    '${notes == null ? '' : '<Relationship Id="rId2" Type="$_r/notesSlide" Target="../notesSlides/$notes"/>'}'
    '</Relationships>';

String _notes(String text, {String type = 'body'}) =>
    '<p:notes xmlns:p="$_p" xmlns:a="$_a"><p:cSld><p:spTree>'
    '<p:sp><p:nvSpPr><p:cNvPr id="1" name="Slide image"/><p:cNvSpPr/>'
    '<p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr></p:sp>'
    '<p:sp><p:nvSpPr><p:cNvPr id="2" name="Notes"/><p:cNvSpPr/>'
    '<p:nvPr><p:ph type="$type" idx="1"/></p:nvPr></p:nvSpPr>'
    '<p:txBody><a:p><a:r><a:t>$text</a:t></a:r></a:p></p:txBody></p:sp>'
    '<p:sp><p:nvSpPr><p:cNvPr id="3" name="Number"/><p:cNvSpPr/>'
    '<p:nvPr><p:ph type="sldNum"/></p:nvPr></p:nvSpPr>'
    '<p:txBody><a:p><a:r><a:t>7</a:t></a:r></a:p></p:txBody></p:sp>'
    '</p:spTree></p:cSld></p:notes>';

void main() {
  group('readWordParagraphs', () {
    test('reads text, headings and list items in order', () {
      final paragraphs = readWordParagraphs(
        _docx(
          '<w:p><w:pPr><w:pStyle w:val="Title"/></w:pPr><w:r><w:t>Report</w:t></w:r></w:p>'
          '<w:p><w:pPr><w:pStyle w:val="Heading2"/></w:pPr><w:r><w:t>Part</w:t></w:r></w:p>'
          '<w:p><w:r><w:t>Hello </w:t></w:r><w:r><w:t>wörld ✓</w:t></w:r></w:p>'
          '<w:p><w:pPr><w:numPr><w:ilvl w:val="0"/></w:numPr></w:pPr><w:r><w:t>point</w:t></w:r></w:p>'
          '<w:p><w:r><w:t>a</w:t><w:tab/><w:t>b</w:t><w:br/><w:t>c</w:t></w:r></w:p>',
        ),
      );
      expect(paragraphs.map((p) => p.text), [
        'Report',
        'Part',
        'Hello wörld ✓',
        'point',
        'a\tb\nc',
      ]);
      expect(paragraphs.map((p) => p.heading), [1, 2, 0, 0, 0]);
      expect(paragraphs.map((p) => p.listItem), [
        false,
        false,
        false,
        true,
        false,
      ]);
    });

    test('skips empty paragraphs, tracked deletions and table structure', () {
      final paragraphs = readWordParagraphs(
        _docx(
          '<w:p/><w:p><w:r><w:t>   </w:t></w:r></w:p>'
          '<w:p><w:r><w:t>kept</w:t></w:r><w:del><w:r><w:delText>gone</w:delText></w:r></w:del></w:p>'
          '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl>',
        ),
      );
      expect(paragraphs.map((p) => p.text), ['kept', 'cell']);
    });

    test('bounds the number of paragraphs', () {
      final many = List.filled(
        maxWordParagraphs + 50,
        '<w:p><w:r><w:t>x</w:t></w:r></w:p>',
      ).join();
      expect(readWordParagraphs(_docx(many)), hasLength(maxWordParagraphs));
    });

    test('anything else gives an empty list, never an error', () {
      expect(readWordParagraphs(Uint8List.fromList([1, 2, 3])), isEmpty);
      expect(readWordParagraphs(_zip({'x.txt': 'hi'})), isEmpty);
      expect(
        readWordParagraphs(_zip({'word/document.xml': '<w:document'})),
        isEmpty,
      );
    });

    test('reads the real fixtures', () {
      for (final name in ['simple', 'complex', 'mixed']) {
        final bytes = File('test/fixtures/office/$name.docx').readAsBytesSync();
        expect(readWordParagraphs(bytes), isNotEmpty, reason: name);
      }
    });
  });

  group('readSlideTexts', () {
    String shape(String? type, List<String> lines) =>
        '<p:sp><p:nvSpPr><p:cNvPr id="1" name="s"/><p:cNvSpPr/>'
        '<p:nvPr>${type == null ? '' : '<p:ph type="$type"/>'}</p:nvPr></p:nvSpPr>'
        '<p:txBody>${[for (final line in lines) '<a:p><a:r><a:t>$line</a:t></a:r></a:p>'].join()}</p:txBody></p:sp>';

    Uint8List deck(List<String> slides, {bool reversed = false}) {
      final ids = [for (var i = 0; i < slides.length; i++) i];
      final order = reversed ? ids.reversed.toList() : ids;
      return _zip({
        'ppt/presentation.xml':
            '<p:presentation xmlns:p="$_p" xmlns:r="$_r"><p:sldIdLst>'
            '${[for (final i in order) '<p:sldId id="${256 + i}" r:id="rId$i"/>'].join()}'
            '</p:sldIdLst></p:presentation>',
        'ppt/_rels/presentation.xml.rels':
            '<Relationships xmlns="$_rel">'
            '${[for (var i = 0; i < slides.length; i++) '<Relationship Id="rId$i" Type="$_r/slide" Target="slides/slide$i.xml"/>'].join()}'
            '</Relationships>',
        for (var i = 0; i < slides.length; i++)
          'ppt/slides/slide$i.xml':
              '<p:sld xmlns:p="$_p" xmlns:a="$_a"><p:cSld><p:spTree>${slides[i]}</p:spTree></p:cSld></p:sld>',
      });
    }

    test('takes the title, then the other text, and leaves footers out', () {
      final slides = readSlideTexts(
        deck([
          shape('ctrTitle', ['Quarterly review']) +
              shape('body', ['First point', 'Second point']) +
              shape('dt', ['24 Dec']) +
              shape('ftr', ['Confidential']) +
              shape('sldNum', ['1']),
        ]),
      );
      expect(slides, hasLength(1));
      expect(slides.single.title, 'Quarterly review');
      expect(slides.single.lines, ['First point', 'Second point']);
    });

    test('keeps the slides in presentation order, not file order', () {
      final slides = readSlideTexts(
        deck([
          shape('title', ['One']),
          shape('title', ['Two']),
        ], reversed: true),
      );
      expect([for (final slide in slides) slide.title], ['Two', 'One']);
    });

    test('a slide with no title keeps its text as lines', () {
      final slides = readSlideTexts(
        deck([
          shape(null, ['Loose text']),
        ]),
      );
      expect(slides.single.title, isEmpty);
      expect(slides.single.lines, ['Loose text']);
    });

    test('anything else gives an empty list, never an error', () {
      expect(readSlideTexts(Uint8List.fromList([9, 9])), isEmpty);
      expect(readSlideTexts(_zip({'ppt/presentation.xml': '<x'})), isEmpty);
    });
  });

  group('readSpeakerNotes', () {
    Uint8List deck({String type = 'body', bool reversed = false}) => _zip({
      'ppt/presentation.xml':
          '<p:presentation xmlns:p="$_p" xmlns:r="$_r"><p:sldIdLst>'
          '${reversed ? '<p:sldId id="257" r:id="rIdB"/><p:sldId id="256" r:id="rIdA"/>' : '<p:sldId id="256" r:id="rIdA"/><p:sldId id="257" r:id="rIdB"/>'}'
          '</p:sldIdLst></p:presentation>',
      'ppt/_rels/presentation.xml.rels':
          '<Relationships xmlns="$_rel">'
          '<Relationship Id="rIdA" Type="$_r/slide" Target="slides/slide1.xml"/>'
          '<Relationship Id="rIdB" Type="$_r/slide" Target="slides/slide2.xml"/>'
          '</Relationships>',
      'ppt/slides/slide1.xml': '<p:sld xmlns:p="$_p"/>',
      'ppt/slides/slide2.xml': '<p:sld xmlns:p="$_p"/>',
      'ppt/slides/_rels/slide1.xml.rels': _slideRels('notesSlide1.xml'),
      'ppt/slides/_rels/slide2.xml.rels': _slideRels(null),
      'ppt/notesSlides/notesSlide1.xml': _notes('Say hello first', type: type),
    });

    test('maps notes to the slide they belong to, not the slide number', () {
      expect(readSpeakerNotes(deck()), {0: 'Say hello first'});
      // With the slides in the other order the notes follow slide1.xml.
      expect(readSpeakerNotes(deck(reversed: true)), {1: 'Say hello first'});
    });

    test('takes only the notes text, not the picture or slide number', () {
      expect(readSpeakerNotes(deck()).values.single, isNot(contains('7')));
      expect(readSpeakerNotes(deck(type: 'sldNum')), isEmpty);
    });

    test('ignores a notes link that points at nothing in the package', () {
      final bytes = _zip({
        'ppt/presentation.xml':
            '<p:presentation xmlns:p="$_p" xmlns:r="$_r"><p:sldIdLst><p:sldId id="1" r:id="rIdA"/></p:sldIdLst></p:presentation>',
        'ppt/_rels/presentation.xml.rels':
            '<Relationships xmlns="$_rel"><Relationship Id="rIdA" Type="$_r/slide" Target="slides/slide1.xml"/></Relationships>',
        'ppt/slides/_rels/slide1.xml.rels':
            '<Relationships xmlns="$_rel"><Relationship Id="rId2" Type="$_r/notesSlide" Target="../../../etc/passwd"/></Relationships>',
      });
      expect(readSpeakerNotes(bytes), isEmpty);
    });

    test('anything else gives an empty map, never an error', () {
      expect(readSpeakerNotes(Uint8List.fromList([9, 9])), isEmpty);
      expect(readSpeakerNotes(_zip({'ppt/presentation.xml': '<x'})), isEmpty);
      for (final name in ['simple', 'complex', 'mixed']) {
        final bytes = File('test/fixtures/office/$name.pptx').readAsBytesSync();
        expect(() => readSpeakerNotes(bytes), returnsNormally);
      }
    });
  });
}
