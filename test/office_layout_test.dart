// Layout checks for PORTA's fixes in the vendored Office engine.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:office_viewer_engine_dart/src/docx/docx_layout.dart';
import 'package:office_viewer_engine_dart/src/docx/docx_parser.dart';
import 'package:office_viewer_engine_dart/src/model/display_list.dart';
import 'package:office_viewer_engine_dart/src/opc/package_reader.dart';
import 'package:office_viewer_engine_dart/src/paint/text_paragraph.dart';
import 'package:office_viewer_engine_dart/src/pptx/pptx_inheritance.dart';
import 'package:office_viewer_engine_dart/src/pptx/pptx_layout.dart';
import 'package:office_viewer_engine_dart/src/pptx/pptx_parser.dart';
import 'package:office_viewer_engine_dart/src/theme/theme.dart';

const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';

/// Letter page, 1-inch margins: content from 72 to 720 points.
const _contentTop = 72.0;
const _contentBottom = 720.0;
const _contentLeft = 72.0;
const _contentWidth = 468.0;

Uint8List _replace(String fixture, Map<String, String> parts) {
  final archive = ZipDecoder().decodeBytes(
    File('test/fixtures/office/$fixture').readAsBytesSync(),
  );
  for (final MapEntry(:key, :value) in parts.entries) {
    final existing = archive.findFile(key);
    if (existing != null) archive.removeFile(existing);
    archive.addFile(ArchiveFile.string(key, value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

List<DisplayList> docxPages(String body) {
  final bytes = _replace('complex.docx', {
    'word/document.xml':
        '<w:document xmlns:w="$_w" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
        '<w:body>$body<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720"/>'
        '</w:sectPr></w:body></w:document>',
  });
  final document = const DocxParser().parse(PackageReader.open(bytes));
  return const DocxLayout().layout(document);
}

String para(String text, {String props = '', String runProps = ''}) =>
    '<w:p><w:pPr>$props</w:pPr><w:r><w:rPr>$runProps</w:rPr><w:t xml:space="preserve">$text</w:t></w:r></w:p>';

Iterable<DrawTextRawOp> texts(DisplayList page) =>
    page.ops.whereType<DrawTextRawOp>();

/// The visible bottom of every text op, using the clip around split text.
List<double> visibleBottoms(DisplayList page) {
  final bottoms = <double>[];
  ui.Rect? clip;
  for (final op in page.ops) {
    if (op is PushClipOp) clip = op.rect;
    if (op is PopClipOp) clip = null;
    if (op is DrawTextRawOp) {
      final paragraph = buildTextParagraph(op);
      final bottom = op.box.top + paragraph.height;
      paragraph.dispose();
      bottoms.add(
        clip == null ? bottom : (bottom < clip.bottom ? bottom : clip.bottom),
      );
    }
  }
  return bottoms;
}

String words(int count, String prefix) =>
    [for (var i = 0; i < count; i++) '$prefix$i word'].join(' ');

void main() {
  group('DOCX pagination', () {
    test('a paragraph longer than a page continues on the next page', () {
      final pages = docxPages(para(words(1400, 'w')));
      expect(pages.length, greaterThanOrEqualTo(2));
      for (final page in pages) {
        for (final bottom in visibleBottoms(page)) {
          expect(bottom, lessThanOrEqualTo(_contentBottom + 0.5));
        }
      }
      // The continuation is the same text shifted up and clipped, so nothing
      // is lost between pages.
      expect(pages[1].ops.whereType<PushClipOp>(), isNotEmpty);
      expect(texts(pages[1]).first.box.top, lessThan(_contentTop));
    });

    test('many paragraphs fill pages without losing any', () {
      final body = [
        for (var i = 0; i < 90; i++) para('Paragraph P$i. ${words(40, 'x')}'),
      ].join();
      final pages = docxPages(body);
      final all = [
        for (final page in pages) ...texts(page).map((op) => op.text),
      ].join('\n');
      for (var i = 0; i < 90; i++) {
        expect(
          all,
          contains('Paragraph P$i.'),
          reason: 'paragraph $i is drawn',
        );
      }
      for (final page in pages) {
        for (final bottom in visibleBottoms(page)) {
          expect(bottom, lessThanOrEqualTo(_contentBottom + 0.5));
        }
      }
      expect(pages.length, greaterThan(2));
    });

    test('long tables continue row by row on following pages', () {
      final rows = [
        for (var i = 0; i < 80; i++)
          '<w:tr><w:trPr><w:trHeight w:val="200"/></w:trPr>'
              '<w:tc>${para('Row R$i')}</w:tc><w:tc>${para(words(12, 'c'))}</w:tc></w:tr>',
      ].join();
      final pages = docxPages(
        '<w:tbl><w:tblGrid><w:gridCol w:w="2000"/><w:gridCol w:w="7000"/></w:tblGrid>$rows</w:tbl>',
      );
      expect(pages.length, greaterThan(1));
      final all = [
        for (final page in pages) ...texts(page).map((op) => op.text),
      ].join('\n');
      for (var i = 0; i < 80; i++) {
        expect(all, contains('Row R$i'));
      }
      for (final page in pages) {
        for (final clip in page.ops.whereType<PushClipOp>()) {
          expect(clip.rect.bottom, lessThanOrEqualTo(_contentBottom + 0.5));
        }
      }
    });

    test('a short stored row height grows to fit its text', () {
      final pages = docxPages(
        '<w:tbl><w:tblGrid><w:gridCol w:w="1500"/></w:tblGrid>'
        '<w:tr><w:trPr><w:trHeight w:val="200"/></w:trPr><w:tc>${para(words(30, 'r'))}</w:tc></w:tr></w:tbl>',
      );
      final cell = pages.first.ops.whereType<PushClipOp>().first.rect;
      final text = texts(pages.first)
          .firstWhere((op) => op.text.contains('r0'));
      final paragraph = buildTextParagraph(text);
      expect(cell.height, greaterThanOrEqualTo(paragraph.height));
      paragraph.dispose();
    });
  });

  group('DOCX paragraphs', () {
    test('first-line indents move only the first line, keeping alignment', () {
      final op = texts(
        docxPages(
          para(
            'Indented and right aligned',
            props: '<w:jc w:val="right"/><w:ind w:left="720" w:right="360" w:firstLine="720"/>',
          ),
        ).first,
      ).single;
      expect(op.box.left, closeTo(_contentLeft + 36, 0.01));
      expect(op.box.width, closeTo(_contentWidth - 36 - 18, 0.01));
      expect(op.firstLineIndentPt, closeTo(36, 0.01));
      expect(op.align, ui.TextAlign.right);
    });

    test('runs keep their own styles', () {
      final op = texts(
        docxPages(
          '<w:p><w:r><w:t xml:space="preserve">Plain </w:t></w:r>'
          '<w:r><w:rPr><w:b/><w:i/><w:color w:val="C00000"/><w:sz w:val="32"/></w:rPr><w:t>Bold</w:t></w:r></w:p>',
        ).first,
      ).single;
      expect(op.runs, hasLength(2));
      expect(op.runs![0].bold, isFalse);
      expect(op.runs![1].bold, isTrue);
      expect(op.runs![1].italic, isTrue);
      expect(op.runs![1].fontSizePt, 16);
      expect(op.runs![1].color, const ui.Color(0xFFC00000));
    });

    test('Calibri and Cambria map to bundled Carlito and Caladea metrics', () {
      final op = texts(
        docxPages(
          '<w:p>'
          '<w:r><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/></w:rPr><w:t xml:space="preserve">Sans </w:t></w:r>'
          '<w:r><w:rPr><w:rFonts w:ascii="Cambria" w:hAnsi="Cambria"/></w:rPr><w:t>Serif</w:t></w:r>'
          '</w:p>',
        ).first,
      ).single;
      expect(op.runs![0].fontFamily, 'Carlito');
      expect(op.runs![1].fontFamily, 'Caladea');
    });

    test('line spacing follows Word: single is the font’s own line', () {
      final pages = docxPages(
        [
          para('Single', props: '<w:spacing w:line="240" w:lineRule="auto"/>'),
          para('Double', props: '<w:spacing w:line="480" w:lineRule="auto"/>'),
          para('Exact', props: '<w:spacing w:line="360" w:lineRule="exact"/>'),
          para(
            'At least',
            props: '<w:spacing w:line="360" w:lineRule="atLeast"/>',
          ),
        ].join(),
      );
      final ops = texts(pages.first).toList();
      expect(ops[0].lineMultiple, 1);
      expect(ops[1].lineMultiple, 2);
      final single = buildTextParagraph(ops[0]);
      final natural = naturalLineHeight(ops[0].fontFamily, ops[0].fontSizePt);
      expect(
        single.height,
        closeTo(natural, 0.5),
        reason: 'single is the font line',
      );
      single.dispose();
      expect(ops[2].lineHeightPt, 18);
      expect(ops[2].forceLineHeight, isTrue);
      expect(ops[3].lineHeightPt, 18);
      expect(ops[3].forceLineHeight, isFalse, reason: 'at least is a minimum');
    });

    test('a centred picture is drawn in the middle of the column', () {
      const drawing =
          '<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><wp:extent cx="2286000" cy="1000125"/><wp:docPr id="1" name="P"/>'
          '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="0" name="i"/><pic:cNvPicPr/></pic:nvPicPr>'
          '<pic:blipFill><a:blip r:embed="rId9"/></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="2286000" cy="1000125"/></a:xfrm></pic:spPr></pic:pic>'
          '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';
      final image = docxPages(drawing).first.ops.firstWhere(
        (op) =>
            op is DrawImageBytesOp || op is FillRectOp && op.rect.width < 400,
      );
      final rect = image is DrawImageBytesOp
          ? image.rect
          : (image as FillRectOp).rect;
      expect(rect.center.dx, closeTo(_contentLeft + _contentWidth / 2, 0.5));
    });
  });

  group('PPTX text frames', () {
    Future<List<DisplayOp>> slideOps(String shapes) async {
      final bytes = _replace('complex.pptx', {
        'ppt/slides/slide1.xml':
            '<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
            'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" '
            'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            '<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
            '$shapes</p:spTree></p:cSld></p:sld>',
      });
      final document = await const PptxParser().parse(
        PackageReader.open(bytes),
      );
      final slide = const PptxInheritance().merge(document.slides.first);
      final theme = OfficeTheme(
        colorScheme: ThemeColorScheme.defaults,
        fontScheme: ThemeFontScheme.defaults,
      );
      return const PptxLayout().layout(slide, theme).ops;
    }

    String box(String body, String paragraphs) =>
        '<p:sp><p:nvSpPr><p:cNvPr id="5" name="Text"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>'
        '<p:spPr><a:xfrm><a:off x="1270000" y="1270000"/><a:ext cx="5080000" cy="2540000"/></a:xfrm>'
        '<a:prstGeom prst="rect"/></p:spPr><p:txBody>$body<a:lstStyle/>$paragraphs</p:txBody></p:sp>';

    test('bottom anchor and insets place text at the frame bottom', () async {
      // Frame: 400 × 200 points; insets 20 points left and 10 bottom.
      final ops = await slideOps(
        box(
          '<a:bodyPr anchor="b" lIns="254000" bIns="127000"/>',
          '<a:p><a:r><a:rPr sz="2000"/><a:t>Bottom text</a:t></a:r></a:p>',
        ),
      );
      final text = ops.whereType<DrawTextRawOp>().single;
      expect(text.box.left, closeTo(20, 0.01));
      expect(text.box.top + text.box.height, closeTo(200 - 10, 0.5));
    });

    test('line breaks stay in one paragraph and spacing is applied', () async {
      final ops = await slideOps(
        box(
          '<a:bodyPr/>',
          '<a:p><a:r><a:rPr sz="1800"/><a:t>First line</a:t></a:r><a:br/><a:r><a:rPr sz="1800" b="1"/><a:t>Second</a:t></a:r></a:p>'
              '<a:p><a:pPr><a:spcBef><a:spcPts val="1200"/></a:spcBef></a:pPr><a:r><a:rPr sz="1800"/><a:t>Next</a:t></a:r></a:p>',
        ),
      );
      final texts = ops.whereType<DrawTextRawOp>().toList();
      expect(texts, hasLength(2));
      expect(texts.first.text, 'First line\nSecond');
      expect(texts.first.runs!.last.bold, isTrue);
      final gap = texts[1].box.top - (texts[0].box.top + texts[0].box.height);
      expect(gap, closeTo(12, 0.5));
    });

    test('autofit uses the stored font scale', () async {
      final ops = await slideOps(
        box(
          '<a:bodyPr><a:normAutofit fontScale="50000"/></a:bodyPr>',
          '<a:p><a:r><a:rPr sz="4000"/><a:t>Scaled</a:t></a:r></a:p>',
        ),
      );
      expect(ops.whereType<DrawTextRawOp>().single.runs!.single.fontSizePt, 20);
    });

    test('autofit without a stored scale shrinks text to fit', () async {
      final ops = await slideOps(
        box(
          '<a:bodyPr><a:normAutofit/></a:bodyPr>',
          [
            for (var i = 0; i < 14; i++)
              '<a:p><a:r><a:rPr sz="2800"/><a:t>Line $i of the list</a:t></a:r></a:p>',
          ].join(),
        ),
      );
      final texts = ops.whereType<DrawTextRawOp>().toList();
      expect(texts.first.runs!.first.fontSizePt, lessThan(28));
      expect(
        texts.last.box.top + texts.last.box.height,
        lessThanOrEqualTo(200 + 1),
      );
    });
  });

  test('the painter draws exactly what layout measured', () {
    const op = DrawTextRawOp(
      text: 'Measured text that wraps across more than one line of the box',
      box: ui.Rect.fromLTWH(0, 0, 120, 0),
      fontSizePt: 11,
      lineHeightPt: 20,
      forceLineHeight: true,
      runs: [
        TextRunSpec(
          'Measured text that wraps across more than one line of the box',
        ),
      ],
    );
    final paragraph = buildTextParagraph(op);
    final lines = paragraph.computeLineMetrics();
    expect(lines.length, greaterThan(1));
    for (final line in lines) {
      expect(line.height, closeTo(20, 0.01));
    }
    paragraph.dispose();
    expect(utf8.encode('ok'), isNotEmpty);
  });
}
