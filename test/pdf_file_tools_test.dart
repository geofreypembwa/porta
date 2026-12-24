import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/pdf/pdf_file_tools.dart';
import 'package:porta/features/pdf/pdf_page_tools.dart';

const _sample = 'test/fixtures/documents/sample.pdf';
const _protected = 'test/fixtures/documents/protected.pdf';
const _channel = MethodChannel('porta/file_picker');

/// A valid 1 x 1 pixel JPEG, standing in for a drawn page.
final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////'
  '////////////////////////////////////////////////////////////wgALCAABAAEB'
  'AREA/8QAFBABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQABPxA=',
);

const _blankPdf =
    '%PDF-1.4\n'
    '1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n'
    '2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n'
    '3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>endobj\n'
    'trailer<</Root 1 0 R>>\n'
    '%%EOF\n';

Future<PdfDocument> _open(Uri file) => PdfDocument.openFile(file.toFilePath());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Uri sample;
  final calls = <MethodCall>[];

  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
  });

  setUp(() {
    calls.clear();
    directory = Directory.systemTemp.createTempSync('porta-pdf-tools-');
    sample = File('${directory.path}/sample.pdf').uri;
    File(_sample).copySync(sample.toFilePath());
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    directory.deleteSync(recursive: true);
  });

  List<String> names() =>
      directory.listSync().map((e) => e.path.split('/').last).toList()..sort();

  group('which pages were chosen', () {
    test('reads pages and ranges, each group on its own', () {
      expect(parsePageGroups('1-3, 5', 9), [
        [1, 2, 3],
        [5],
      ]);
      expect(parsePageGroups(' 2 – 3 ,7', 9), [
        [2, 3],
        [7],
      ]);
    });

    test('says what is wrong in words', () {
      void bad(String text, String reason) => expect(
        () => parsePageGroups(text, 5),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains(reason),
          ),
        ),
        reason: text,
      );
      bad('', 'Type the pages');
      bad('abc', 'not a page');
      bad('3-1', 'not a valid range');
      bad('0', 'not a valid range');
      bad('4-9', 'only 5 pages');
    });

    test('every N pages gives whole groups and a shorter last one', () {
      expect(everyNPages(5, 2), [
        [1, 2],
        [3, 4],
        [5],
      ]);
      expect(everyNPages(3, 10), [
        [1, 2, 3],
      ]);
      expect(() => everyNPages(3, 0), throwsA(isA<PdfToolException>()));
    });
  });

  group('split', () {
    test('saves a new PDF for each group and leaves the original', () async {
      final before = File.fromUri(sample).readAsBytesSync();
      final saved = await PdfFileTools.split(sample, [
        [1],
        [2],
      ]);
      expect(saved.map((u) => u.pathSegments.last), [
        'sample (page 1).pdf',
        'sample (page 2).pdf',
      ]);
      final second = await _open(saved[1]);
      try {
        expect(second.pages, hasLength(1));
        expect(
          (await second.pages.single.loadText())?.fullText,
          contains('Orchid'),
        );
      } finally {
        await second.dispose();
      }
      expect(File.fromUri(sample).readAsBytesSync(), before);
    });

    test('a second split never overwrites the first', () async {
      await PdfFileTools.split(sample, [
        [1],
      ]);
      final again = await PdfFileTools.split(sample, [
        [1],
      ]);
      expect(again.single.pathSegments.last, isNot('sample (page 1).pdf'));
      expect(
        names().where((n) => n.startsWith('sample (page 1)')),
        hasLength(2),
      );
    });

    test('a bad page saves nothing at all', () async {
      await expectLater(
        PdfFileTools.split(sample, [
          [1],
          [9],
        ]),
        throwsA(isA<PdfToolException>()),
      );
      expect(names(), ['sample.pdf']);
    });

    test('refuses a protected PDF and a picker file', () async {
      final locked = File('${directory.path}/locked.pdf')
        ..writeAsBytesSync(File(_protected).readAsBytesSync());
      await expectLater(
        PdfFileTools.split(locked.uri, [
          [1],
        ]),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('protected'),
          ),
        ),
      );
      await expectLater(
        PdfFileTools.split(Uri.parse('content://docs/1'), [
          [1],
        ]),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('system picker'),
          ),
        ),
      );
    });

    test('limits how many files one split makes', () async {
      await expectLater(
        PdfFileTools.split(sample, [
          for (var i = 0; i <= maxSplitParts; i++) [1],
        ]),
        throwsA(isA<PdfToolException>()),
      );
      expect(names(), ['sample.pdf']);
    });
  });

  group('pages as pictures', () {
    test('saves a PNG for each page, named by page number', () async {
      final saved = await PdfFileTools.pagesToPictures(sample, [1, 2]);
      expect(saved.map((u) => u.pathSegments.last), [
        'sample page 1.png',
        'sample page 2.png',
      ]);
      for (final file in saved) {
        final bytes = File.fromUri(file).readAsBytesSync();
        expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4e, 0x47]);
        expect(bytes.length, greaterThan(500));
      }
    });

    test('a page that does not exist saves nothing more', () async {
      await expectLater(
        PdfFileTools.pagesToPictures(sample, [9]),
        throwsA(isA<PdfToolException>()),
      );
      expect(names(), ['sample.pdf']);
    });
  });

  group('text', () {
    test('saves the text of every page with a line between pages', () async {
      final saved = await PdfFileTools.extractText(sample);
      expect(saved.pathSegments.last, 'sample.txt');
      final text = File.fromUri(saved).readAsStringSync();
      expect(text, contains('Orchid search phrase'));
      expect(text, contains('--- Page 2 ---'));
    });

    test('a PDF with no text says so and saves nothing', () async {
      final blank = File('${directory.path}/blank.pdf')
        ..writeAsStringSync(_blankPdf);
      await expectLater(
        PdfFileTools.extractText(blank.uri),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('may be a scan'),
          ),
        ),
      );
      expect(names(), ['blank.pdf', 'sample.pdf']);
    });
  });

  group('a smaller copy', () {
    void pages(Object? Function(MethodCall call) reply) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            calls.add(call);
            return reply(call);
          });
    }

    List<Map<String, Object?>> rendered(int count, {int padding = 0}) => [
      for (var i = 0; i < count; i++)
        {
          'jpeg': Uint8List.fromList([..._jpeg, ...List.filled(padding, 0)]),
          'width': 595.0,
          'height': 842.0,
        },
    ];

    test('asks the phone to draw the pages and saves a new PDF', () async {
      pages((_) => rendered(2));
      final before = File.fromUri(sample).readAsBytesSync();
      final result = await PdfFileTools.shrink(
        sample,
        level: ShrinkLevel.smallest,
      );
      expect(result.saved.pathSegments.last, 'sample (smaller).pdf');
      expect(result.after, lessThan(result.before));
      final arguments = calls.single.arguments as Map;
      expect(arguments['dpi'], ShrinkLevel.smallest.dpi);
      expect(arguments['quality'], ShrinkLevel.smallest.quality);
      final copy = await _open(result.saved);
      try {
        expect(copy.pages, hasLength(2));
      } finally {
        await copy.dispose();
      }
      expect(File.fromUri(sample).readAsBytesSync(), before);
    });

    test('saves nothing when the copy would not be clearly smaller', () async {
      pages((_) => rendered(2, padding: 20000));
      await expectLater(
        PdfFileTools.shrink(sample),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('not be clearly smaller'),
          ),
        ),
      );
      expect(names(), ['sample.pdf']);
    });

    test('keeps the phone’s reason, for example a protected PDF', () async {
      pages(
        (_) => throw PlatformException(
          code: 'compose_failed',
          message: 'A protected PDF cannot be changed.',
        ),
      );
      await expectLater(
        PdfFileTools.shrink(sample),
        throwsA(
          isA<PdfToolException>().having(
            (e) => e.message,
            'message',
            contains('protected'),
          ),
        ),
      );
      expect(names(), ['sample.pdf']);
    });

    test('a device without the call says so', () async {
      await expectLater(
        PdfFileTools.shrink(sample),
        throwsA(isA<PdfToolException>()),
      );
    });
  });
}
