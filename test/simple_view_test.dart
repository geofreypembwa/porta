import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show Archive, ArchiveFile, ZipEncoder;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/document_content.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/documents/simple/compound_file.dart';
import 'package:porta/features/documents/simple/ods_reader.dart';
import 'package:porta/features/documents/simple/package_text.dart';
import 'package:porta/features/documents/simple/rtf_text.dart';
import 'package:porta/features/documents/simple/slide_text.dart';
import 'package:porta/features/documents/simple/word_text.dart';
import 'package:porta/features/documents/simple/xls_reader.dart';
import 'package:porta/features/documents/spreadsheet/open_workbook.dart';
import 'package:porta/features/documents/spreadsheet/sheet_model.dart';
import 'package:porta/features/documents/text_format.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

// The files here were saved by LibreOffice.
const _fixtures = 'test/fixtures/simple';

Uint8List _file(String name) => File('$_fixtures/$name').readAsBytesSync();

Uint8List _zip(Map<String, String> parts) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in parts.entries) {
    archive.addFile(ArchiveFile.string(key, value));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

Uint8List _letter() => File('$_fixtures/letter.doc').readAsBytesSync();
Uint8List _book() => File('$_fixtures/book.xls').readAsBytesSync();
Uint8List _deck() => Uint8List.fromList(
  gzip.decode(File('$_fixtures/deck.ppt.gz').readAsBytesSync()),
);

/// A compound file of the [streams], each laid in whole sectors.
Uint8List compound(Map<String, List<int>> streams) {
  const size = 512;
  final fat = Uint32List(128)..fillRange(0, 128, 0xffffffff);
  fat[0] = 0xfffffffd; // The table itself.
  fat[1] = 0xfffffffe; // The directory.
  final starts = <int>[];
  var next = 2;
  for (final data in streams.values) {
    starts.add(next);
    final count = max(1, (data.length + size - 1) ~/ size);
    for (var i = 0; i < count; i++) {
      fat[next + i] = i == count - 1 ? 0xfffffffe : next + i + 1;
    }
    next += count;
  }
  final out = Uint8List((next + 1) * size);
  final view = ByteData.sublistView(out);
  void u32(int at, int value) => view.setUint32(at, value, Endian.little);
  void u16(int at, int value) => view.setUint16(at, value, Endian.little);
  out.setAll(0, [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]);
  u16(0x1e, 9);
  u16(0x20, 6);
  u32(0x2c, 1);
  u32(0x30, 1);
  u32(0x38, 0); // No stream is small.
  u32(0x3c, 0xfffffffe);
  u32(0x44, 0xfffffffe);
  u32(0x4c, 0);
  for (var i = 0; i < 128; i++) {
    u32(size + i * 4, fat[i]);
  }
  void entry(
    int index,
    String name,
    int type, {
    int start = 0,
    int length = 0,
  }) {
    final at = size * 2 + index * 128;
    for (var i = 0; i < name.length; i++) {
      u16(at + i * 2, name.codeUnitAt(i));
    }
    u16(at + 0x40, (name.length + 1) * 2);
    out[at + 0x42] = type;
    u32(at + 0x44, 0xffffffff);
    u32(at + 0x48, 0xffffffff);
    u32(at + 0x4c, 0xffffffff);
    u32(at + 0x74, start);
    u32(at + 0x78, length);
  }

  entry(0, 'Root Entry', 5);
  u32(size * 2 + 0x4c, 1);
  var index = 1;
  for (final MapEntry(key: name, value: data) in streams.entries) {
    entry(index, name, 2, start: starts[index - 1], length: data.length);
    if (index < streams.length) u32(size * 2 + index * 128 + 0x48, index + 1);
    out.setAll((starts[index - 1] + 1) * size, data);
    index++;
  }
  return out;
}

List<int> _u16(int v) => [v & 0xff, v >> 8 & 0xff];
List<int> _u32(int v) => [..._u16(v & 0xffff), ..._u16(v >> 16)];
List<int> _record(int type, List<int> data) => [
  ..._u16(type),
  ..._u16(data.length),
  ...data,
];

/// A Word 6 document holding [text].
Uint8List _word6(String text, {int flags = 0}) {
  final stream = Uint8List(0x200 + text.length);
  stream.setAll(0, _u16(0xa5dc));
  stream.setAll(2, _u16(101));
  stream.setAll(10, _u16(flags));
  stream.setAll(0x18, _u32(0x200));
  stream.setAll(0x1c, _u32(stream.length));
  stream.setAll(0x200, latin1.encode(text));
  return compound({'WordDocument': stream});
}

/// An Excel 95 workbook with one sheet.
Uint8List _excel95(List<List<int>> cells, {bool protected = false}) {
  final bof = _record(0x0809, [..._u16(0x0500), ..._u16(5), 0, 0, 0, 0]);
  const name = 'Old';
  List<int> globals(int offset) => [
    ...bof,
    if (protected) ..._record(0x002f, [0, 0]),
    ..._record(0x041e, [..._u16(164), 5, ...latin1.encode('0.000')]),
    ..._record(0x00e0, [0, 0, ..._u16(0), 0, 0]),
    ..._record(0x00e0, [0, 0, ..._u16(164), 0, 0]),
    ..._record(0x0085, [..._u32(offset), 0, 0, name.length, ...name.codeUnits]),
    ..._record(0x000a, const []),
  ];
  return compound({
    'Book': [
      ...globals(globals(0).length),
      ...bof,
      for (final cell in cells) ...cell,
      ..._record(0x000a, const []),
    ],
  });
}

void main() {
  Matcher problem(SimpleViewProblem expected) => throwsA(
    isA<SimpleViewException>().having((e) => e.problem, 'problem', expected),
  );

  test('the words of a DOC, with tables and field results', () {
    final text = wordText(_letter());
    expect(text, startsWith('Porta legacy letter\nCafé “quoted” – Тест 東京\n'));
    expect(text, contains('a1\tb1\na2\tb2\n'));
    expect(text, contains('Page 1 end'));
    expect(text, isNot(contains('PAGE')));
    expect(text, endsWith('The very last line'));
  });

  test('the words of a PPT, slide by slide', () {
    final text = slideText(_deck());
    expect(
      text,
      'Slide 1\nFirst slide title\nPoint Тест 東京\n\n'
      'Slide 2\nSecond slide words\n\n'
      'Slide 3\nPlaceholder title\nBullet one\nBullet two',
    );
  });

  test('the sheets of an XLS, with numbers shown as formatted', () async {
    final workbook = await openWorkbook(_book());
    expect(workbook.visibleSheets.map((s) => s.name), ['Figures Тест', 'Many']);
    final sheet = await workbook.readSheet(workbook.visibleSheets.first);
    String at(String address) {
      final (row, column) = parseCellAddress(address)!;
      return sheet.cell(row, column)?.text ?? '';
    }

    expect(
      [for (var row = 1; row <= 10; row++) '${at('A$row')}=${at('B$row')}'],
      [
        'Name=Value',
        'whole=42',
        'negative=-7',
        'fraction=3.14159265',
        'date=01/01/2025',
        'money=1,234.50 EUR',
        'yes=TRUE',
        'sum=35',
        'joined=whole!',
        'broken=#DIV/0!',
      ],
    );
    expect(sheet.merges.single.contains(10, 1), isTrue);

    // Enough shared strings to run over into further records.
    final many = await workbook.readSheet(workbook.visibleSheets.last);
    for (var i = 0; i < 600; i++) {
      final word = i % 3 == 0 ? 'Ünï ' : 'plain ';
      expect(
        many.cell(i, 0)!.text,
        'shared string number $i ${word * (1 + i % 7)}',
      );
    }
  });

  test('number and date columns are wide enough to be read', () async {
    for (final name in ['book.xls', 'book.ods']) {
      final workbook = await openWorkbook(_file(name));
      final sheet = await workbook.readSheet(workbook.visibleSheets.first);
      // "01/01/2025" and "1,234.50 EUR" stand in the second column.
      expect(sheet.columnWidths[1], greaterThanOrEqualTo(12 * 8), reason: name);
    }
  });

  testWidgets('a taken-out text says that it is a simple view', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentScreen(
          file: memorySelection('letter.doc', _letter()),
          format: TextFormat.word97,
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('Simple view'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  test('a cell limit shows the first cells and says so', () async {
    final workbook = await openWorkbook(_book(), maxCells: 5);
    final sheet = await workbook.readSheet(workbook.visibleSheets.first);
    expect(sheet.cells, hasLength(5));
    expect(sheet.partial, isTrue);
  });

  test('Word 6 and Excel 95, built by hand', () async {
    expect(
      wordText(_word6('Old \x93words\x94\rand more')),
      'Old “words”\nand more',
    );
    expect(
      () => wordText(_word6('x', flags: 0x100)),
      problem(SimpleViewProblem.protected),
    );
    expect(
      () => wordText(_word6('x', flags: 4)),
      problem(SimpleViewProblem.tooOld),
    );

    final workbook = await openWorkbook(
      _excel95([
        _record(0x0204, [0, 0, 0, 0, 0, 0, 4, 0, ...latin1.encode('café')]),
        // A packed whole number, and one in hundredths.
        _record(0x027e, [0, 0, 1, 0, 1, 0, ..._u32((1234 << 2) | 2)]),
        _record(0x027e, [
          1,
          0,
          0,
          0,
          0,
          0,
          ..._u32((-5 << 2) & 0xffffffff | 3),
        ]),
        _record(0x00bd, [
          2, 0, 0, 0, //
          0, 0, ..._u32((7 << 2) | 2), 0, 0, ..._u32((8 << 2) | 2), 1, 0,
        ]),
      ]),
    );
    final sheet = await workbook.readSheet(workbook.visibleSheets.single);
    expect(sheet.name, 'Old');
    expect(sheet.cell(0, 0)!.text, 'café');
    expect(sheet.cell(0, 1)!.text, '1234.000');
    expect(sheet.cell(1, 0)!.text, '-0.05');
    expect([sheet.cell(2, 0)!.text, sheet.cell(2, 1)!.text], ['7', '8']);

    expect(
      () => openWorkbook(_excel95([], protected: true)),
      problem(SimpleViewProblem.protected),
    );
  });

  test('hidden field instructions are left out, however nested', () {
    expect(
      wordText(_word6('a\x13 IF \x13 PAGE \x142\x15 \x14shown\x15b')),
      'ashownb',
    );
  });

  test('a number that points outside the file is damage', () {
    // A Word 97 header whose first list is longer than the document.
    final stream = Uint8List(64)
      ..setAll(0, _u16(0xa5ec))
      ..setAll(2, _u16(193))
      ..setAll(32, _u16(0xffff));
    expect(
      () => wordText(
        compound({
          'WordDocument': stream,
          '0Table': [0],
        }),
      ),
      problem(SimpleViewProblem.damaged),
    );
  });

  const slides =
      'Slide 1\nFirst slide title\nPoint Тест 東京\n\n'
      'Slide 2\nSecond slide words\n\n'
      'Slide 3\nPlaceholder title\nBullet one\nBullet two';

  test('the words of ODT, RTF and DOCM', () {
    for (final text in [
      openDocumentText(_file('letter.odt')),
      rtfText(_file('letter.rtf')),
      wordPackageText(_file('letter.docm')),
    ]) {
      expect(
        text,
        startsWith('Porta legacy letter\nCafé “quoted” – Тест 東京\n'),
      );
      expect(text, matches(RegExp(r'a1 ?\tb1')));
      // The page number is whatever the file saved for it.
      expect(text, matches(RegExp(r'Page \d end')));
      expect(text, isNot(contains('PAGE')));
      expect(text, isNot(contains('Times New Roman')));
      expect(text, endsWith('The very last line'));
    }
  });

  test('the words of ODP and PPTM, slide by slide', () {
    expect(openDocumentText(_file('deck.odp')), slides);
    expect(slidesPackageText(_file('deck.pptm')), slides);
  });

  test('the sheets of an ODS', () async {
    final workbook = await openWorkbook(_file('book.ods'));
    expect(workbook, isA<OdsWorkbook>());
    expect(workbook.visibleSheets.map((s) => s.name), ['Figures Тест', 'Many']);
    final sheet = await workbook.readSheet(workbook.visibleSheets.first);
    String at(String address) {
      final (row, column) = parseCellAddress(address)!;
      return sheet.cell(row, column)?.text ?? '';
    }

    expect(
      [at('B2'), at('B3'), at('B6'), at('B7'), at('B9'), at('B10')],
      ['42', '-7', '1,234.50 EUR', 'TRUE', 'whole!', '#DIV/0!'],
    );
    expect(sheet.cell(7, 1)!.formula, 'B2+B3');
    expect(sheet.merges.single.contains(10, 1), isTrue);
    final many = await workbook.readSheet(workbook.visibleSheets.last);
    expect(many.cell(599, 0)!.text, startsWith('shared string number 599 '));

    final few = await openWorkbook(_file('book.ods'), maxCells: 3);
    final cut = await few.readSheet(few.visibleSheets.first);
    expect(cut.cells, hasLength(3));
    expect(cut.partial, isTrue);
  });

  test('repeated and enormous rows and columns stay small', () async {
    const ns = 'xmlns:office="o" xmlns:table="t" xmlns:text="x"';
    final workbook = await openWorkbook(
      _zip({
        'content.xml':
            '<office:document-content $ns><table:table table:name="a">'
            '<table:table-row table:number-rows-repeated="1000000000">'
            '<table:table-cell table:number-columns-repeated="1000000000">'
            '<text:p>x</text:p></table:table-cell></table:table-row>'
            '<table:table-row><table:table-cell><text:p>y</text:p>'
            '</table:table-cell></table:table-row>'
            '</table:table></office:document-content>',
      }),
      maxCells: 50,
    );
    final sheet = await workbook.readSheet(workbook.visibleSheets.single);
    expect(sheet.cells, hasLength(50));
  });

  test('protected, swollen and dangerous packages are refused', () {
    const body = '<a xmlns:text="x"><text:p>hi</text:p></a>';
    expect(openDocumentText(_zip({'content.xml': body})), 'hi');
    expect(
      () => openDocumentText(
        _zip({
          'content.xml': body,
          'META-INF/manifest.xml': '<m><encryption-data/></m>',
        }),
      ),
      problem(SimpleViewProblem.protected),
    );
    expect(
      () => openDocumentText(
        _zip({'content.xml': '<!DOCTYPE a [<!ENTITY b "c">]><a/>'}),
      ),
      problem(SimpleViewProblem.damaged),
    );
    expect(
      () => openDocumentText(_zip({'content.xml': '<a>' * 200})),
      problem(SimpleViewProblem.damaged),
    );
    expect(
      () => openDocumentText(_zip({'content.xml': ' ' * (65 * 1024 * 1024)})),
      problem(SimpleViewProblem.tooLarge),
    );
    expect(
      () => openDocumentText(
        _zip({
          'content.xml':
              '<a xmlns:text="x"><text:p>'
              '${'<text:s text:c="1000"/>' * 5000}</text:p></a>',
        }),
      ),
      problem(SimpleViewProblem.tooLarge),
    );
    expect(
      () => wordPackageText(_zip({'other.xml': '<a/>'})),
      problem(SimpleViewProblem.damaged),
    );
  });

  test('RTF pictures, raw bytes and odd characters', () {
    String read(String body) => rtfText(latin1.encode('{\\rtf1 $body}'));
    expect(read(r'a{\pict 0102}{\*\unknown no}b'), 'ab');
    expect(read('a\\bin3 }}}b'), 'ab');
    expect(read(r"\uc1\u26481?\u20140\'97x \'93q\'94"), '東京x “q”');
    expect(read(r'1\{2\}3\\4\par 5\tab 6'), '1{2}3\\4\n5\t6');
    expect(
      () => rtfText(latin1.encode('{' * 2000)),
      problem(SimpleViewProblem.damaged),
    );
  });

  test('ZIP documents and RTF are routed to their simple views', () async {
    for (final (name, format) in [
      ('letter.odt', TextFormat.openText),
      ('deck.odp', TextFormat.openSlides),
      ('letter.docm', TextFormat.wordPackage),
      ('deck.pptm', TextFormat.slidesPackage),
      ('letter.rtf', TextFormat.rich),
    ]) {
      final route = await routeFile(memorySelection(name, _file(name)));
      expect((route as TextRoute).format, format, reason: name);
      final content = await DocumentContent.load(
        memorySelection(name, _file(name)),
        format,
      );
      expect(content.text, isNotEmpty);
    }
    expect(
      await routeFile(memorySelection('book.ods', _file('book.ods'))),
      isA<SpreadsheetRoute>(),
    );
    // RTF saved under a Word name.
    final doc = await routeFile(memorySelection('a.doc', _file('letter.rtf')));
    expect((doc as TextRoute).format, TextFormat.rich);
  });

  test('cut and scrambled files fail cleanly and quickly', () async {
    final readers = <String, (Uint8List, Future<void> Function(Uint8List))>{
      'doc': (_letter(), (b) async => wordText(b)),
      'ppt': (_deck(), (b) async => slideText(b)),
      'odt': (_file('letter.odt'), (b) async => openDocumentText(b)),
      'rtf': (_file('letter.rtf'), (b) async => rtfText(b)),
      'pptm': (_file('deck.pptm'), (b) async => slidesPackageText(b)),
      'xls': (
        _book(),
        (b) async {
          final workbook = await XlsWorkbook.open(b);
          for (final sheet in workbook.visibleSheets) {
            await workbook.readSheet(sheet);
          }
        },
      ),
    };
    final random = Random(7);
    for (final MapEntry(key: name, value: (bytes, read)) in readers.entries) {
      Future<void> attempt(Uint8List broken) async {
        try {
          await read(broken);
        } on SimpleViewException {
          // The expected way to fail.
        }
      }

      for (final length in [0, 8, 100, 511, 512, 513, bytes.length ~/ 2]) {
        await attempt(bytes.sublist(0, length));
      }
      // Spreadsheets cross to other isolates, which costs time each round.
      for (var round = 0; round < (name == 'xls' ? 60 : 400); round++) {
        final broken = Uint8List.fromList(bytes);
        for (var i = 0; i <= round % 6; i++) {
          broken[random.nextInt(broken.length)] = random.nextInt(256);
        }
        await attempt(broken);
      }
    }
    expect(
      () => wordText(
        compound({
          'Other': [1],
        }),
      ),
      problem(SimpleViewProblem.damaged),
    );
  });

  test(
    'old files are routed by how they begin, then by name or type',
    () async {
      final bytes = compound({
        'x': [1],
      });
      Future<FileRoute> route(String name, [String? mime]) => routeFile(
        SelectedFile(
          details: FileDetails(name: name, mimeType: mime),
          access: TestFileAccess(bytes),
        ),
      );
      for (final (name, mime, format) in [
        ('a.doc', null, TextFormat.word97),
        ('a.ppt', null, TextFormat.slides97),
        ('a.pps', null, TextFormat.slides97),
        ('shared', 'application/msword', TextFormat.word97),
      ]) {
        expect((await route(name, mime) as TextRoute).format, format);
      }
      expect(await route('a.xls'), isA<SpreadsheetRoute>());
      // An encrypted modern file is a compound file too.
      expect(await route('a.docx'), isA<OfficeProblemRoute>());
      expect(await route('a.msi'), isA<MetadataRoute>());
    },
  );

  test('the reader takes the words from an old file', () async {
    final content = await DocumentContent.load(
      memorySelection('letter.doc', _letter()),
      TextFormat.word97,
    );
    expect(content.text, startsWith('Porta legacy letter'));
  });
}
