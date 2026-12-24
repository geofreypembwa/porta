import 'dart:io';

import 'package:archive/archive.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/convert/convert_actions.dart';
import 'package:porta/features/convert/document_plans.dart';
import 'package:porta/features/convert/pdf_plan.dart';
import 'package:porta/features/files/file_printing.dart';
import 'package:porta/features/office/office_text.dart';

const _channel = MethodChannel('porta/file_picker');

Uint8List _fixture(String name) =>
    File('test/fixtures/office/$name').readAsBytesSync();

List<T> _blocks<T extends PdfBlock>(PdfPlan plan) =>
    plan.blocks.whereType<T>().toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];
  late Directory directory;

  void answer(Object? Function(MethodCall call) reply) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return reply(call);
        });
  }

  setUp(() {
    calls.clear();
    directory = Directory.systemTemp.createTempSync('porta-convert-');
    debugConvertAvailable = true;
    debugPrintAvailable = true;
  });

  tearDown(() {
    debugConvertAvailable = null;
    debugPrintAvailable = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    directory.deleteSync(recursive: true);
  });

  group('which files can be made into a PDF', () {
    test('Word, sheets, tables, slides, text and pictures', () {
      expect(ConvertKind.of('docx'), ConvertKind.word);
      expect(ConvertKind.of('XLSX'), ConvertKind.sheet);
      expect(ConvertKind.of('csv'), ConvertKind.table);
      expect(ConvertKind.of('tsv'), ConvertKind.table);
      expect(ConvertKind.of('pptx'), ConvertKind.slides);
      expect(ConvertKind.of('txt'), ConvertKind.text);
      expect(ConvertKind.of('png'), ConvertKind.image);
    });

    test('not a PDF, not older Office files and not media', () {
      for (final extension in ['pdf', 'doc', 'xls', 'ppt', 'mp3', null]) {
        expect(ConvertKind.of(extension), isNull, reason: '$extension');
        expect(canConvert(extension), isFalse, reason: '$extension');
      }
    });

    test('each kind says what the PDF keeps', () {
      for (final kind in ConvertKind.values) {
        expect(kind.keeps, isNotEmpty, reason: kind.name);
      }
      expect(ConvertKind.word.keeps, contains('Pictures'));
    });

    test('only where the phone can lay pages out, and not for huge files', () {
      expect(canConvert('docx'), isTrue);
      expect(canConvert('docx', byteLength: maxConvertBytes + 1), isFalse);
      debugConvertAvailable = false;
      expect(canConvert('docx'), isFalse);
    });
  });

  group('the plan sent to the phone', () {
    test('every block becomes plain data', () {
      final plan = PdfPlan([
        const HeadingBlock('Title', level: 9),
        const ParagraphBlock('Item', bullet: true),
        const MonoBlock('code'),
        const TableBlock(
          [
            ['a', 'b'],
          ],
          weights: [1, 2],
          header: true,
        ),
        ImageBlock(Uri.file('/a.png')),
        const BreakBlock(),
      ], landscape: true);
      expect(plan.toMap(), {
        'landscape': true,
        'blocks': [
          {'type': 'heading', 'level': 3, 'text': 'Title'},
          {'type': 'paragraph', 'text': 'Item', 'bullet': true},
          {'type': 'mono', 'text': 'code'},
          {
            'type': 'table',
            'rows': [
              ['a', 'b'],
            ],
            'weights': [1.0, 2.0],
            'header': true,
          },
          {'type': 'image', 'uri': 'file:///a.png'},
          {'type': 'break'},
        ],
      });
    });

    test('composePdf returns the phone’s bytes and nothing else', () async {
      answer((_) => Uint8List.fromList([0x25, 0x50, 0x44, 0x46]));
      final bytes = await composePdf(const PdfPlan([MonoBlock('x')]));
      expect(bytes, [0x25, 0x50, 0x44, 0x46]);
      expect(calls.single.method, 'composePdf');
      expect((calls.single.arguments as Map).keys, ['plan']);
    });

    test('a refusal from the phone keeps its reason', () async {
      answer(
        (_) => throw PlatformException(
          code: 'compose_failed',
          message: 'That is more than 2000 pages, so no PDF was made.',
        ),
      );
      await expectLater(
        composePdf(const PdfPlan([MonoBlock('x')])),
        throwsA(
          isA<PdfConversionException>().having(
            (e) => e.message,
            'message',
            contains('2000 pages'),
          ),
        ),
      );
    });

    test('no bytes, or no phone support, is an error with a reason', () async {
      answer((_) => Uint8List(0));
      await expectLater(
        composePdf(const PdfPlan([MonoBlock('x')])),
        throwsA(isA<PdfConversionException>()),
      );
      debugConvertAvailable = false;
      await expectLater(
        composePdf(const PdfPlan([MonoBlock('x')])),
        throwsA(isA<PdfConversionException>()),
      );
    });
  });

  group('plans for each kind of file', () {
    test('Word keeps headings, paragraphs and lists, in order', () {
      final plan = wordPlan(_fixture('simple.docx'));
      final text = [
        for (final block in plan.blocks)
          switch (block) {
            HeadingBlock(:final text) => text,
            ParagraphBlock(:final text) => text,
            _ => '',
          },
      ].join('\n');
      expect(text, contains('Porta Simple Word'));
      expect(text, contains('Offline evidence'));
      expect(plan.landscape, isFalse);
    });

    test('a Word file with no text is refused with a reason', () {
      expect(
        () => wordPlan(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<PdfConversionException>()),
      );
    });

    test('slides are one landscape page each, with the title first', () {
      final plan = slidesPlan(_fixture('simple.pptx'));
      expect(plan.landscape, isTrue);
      final headings = _blocks<HeadingBlock>(plan);
      expect(headings.first.text, 'Porta Simple Slides');
      expect(
        _blocks<ParagraphBlock>(plan).map((p) => p.text),
        contains('Offline slide evidence'),
      );
      expect(_blocks<ParagraphBlock>(plan).every((p) => p.bullet), isTrue);
    });

    test('every slide but the first starts a new page', () {
      final bytes = _fixture('complex.pptx');
      final plan = slidesPlan(bytes);
      final slides = readSlideTexts(bytes).length;
      expect(slides, greaterThan(1), reason: 'the fixture has several slides');
      expect(_blocks<BreakBlock>(plan), hasLength(slides - 1));
      expect(plan.blocks.first, isA<HeadingBlock>());
      expect(plan.blocks.last, isNot(isA<BreakBlock>()));
    });

    test('a sheet is a heading and a table of the shown values', () async {
      final plan = await sheetPlan(_fixture('simple.xlsx'));
      expect(_blocks<HeadingBlock>(plan).single.text, 'Overview');
      final table = _blocks<TableBlock>(plan).single;
      expect(table.header, isFalse);
      expect(
        table.rows.any((row) => row.contains('North') && row.contains('12')),
        isTrue,
      );
      expect(table.weights, hasLength(table.rows.first.length));
    });

    test('hidden rows and columns are left out of a sheet', () async {
      final archive = ZipDecoder().decodeBytes(_fixture('simple.xlsx'));
      final changed = Archive();
      for (final file in archive) {
        if (file.name == 'xl/worksheets/sheet1.xml') {
          final xml = String.fromCharCodes(file.content as List<int>)
              .replaceFirst('<row r="2">', '<row r="2" hidden="1">')
              .replaceFirst(
                '<cols>',
                '<cols><col min="2" max="2" hidden="1" width="9" customWidth="1"/>',
              );
          changed.addFile(ArchiveFile.string(file.name, xml));
        } else {
          changed.addFile(ArchiveFile(file.name, file.size, file.content));
        }
      }
      final plan = await sheetPlan(
        Uint8List.fromList(ZipEncoder().encode(changed)),
      );
      expect(_blocks<TableBlock>(plan).single.rows, [
        ['Porta Simple Excel'],
        ['South'],
      ]);
    });

    test('a CSV is one table with a header row', () async {
      final plan = await tablePlan(
        Uint8List.fromList('name,qty\nbolt,3\nnut,"4,5"\n'.codeUnits),
        extension: 'csv',
      );
      final table = _blocks<TableBlock>(plan).single;
      expect(table.header, isTrue);
      expect(table.rows, [
        ['name', 'qty'],
        ['bolt', '3'],
        ['nut', '4,5'],
      ]);
      expect(plan.landscape, isFalse);
    });

    test('a wide table goes on landscape pages', () async {
      final row = List.generate(8, (i) => 'c$i').join(',');
      final plan = await tablePlan(
        Uint8List.fromList('$row\n$row\n'.codeUnits),
        extension: 'csv',
      );
      expect(plan.landscape, isTrue);
    });

    test('a long table is cut with a line that says so', () async {
      final rows = StringBuffer('a,b\n');
      for (var i = 0; i < maxSheetRows + 10; i++) {
        rows.writeln('$i,x');
      }
      final plan = await tablePlan(
        Uint8List.fromList(rows.toString().codeUnits),
        extension: 'csv',
      );
      expect(_blocks<TableBlock>(plan).single.rows, hasLength(maxSheetRows));
      expect(
        _blocks<ParagraphBlock>(plan).single.text,
        contains('first $maxSheetRows rows'),
      );
    });

    test('text is kept as written and empty text is refused', () {
      final plan = textPlan(Uint8List.fromList('a\n  b\n'.codeUnits));
      expect(_blocks<MonoBlock>(plan).single.text, 'a\n  b\n');
      expect(
        () => textPlan(Uint8List.fromList('  \n'.codeUnits)),
        throwsA(isA<PdfConversionException>()),
      );
    });

    test('a file over the size limit is refused before it is read', () async {
      final big = File('${directory.path}/big.txt')
        ..createSync()
        ..writeAsBytesSync([]);
      final handle = big.openSync(mode: FileMode.append)
        ..truncateSync(maxConvertBytes + 1);
      handle.closeSync();
      await expectLater(
        planFor(big, ConvertKind.text),
        throwsA(
          isA<PdfConversionException>().having(
            (e) => e.message,
            'message',
            contains('too large'),
          ),
        ),
      );
    });

    test('a picture is named by its location, not read here', () async {
      final picture = File('${directory.path}/p.png')..writeAsBytesSync([1]);
      final plan = await planFor(picture, ConvertKind.image);
      expect(_blocks<ImageBlock>(plan).single.reference, picture.uri);
    });
  });

  group('convertToPdf', () {
    File write(String name, String content) =>
        File('${directory.path}/$name')..writeAsStringSync(content);

    final pdf = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d]);

    test('saves a new PDF beside the file and leaves the file alone', () async {
      answer((_) => pdf);
      final original = write('letter.txt', 'Dear reader');
      final saved = await convertToPdf(original.uri, name: 'letter.txt');
      expect(File.fromUri(saved).path, '${directory.path}/letter.pdf');
      expect(File.fromUri(saved).readAsBytesSync(), pdf);
      expect(original.readAsStringSync(), 'Dear reader');
      final plan = (calls.single.arguments as Map)['plan'] as Map;
      expect((plan['blocks'] as List).single, {
        'type': 'mono',
        'text': 'Dear reader',
      });
    });

    test('never overwrites a file that has the name', () async {
      answer((_) => pdf);
      final original = write('letter.txt', 'Dear reader');
      final taken = write('letter.pdf', 'precious');
      final saved = await convertToPdf(original.uri, name: 'letter.txt');
      expect(File.fromUri(saved).path, isNot(taken.path));
      expect(saved.pathSegments.last, startsWith('letter (copy)'));
      expect(taken.readAsStringSync(), 'precious');
    });

    test('saves nothing when the phone cannot lay the pages out', () async {
      answer(
        (_) => throw PlatformException(code: 'compose_failed', message: 'No.'),
      );
      final original = write('letter.txt', 'Dear reader');
      await expectLater(
        convertToPdf(original.uri, name: 'letter.txt'),
        throwsA(isA<PdfConversionException>()),
      );
      expect(directory.listSync().map((e) => e.path.split('/').last), [
        'letter.txt',
      ]);
    });

    test('says why a type or a picker file cannot be converted', () async {
      answer((_) => pdf);
      final song = write('song.mp3', 'x');
      await expectLater(
        convertToPdf(song.uri, name: 'song.mp3'),
        throwsA(isA<PdfConversionException>()),
      );
      await expectLater(
        convertToPdf(Uri.parse('content://docs/1'), name: 'letter.txt'),
        throwsA(
          isA<PdfConversionException>().having(
            (e) => e.message,
            'message',
            contains('system picker'),
          ),
        ),
      );
      expect(calls, isEmpty);
    });
  });

  group('printDocumentFile', () {
    test('text goes straight to the printer', () async {
      answer((_) => true);
      final note = File('${directory.path}/a.txt')..writeAsStringSync('hi');
      expect(
        await printDocumentFile(note.uri, name: 'a.txt', extension: 'txt'),
        isTrue,
      );
      expect(calls.single.method, 'printFile');
      expect((calls.single.arguments as Map)['kind'], 'text');
    });

    test('a Word file is laid out first and printed from memory', () async {
      answer((_) => true);
      final doc = File('${directory.path}/a.docx')
        ..writeAsBytesSync(_fixture('simple.docx'));
      expect(
        await printDocumentFile(doc.uri, name: 'a.docx', extension: 'docx'),
        isTrue,
      );
      expect(calls.single.method, 'printPlan');
      final arguments = calls.single.arguments as Map;
      expect(arguments['name'], 'a.docx');
      expect(
        (arguments['plan'] as Map)['blocks'],
        contains(containsPair('text', 'Porta Simple Word')),
      );
    });

    test('a layout failure is explained, and nothing is printed', () async {
      answer((_) => true);
      final doc = File('${directory.path}/a.docx')..writeAsBytesSync([1, 2]);
      await expectLater(
        printDocumentFile(doc.uri, name: 'a.docx', extension: 'docx'),
        throwsA(isA<PdfConversionException>()),
      );
      expect(calls, isEmpty);
    });

    test('a type that cannot be printed is not sent anywhere', () async {
      answer((_) => true);
      expect(
        await printDocumentFile(
          Uri.file('/a.mp3'),
          name: 'a.mp3',
          extension: 'mp3',
        ),
        isFalse,
      );
      expect(calls, isEmpty);
    });
  });
}
