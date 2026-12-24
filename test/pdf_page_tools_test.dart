import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/files/file_operations.dart';
import 'package:porta/features/pdf/pdf_page_tools.dart';

const _sample = 'test/fixtures/documents/sample.pdf';
const _protected = 'test/fixtures/documents/protected.pdf';

Future<PdfDocument> _open(Uint8List bytes) =>
    PdfDocument.openData(bytes, sourceName: 'result');

Future<String> _text(PdfDocument document, int index) async =>
    (await document.pages[index].loadText())?.fullText ?? '';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
  });

  group('PdfPageTools', () {
    test('extracts chosen pages in the order given', () async {
      final bytes = await PdfPageTools.build([
        const PdfPageChoice(_sample, 2),
        const PdfPageChoice(_sample, 1),
      ]);
      final result = await _open(bytes);
      try {
        expect(result.pages, hasLength(2));
        expect(await _text(result, 0), contains('Orchid search phrase'));
        expect(await _text(result, 1), isNot(contains('Orchid')));
      } finally {
        await result.dispose();
      }
    });

    test('keeps one page, turns pages and merges different files', () async {
      final single = await _open(
        await PdfPageTools.build([const PdfPageChoice(_sample, 2)]),
      );
      expect(single.pages, hasLength(1));
      await single.dispose();

      final turned = await _open(
        await PdfPageTools.build([
          const PdfPageChoice(_sample, 1, quarterTurns: 1),
        ]),
      );
      expect(turned.pages.single.rotation, PdfPageRotation.clockwise90);
      await turned.dispose();

      final directory = await Directory.systemTemp.createTemp('porta-merge');
      addTearDown(() => directory.delete(recursive: true));
      final copy = '${directory.path}/second.pdf';
      await File(_sample).copy(copy);
      final merged = await _open(
        await PdfPageTools.build([
          const PdfPageChoice(_sample, 1),
          PdfPageChoice(copy, 1),
          PdfPageChoice(copy, 2),
        ]),
      );
      expect(merged.pages, hasLength(3));
      await merged.dispose();
    });

    test('the sources are left exactly as they were', () async {
      final before = await File(_sample).readAsBytes();
      await PdfPageTools.build([
        const PdfPageChoice(_sample, 2, quarterTurns: 2),
      ]);
      expect(await File(_sample).readAsBytes(), before);
    });

    test('refuses empty choices, missing pages and protected PDFs', () async {
      await expectLater(
        PdfPageTools.build(const []),
        throwsA(isA<PdfToolException>()),
      );
      await expectLater(
        PdfPageTools.build([const PdfPageChoice(_sample, 9)]),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('does not exist'),
          ),
        ),
      );
      await expectLater(
        PdfPageTools.build([const PdfPageChoice(_protected, 1)]),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('protected'),
          ),
        ),
      );
    });

    test('merges whole files in the order given', () async {
      expect(await PdfPageTools.pageCount(_sample), 2);
      final merged = await _open(await PdfPageTools.merge([_sample, _sample]));
      try {
        expect(merged.pages, hasLength(4));
      } finally {
        await merged.dispose();
      }
      await expectLater(
        PdfPageTools.merge([_sample, _protected]),
        throwsA(isA<PdfToolException>()),
      );
    });

    test('describes pages for a file name', () {
      expect(PdfPageTools.describePages([3]), 'page 3');
      expect(PdfPageTools.describePages([4, 2, 3, 7]), 'pages 2-4, 7');
      expect(PdfPageTools.describePages([1, 3, 5]), 'pages 1, 3, 5');
    });
  });

  group('FileOperations.saveNewNextTo', () {
    late Directory directory;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('porta-save');
    });
    tearDown(() => directory.delete(recursive: true));

    test('writes beside the original and never overwrites', () async {
      final original = File('${directory.path}/report.pdf');
      await original.writeAsBytes([1, 2, 3]);
      final first = await FileOperations.saveNewNextTo(
        original.uri,
        'report (pages 1).pdf',
        Uint8List.fromList([9, 9]),
      );
      final second = await FileOperations.saveNewNextTo(
        original.uri,
        'report (pages 1).pdf',
        Uint8List.fromList([8]),
      );
      expect(first.toFilePath(), endsWith('report (pages 1).pdf'));
      expect(second.toFilePath(), endsWith('report (pages 1) (copy).pdf'));
      expect(await File.fromUri(first).readAsBytes(), [9, 9]);
      expect(await File.fromUri(second).readAsBytes(), [8]);
      expect(await original.readAsBytes(), [1, 2, 3]);
    });

    test('refuses bad names and files it cannot reach by path', () async {
      final original = File('${directory.path}/a.pdf')..writeAsBytesSync([1]);
      await expectLater(
        FileOperations.saveNewNextTo(original.uri, 'a/../b.pdf', Uint8List(1)),
        throwsA(isA<FileOperationException>()),
      );
      await expectLater(
        FileOperations.saveNewNextTo(
          Uri.parse('content://x/doc'),
          'a.pdf',
          Uint8List(1),
        ),
        throwsA(
          isA<FileOperationException>().having(
            (e) => e.failure,
            'failure',
            FileOperationFailure.unsupported,
          ),
        ),
      );
      expect(directory.listSync(), hasLength(1));
    });
  });
}
