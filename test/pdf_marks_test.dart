import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/documents/data/document_notes.dart';
import 'package:porta/features/pdf/pdf_marks.dart';

const _sample = 'test/fixtures/documents/sample.pdf';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PdfDocument document;
  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
    document = await PdfDocument.openFile(_sample);
  });
  tearDownAll(() => document.dispose());

  Future<PdfPageTextRange> wholePage(int index) async {
    final text = await document.pages[index].loadStructuredText();
    return PdfPageTextRange(
      pageText: text,
      start: 0,
      end: text.fullText.length,
    );
  }

  group('marksFromRanges', () {
    test('makes one mark per page with rectangles inside the page', () async {
      final marks = marksFromRanges(MarkKind.highlight, [
        await wholePage(0),
        await wholePage(1),
      ]);
      expect(marks.map((mark) => mark.page), [1, 2]);
      final page = document.pages[0];
      for (final mark in marks) {
        expect(mark.rects, isNotEmpty);
        for (final rect in mark.rects) {
          expect(rect.left, lessThan(rect.right));
          expect(rect.bottom, lessThan(rect.top));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(page.width + 1));
        }
      }
      expect(marks[0].excerpt, contains('First page'));
      expect(marks[1].excerpt, contains('Orchid search phrase'));
    });

    test('keeps a note and the order of the pages', () async {
      final marks = marksFromRanges(MarkKind.note, [
        await wholePage(1),
      ], note: 'check this');
      expect(marks.single.page, 2);
      expect(marks.single.note, 'check this');
      expect(marks.single.kind, MarkKind.note);
    });
  });

  group('paintDocumentMarks', () {
    Future<List<int>> pixel(MarkKind kind, Offset at) async {
      final page = document.pages[0];
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      // Page units: a box from x 100..200, y 690..710 (bottom-left origin).
      paintDocumentMarks(
        canvas,
        Rect.fromLTWH(0, 0, page.width, page.height),
        page,
        [
          DocumentMark(
            kind: kind,
            page: 1,
            rects: const [MarkRect(100, 710, 200, 690)],
          ),
        ],
      );
      final image = await recorder.endRecording().toImage(
        page.width.ceil(),
        page.height.ceil(),
      );
      final data = (await image.toByteData())!;
      final offset = ((at.dy.round() * image.width) + at.dx.round()) * 4;
      return [for (var i = 0; i < 4; i++) data.getUint8(offset + i)];
    }

    // y 700 in page units is (height - 700) from the top.
    Offset inside() => Offset(150, document.pages[0].height - 700);

    test('a highlight tints the box and nothing around it', () async {
      final tint = await pixel(MarkKind.highlight, inside());
      expect(tint[3], greaterThan(60), reason: 'semi-transparent yellow');
      expect(tint[0], greaterThan(tint[2]), reason: 'yellow, not blue');
      final outside = await pixel(
        MarkKind.highlight,
        Offset(150, document.pages[0].height - 600),
      );
      expect(outside[3], 0);
    });

    test('a note is blue, and underline and strike draw only a line', () async {
      final note = await pixel(MarkKind.note, inside());
      expect(note[2], greaterThan(note[0]), reason: 'blue');
      final middle = await pixel(MarkKind.underline, inside());
      expect(middle[3], 0, reason: 'an underline leaves the text area clear');
      final struck = await pixel(MarkKind.strike, inside());
      expect(
        struck[3],
        greaterThan(100),
        reason: 'a strike crosses the middle',
      );
    });
  });
}
