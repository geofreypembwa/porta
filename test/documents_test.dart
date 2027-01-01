import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show Pdfrx;
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_format.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/documents/presentation/documents_workspace.dart';
import 'package:porta/features/documents/reading_tracker.dart';
import 'package:porta/features/documents/spreadsheet/delimited_reader.dart';
import 'package:porta/features/documents/spreadsheet/number_format.dart';
import 'package:porta/features/documents/spreadsheet/sheet_model.dart';
import 'package:porta/features/documents/spreadsheet/spreadsheet_grid.dart';
import 'package:porta/features/documents/spreadsheet/xlsx_reader.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/preview/preview_card.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/office/office_package.dart';

import 'support/test_file_access.dart';

const _main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _rel =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// Builds a small workbook. [sheets] maps sheet names to `sheetData` XML.
Uint8List workbook(
  Map<String, String> sheets, {
  String strings = '',
  String styles = '',
  bool date1904 = false,
  Map<String, List<int>> extra = const {},
  String sheetExtra = '',
}) {
  final archive = Archive();
  void add(String name, String text) =>
      archive.addFile(ArchiveFile.string(name, text));
  add(
    '[Content_Types].xml',
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>',
  );
  add(
    '_rels/.rels',
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="r1" Type="$_rel/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  final names = sheets.keys.toList();
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$_main" xmlns:r="$_rel">${date1904 ? '<workbookPr date1904="1"/>' : ''}<sheets>'
        '${[for (final (i, name) in names.indexed) '<sheet name="$name" sheetId="${i + 1}" r:id="s${i + 1}"/>'].join()}'
        '</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '${[for (final (i, _) in names.indexed) '<Relationship Id="s${i + 1}" Type="$_rel/worksheet" Target="worksheets/sheet${i + 1}.xml"/>'].join()}'
        '<Relationship Id="ss" Type="$_rel/sharedStrings" Target="sharedStrings.xml"/>'
        '<Relationship Id="st" Type="$_rel/styles" Target="styles.xml"/></Relationships>',
  );
  for (final (i, name) in names.indexed) {
    add(
      'xl/worksheets/sheet${i + 1}.xml',
      '<worksheet xmlns="$_main">$sheetExtra<sheetData>${sheets[name]}</sheetData></worksheet>',
    );
  }
  add('xl/sharedStrings.xml', '<sst xmlns="$_main">$strings</sst>');
  add('xl/styles.xml', '<styleSheet xmlns="$_main">$styles</styleSheet>');
  for (final MapEntry(:key, :value) in extra.entries) {
    archive.addFile(ArchiveFile.bytes(key, value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Worksheet firstSheet(
  Uint8List bytes, {
  XlsxLimits limits = const XlsxLimits(),
}) {
  final book = XlsxWorkbook.openSync(bytes, limits: limits);
  return book.readSheetSync(book.visibleSheets.first);
}

void main() {
  group('format registry', () {
    test('tiers describe what PORTA really shows', () {
      expect(documentFormatFor('pdf')!.tier, CapabilityTier.faithful);
      expect(documentFormatFor('DOCX')!.tier, CapabilityTier.structured);
      expect(documentFormatFor('xlsx')!.family, DocumentFamily.spreadsheet);
      expect(documentFormatFor('csv')!.family, DocumentFamily.spreadsheet);
      expect(documentFormatFor('md')!.tier, CapabilityTier.structured);
      const simple = ['doc', 'xls', 'ppt', 'pps', 'odt', 'ods', 'rtf', 'docm'];
      for (final old in simple) {
        expect(documentFormatFor(old)!.tier.opens, isTrue, reason: old);
        expect(documentFormatFor(old)!.limits, isNotEmpty, reason: old);
      }
      for (final legacy in ['xlsb', 'mht', 'mhtml']) {
        expect(documentFormatFor(legacy)!.tier.opens, isFalse, reason: legacy);
        expect(documentFormatFor(legacy)!.limits, isNotEmpty, reason: legacy);
      }
      expect(documentFormatFor('mp3'), isNull);
      expect(extensionOf('Report.Final.PDF'), 'pdf');
      expect(extensionOf('.hidden'), isNull);
    });

    test('documents sort with unknown values last and stable ties', () {
      final store = DocumentStore();
      DocumentItem item(String name, {int? size}) => DocumentItem(
        reference: Uri.file('/docs/$name'),
        details: FileDetails(name: name, byteLength: size),
      );
      final items = [
        item('b.pdf', size: 10),
        item('a.pdf'),
        item('c.pdf', size: 30),
        item('A.pdf', size: 10),
      ];
      final bySize = sortDocuments(
        items,
        DocumentSort.size,
        descending: true,
        store: store,
      );
      expect(bySize.map((i) => i.name), ['c.pdf', 'A.pdf', 'b.pdf', 'a.pdf']);
      final ascending = sortDocuments(
        items,
        DocumentSort.size,
        descending: false,
        store: store,
      );
      expect(ascending.last.name, 'a.pdf', reason: 'unknown size stays last');
    });
  });

  group('number formats', () {
    test('numbers, percentages, currency and scientific notation', () {
      expect(formatNumber(1234.5, 'General'), '1234.5');
      expect(formatNumber(0.1 + 0.2, 'General'), '0.3');
      expect(formatNumber(123456789012, 'General'), '1.23457E+11');
      expect(formatNumber(1234.567, '#,##0.00'), '1,234.57');
      expect(formatNumber(-1234.567, '#,##0.00'), '-1,234.57');
      expect(formatNumber(-5, '#,##0;(#,##0)'), '(5)');
      expect(formatNumber(0.256, '0.0%'), '25.6%');
      expect(formatNumber(7, '000'), '007');
      expect(formatNumber(12345, '0.00E+00'), '1.23E+04');
      expect(formatNumber(1500000, '#,##0,,"M"'), '2M');
      expect(formatNumber(9.5, r'[$€-407] #,##0.00'), '€ 9.50');
      expect(formatNumber(3.1, '0.##'), '3.1');
      expect(formatNumber(1.5, '# ?/?'), '1 1/2');
      expect(formatNumber(42, '@'), '42');
    });

    test('dates in both date systems, including Excel’s 1900 quirk', () {
      expect(formatNumber(45000, 'yyyy-mm-dd'), '2023-03-15');
      expect(formatNumber(45000, 'd mmm yyyy'), '15 Mar 2023');
      expect(formatNumber(45000, 'dddd'), 'Wednesday');
      expect(formatNumber(1, 'yyyy-mm-dd'), '1900-01-01');
      expect(formatNumber(61, 'yyyy-mm-dd'), '1900-03-01');
      expect(formatNumber(43538, 'yyyy-mm-dd', date1904: true), '2023-03-15');
      expect(formatNumber(0.75, 'h:mm AM/PM'), '6:00 PM');
      expect(
        formatNumber(45000.5, 'yyyy-mm-dd hh:mm:ss'),
        '2023-03-15 12:00:00',
      );
      expect(formatNumber(1.5, '[h]:mm'), '36:00');
      expect(formatNumber(0.0425, 'mm:ss'), '01:12');
      expect(isDateFormat('0.00%'), isFalse);
      expect(isDateFormat('"Day" d'), isTrue);
    });

    test('cell addresses', () {
      expect(columnName(0), 'A');
      expect(columnName(25), 'Z');
      expect(columnName(26), 'AA');
      expect(columnName(16383), 'XFD');
      expect(parseCellAddress(r'$B$12'), (11, 1));
      expect(parseCellAddress('XFD1048576'), (1048575, 16383));
      expect(parseCellAddress('XFE1'), isNull);
      expect(parseCellAddress('A0'), isNull);
    });
  });

  group('XLSX reader', () {
    test('reads the real fixture with saved and missing formula results', () {
      final book = XlsxWorkbook.openSync(
        File('test/fixtures/office/complex.xlsx').readAsBytesSync(),
      );
      expect(book.visibleSheets.map((s) => s.name), ['Overview', 'Details']);
      final sheet = book.readSheetSync(book.visibleSheets.first);
      expect(sheet.cell(0, 0)!.text, 'Porta Field Report Excel');
      expect(sheet.cell(5, 1)!.text, '21');
      expect(sheet.cell(5, 1)!.formula, 'SUM(B2:B3)');
      expect(
        sheet.cell(6, 1)!.text,
        '',
        reason: 'no saved result is never shown as 0',
      );
      expect(sheet.cell(6, 1)!.formula, 'B6*2');
      expect(sheet.merges.single.right, 2);
    });

    test('shared strings, styles, dates and booleans keep their meaning', () {
      final sheet = firstSheet(
        workbook(
          {
            'Data':
                '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>45000</v></c>'
                '<c r="C1" s="2"><v>0.125</v></c><c r="D1" t="b"><v>1</v></c><c r="E1" t="e"><v>#DIV/0!</v></c>'
                '<c r="F1" s="3"><v>0</v></c><c r="G1" t="s"><v>1</v></c></row>',
          },
          strings: '<si><t>Name</t></si><si><r><t>Rich </t></r><r><t>text</t></r><rPh><t>skip</t></rPh></si>',
          styles:
              '<numFmts><numFmt numFmtId="164" formatCode="d mmm yyyy"/></numFmts>'
              '<fonts><font/><font><b/><color rgb="FFFF0000"/></font></fonts>'
              '<fills><fill/><fill/><fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/></patternFill></fill></fills>'
              '<cellXfs><xf/><xf numFmtId="164" fontId="1"/><xf numFmtId="10" fillId="2"/><xf numFmtId="0"/></cellXfs>',
        ),
      );
      expect(sheet.cell(0, 0)!.text, 'Name');
      expect(sheet.cell(0, 1)!.text, '15 Mar 2023');
      expect(sheet.cell(0, 1)!.kind, CellKind.date);
      expect(sheet.cell(0, 1)!.raw, '45000');
      expect(sheet.styleOf(sheet.cell(0, 1)!).bold, isTrue);
      expect(sheet.styleOf(sheet.cell(0, 1)!).color, 0xFFFF0000);
      expect(sheet.cell(0, 2)!.text, '12.50%');
      expect(sheet.styleOf(sheet.cell(0, 2)!).fill, 0xFFFFFF00);
      expect(sheet.cell(0, 3)!.text, 'TRUE');
      expect(sheet.cell(0, 4)!.text, '#DIV/0!');
      expect(
        sheet.cell(0, 5)!.text,
        '0',
        reason: 'zero is a value, unlike a blank',
      );
      expect(sheet.cell(0, 6)!.text, 'Rich text');
      expect(sheet.cell(5, 5), isNull);
    });

    test('a sparse sheet with a far cell opens without a dense grid', () {
      final bytes = workbook({
        'Sparse':
            '<row r="1"><c r="A1"><v>1</v></c></row>'
            '<row r="1048576"><c r="XFD1048576" t="inlineStr"><is><t>far</t></is></c></row>',
      });
      final sheet = firstSheet(bytes);
      expect(sheet.cells, hasLength(2));
      expect(sheet.usedRows, maxRows);
      expect(sheet.usedColumns, maxColumns);
      expect(sheet.cell(maxRows - 1, maxColumns - 1)!.text, 'far');
      // The previous Office preview refused this workbook outright.
      expect(
        () => inspectOfficePackage(bytes),
        throwsA(isA<OfficePackageException>()),
      );
    });

    test('charts and pictures are reported while cells still show', () {
      final plain = XlsxWorkbook.openSync(
        workbook({'S': '<row r="1"><c r="A1"><v>5</v></c></row>'}),
      );
      expect(plain.notices, isEmpty);
      final archive = ZipDecoder().decodeBytes(
        workbook({'S': '<row r="1"><c r="A1"><v>5</v></c></row>'}),
      );
      final sheetFile = archive.findFile('xl/worksheets/sheet1.xml')!;
      final xml = utf8
          .decode(sheetFile.readBytes()!)
          .replaceFirst(
            '</sheetData>',
            '</sheetData><drawing id="d1"/><conditionalFormatting/>',
          );
      archive.removeFile(sheetFile);
      archive.addFile(ArchiveFile.string('xl/worksheets/sheet1.xml', xml));
      final drawn = firstSheet(
        Uint8List.fromList(ZipEncoder().encode(archive)),
      );
      expect(drawn.cell(0, 0)!.text, '5');
      expect(
        drawn.notices,
        contains('Charts, images or shapes on this sheet are not drawn.'),
      );
      expect(drawn.notices, contains('Conditional formatting is not applied.'));
    });

    test('frozen panes, hidden rows and column widths are read', () {
      final sheet = firstSheet(
        workbook(
          {
            'S': '<row r="1"><c r="A1"><v>1</v></c></row><row r="2" hidden="1"><c r="A2"><v>2</v></c></row>',
          },
          sheetExtra:
              '<sheetViews><sheetView><pane xSplit="1" ySplit="2" state="frozen"/></sheetView></sheetViews>'
              '<cols><col min="2" max="3" width="20" customWidth="1"/></cols>',
        ),
      );
      expect(sheet.frozenRows, 2);
      expect(sheet.frozenColumns, 1);
      expect(sheet.hiddenRows, {1});
      expect(sheet.columnWidths[1], 145);
      final geometry = GridGeometry(sheet);
      expect(
        geometry.rowEdges[2] - geometry.rowEdges[1],
        0,
        reason: 'hidden row has no height',
      );
    });

    test('unsafe and damaged packages are refused with a reason', () {
      expect(
        () => XlsxWorkbook.openSync(Uint8List.fromList([0x50, 0x4b, 3, 4])),
        throwsA(
          isA<XlsxException>().having(
            (e) => e.problem,
            'problem',
            XlsxProblem.damaged,
          ),
        ),
      );
      final doctype = ZipDecoder().decodeBytes(workbook({'S': ''}));
      final part = doctype.findFile('xl/workbook.xml')!;
      doctype.removeFile(part);
      doctype.addFile(
        ArchiveFile.string(
          'xl/workbook.xml',
          '<!DOCTYPE x [<!ENTITY e SYSTEM "file:///etc/passwd">]><workbook xmlns="$_main"/>',
        ),
      );
      expect(
        () => XlsxWorkbook.openSync(
          Uint8List.fromList(ZipEncoder().encode(doctype)),
        ),
        throwsA(
          isA<XlsxException>().having(
            (e) => e.problem,
            'problem',
            XlsxProblem.unsafe,
          ),
        ),
      );
      final traversal = ZipDecoder().decodeBytes(workbook({'S': ''}))
        ..addFile(ArchiveFile.string('../evil.xml', '<x/>'));
      expect(
        () => XlsxWorkbook.openSync(
          Uint8List.fromList(ZipEncoder().encode(traversal)),
        ),
        throwsA(
          isA<XlsxException>().having(
            (e) => e.problem,
            'problem',
            XlsxProblem.unsafe,
          ),
        ),
      );
      final bomb = workbook(
        {'S': ''},
        extra: {'xl/media/zeros.bin': Uint8List(4 << 20)},
      );
      expect(
        () =>
            XlsxWorkbook.openSync(bomb, limits: const XlsxLimits(maxRatio: 50)),
        throwsA(
          isA<XlsxException>().having(
            (e) => e.problem,
            'problem',
            XlsxProblem.tooLarge,
          ),
        ),
      );
    });

    test('cell limits produce a partial sheet with a notice', () {
      final rows = [
        for (var r = 1; r <= 30; r++)
          '<row r="$r"><c r="A$r"><v>$r</v></c></row>',
      ].join();
      final sheet = firstSheet(
        workbook({'S': rows}),
        limits: const XlsxLimits(maxCells: 10),
      );
      expect(sheet.partial, isTrue);
      expect(sheet.cells, hasLength(10));
      expect(sheet.notices.last, contains('first 10 cells'));
    });
  });

  group('delimited text', () {
    test('keeps quotes, newlines, leading zeros and formula-like text', () {
      final table = readDelimitedSync(
        Uint8List.fromList(
          utf8.encode(
            'id,name,note\r\n007,"Smith, J","line one\nline two"\n008,=1+1,"say ""hi"""\n',
          ),
        ),
        extension: 'csv',
      );
      final sheet = table.sheet;
      expect(table.delimiter, ',');
      expect(sheet.cell(1, 0)!.text, '007');
      expect(sheet.cell(1, 1)!.text, 'Smith, J');
      expect(sheet.cell(1, 2)!.text, 'line one\nline two');
      expect(sheet.cell(2, 1)!.text, '=1+1');
      expect(sheet.cell(2, 1)!.formula, isNull);
      expect(sheet.cell(2, 2)!.text, 'say "hi"');
      expect(sheet.usedRows, 3);
    });

    test('detects separators and encodings', () {
      expect(detectDelimiter('a;b;c\n1;2;3\n'), ';');
      expect(detectDelimiter('a,b\n1,2', extension: 'tsv'), '\t');
      final bom = readDelimitedSync(
        Uint8List.fromList([0xef, 0xbb, 0xbf, ...utf8.encode('x,y')]),
      );
      expect(bom.sheet.cell(0, 0)!.text, 'x');
      final utf16 = readDelimitedSync(
        Uint8List.fromList([0xff, 0xfe, 0x61, 0, 0x2c, 0, 0x62, 0]),
      );
      expect(utf16.encoding, 'UTF-16 LE');
      expect(utf16.sheet.cell(0, 1)!.text, 'b');
      final latin = readDelimitedSync(
        Uint8List.fromList([0x63, 0x61, 0x66, 0xe9, 0x2c, 0x31]),
      );
      expect(latin.encoding, 'Latin-1');
      expect(latin.sheet.cell(0, 0)!.text, 'café');
      expect(latin.sheet.notices.single, contains('Latin-1'));
    });

    test('CSV and workbooks route to the spreadsheet viewer', () async {
      expect(
        await routeFile(memorySelection('t.csv', utf8.encode('a,b'))),
        isA<SpreadsheetRoute>().having((r) => r.delimited, 'delimited', isTrue),
      );
      expect(
        await routeFile(memorySelection('t.tsv', utf8.encode('a\tb'))),
        isA<SpreadsheetRoute>(),
      );
      expect(
        await routeFile(memorySelection('book.xlsx', workbook({'S': ''}))),
        isA<SpreadsheetRoute>().having(
          (r) => r.delimited,
          'delimited',
          isFalse,
        ),
      );
      expect(
        await routeFile(memorySelection('notes.ini', utf8.encode('[a]\nb=1'))),
        isA<TextRoute>(),
      );
    });
  });

  group('Office opening fixes', () {
    Uint8List withParts(String fixture, Map<String, List<int>> parts) {
      final archive = ZipDecoder().decodeBytes(
        File('test/fixtures/office/$fixture').readAsBytesSync(),
      );
      for (final MapEntry(:key, :value) in parts.entries) {
        archive.addFile(ArchiveFile.bytes(key, value));
      }
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    test('slides with video, chart data and embedded fonts still open', () {
      final package = inspectOfficePackage(
        withParts('complex.pptx', {
          'ppt/media/media1.mp4': List.filled(64, 7),
          'ppt/embeddings/Microsoft_Excel_Worksheet.xlsx': [0x50, 0x4b, 3, 4],
          'ppt/fonts/font1.fntdata': List.filled(32, 1),
        }),
      )!;
      expect(package.kind, OfficeKind.presentation);
      expect(package.omittedObjects, 2);
      expect(package.omittedFonts, isTrue);
      final kept = ZipDecoder().decodeBytes(package.bytes);
      expect(
        kept.findFile('ppt/media/media1.mp4'),
        isNull,
        reason: 'never sent to the renderer',
      );
    });

    test('macro documents are still refused', () {
      final archive = ZipDecoder().decodeBytes(
        File('test/fixtures/office/simple.docx').readAsBytesSync(),
      );
      final types = archive.findFile('[Content_Types].xml')!;
      final xml = utf8
          .decode(types.readBytes()!)
          .replaceFirst(
            '</Types>',
            '<Default Extension="bin" ContentType="application/vnd.ms-office.vbaProject"/></Types>',
          );
      archive.removeFile(types);
      archive.addFile(ArchiveFile.string('[Content_Types].xml', xml));
      expect(
        () => inspectOfficePackage(
          Uint8List.fromList(ZipEncoder().encode(archive)),
        ),
        throwsA(
          isA<OfficePackageException>().having(
            (e) => e.issue,
            'issue',
            OfficeIssue.unsafe,
          ),
        ),
      );
    });
  });

  group('Documents store', () {
    late Directory directory;
    setUp(
      () async =>
          directory = await Directory.systemTemp.createTemp('porta-docs-'),
    );
    tearDown(() async {
      for (var attempt = 0; ; attempt++) {
        try {
          await directory.delete(recursive: true);
          return;
        } on FileSystemException {
          if (attempt == 10) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    DocumentStore open() => DocumentStore(
      data: JsonFile(
        () async => File('${directory.path}/docs.json'),
        maxBytes: 1 << 20,
      ),
      catalog: JsonFile(
        () async => File('${directory.path}/catalog.json'),
        maxBytes: 1 << 20,
      ),
    );

    test(
      'sorts, history, positions, bookmarks and settings survive a restart',
      () async {
        final store = open();
        await store.load();
        final report = Uri.file('/docs/report.pdf');
        await store.setSort('library:pdf', 'size', true);
        await store.recordOpened(report, 'report.pdf', byteLength: 2048);
        await store.savePosition(
          report,
          ReadingPosition(
            unit: PositionUnit.page,
            index: 11,
            total: 40,
            updated: DateTime(2026),
            name: 'report.pdf',
          ),
        );
        await store.addBookmark(
          report,
          DocumentBookmark(
            unit: PositionUnit.page,
            index: 3,
            label: 'Page 4',
            created: DateTime(2026),
          ),
        );
        await store.setResume(ResumeMode.automatic);
        await store.addFolder('/docs');
        final reopened = open();
        await reopened.load();
        expect(reopened.sortFor('library:pdf'), ('size', true));
        expect(reopened.history.single.name, 'report.pdf');
        expect(reopened.position(report)!.label, 'Page 12 of 40');
        expect(reopened.continueReading.single.$1, report);
        expect(reopened.bookmarks(report).single.label, 'Page 4');
        expect(reopened.resume, ResumeMode.automatic);
        expect(reopened.folders, ['/docs']);
      },
    );

    test(
      'PDF page tone and direction survive a restart; bad values reset',
      () async {
        final store = open();
        await store.load();
        expect(store.pageTone, PageTone.original);
        expect(store.pagesHorizontal, isFalse);
        await store.setPageTone(PageTone.night);
        await store.setPagesHorizontal(true);
        final reopened = open();
        await reopened.load();
        expect(reopened.pageTone, PageTone.night);
        expect(reopened.pagesHorizontal, isTrue);
        await File('${directory.path}/docs.json')
            .writeAsString('{"tone":"neon","horizontal":"yes"}');
        final damaged = open();
        await damaged.load();
        expect(damaged.pageTone, PageTone.original);
        expect(damaged.pagesHorizontal, isFalse);
      },
    );

    test('paging is kept for each file type, not one shared choice', () async {
      final store = open();
      await store.load();
      expect(store.pagingFor('pdf'), PagingMode.continuous);
      expect(store.pagingFor('word'), PagingMode.page);
      expect(store.pagingFor('slides'), PagingMode.page);
      await store.setPaging('pdf', PagingMode.page);
      await store.setPaging('word', PagingMode.continuous);
      await store.setPaging('slides', PagingMode.continuous);
      final reopened = open();
      await reopened.load();
      expect(reopened.pagingFor('pdf'), PagingMode.page);
      expect(reopened.pagingFor('word'), PagingMode.continuous);
      expect(reopened.pagingFor('slides'), PagingMode.continuous);
      // A change to one type leaves the others alone.
      await reopened.setPaging('pdf', PagingMode.continuous);
      final fresh = open();
      await fresh.load();
      expect(fresh.pagingFor('pdf'), PagingMode.continuous);
      expect(fresh.pagingFor('word'), PagingMode.continuous);
      expect(fresh.pagingFor('slides'), PagingMode.continuous);
      await File('${directory.path}/docs.json').writeAsString(
        '{"paging":{"pdf":"snap","word":3,"slides":"continuous","sheet":"page"}}',
      );
      final damaged = open();
      await damaged.load();
      expect(damaged.pagingFor('pdf'), PagingMode.continuous);
      expect(damaged.pagingFor('word'), PagingMode.page);
      expect(damaged.pagingFor('slides'), PagingMode.continuous);
      await damaged.setPaging('sheet', PagingMode.continuous);
      expect(damaged.pagingFor('sheet'), PagingMode.page);
    });

    test(
      'page tone is kept for each file type, not one shared choice',
      () async {
        final store = open();
        await store.load();
        expect(store.toneFor('pdf'), PageTone.original);
        expect(store.toneFor('word'), PageTone.original);
        expect(store.toneFor('slides'), PageTone.original);
        await store.setTone('pdf', PageTone.night);
        await store.setTone('word', PageTone.warm);
        await store.setTone('slides', PageTone.dim);
        await store.setTone('sheet', PageTone.warm);
        expect(store.toneFor('sheet'), PageTone.original);
        final reopened = open();
        await reopened.load();
        expect(reopened.toneFor('pdf'), PageTone.night);
        expect(reopened.pageTone, PageTone.night);
        expect(reopened.toneFor('word'), PageTone.warm);
        expect(reopened.toneFor('slides'), PageTone.dim);
        // A file saved with one tone for PDF still opens the same way.
        await File('${directory.path}/docs.json')
            .writeAsString('{"tone":"warm"}');
        final older = open();
        await older.load();
        expect(older.pageTone, PageTone.warm);
        expect(older.toneFor('word'), PageTone.original);
      },
    );

    test('reader text size is kept, limited, and ignores bad values', () async {
      final store = open();
      await store.load();
      expect(store.readerScale, 1);
      await store.setReaderScale(1.6);
      final reopened = open();
      await reopened.load();
      expect(reopened.readerScale, 1.6);
      await reopened.setReaderScale(50);
      expect(reopened.readerScale, DocumentStore.maxReaderScale);
      await reopened.setReaderScale(0.01);
      expect(reopened.readerScale, DocumentStore.minReaderScale);
      for (final bad in ['"big"', 'null', '-1e999', '[1]']) {
        await File('${directory.path}/docs.json')
            .writeAsString('{"reader":$bad}');
        final damaged = open();
        await damaged.load();
        expect(
          damaged.readerScale,
          inInclusiveRange(
            DocumentStore.minReaderScale,
            DocumentStore.maxReaderScale,
          ),
          reason: bad,
        );
      }
    });

    test('grid choice survives a restart', () async {
      final store = open();
      await store.load();
      expect(store.gridView, isFalse);
      await store.setGridView(true);
      final reopened = open();
      await reopened.load();
      expect(reopened.gridView, isTrue);
    });

    test(
      'previews are on until switched off, and the choice is kept',
      () async {
        final store = open();
        await store.load();
        expect(store.previews, isTrue);
        await store.setPreviews(false);
        final reopened = open();
        await reopened.load();
        expect(reopened.previews, isFalse);
        await reopened.setPreviews(true);
        final again = open();
        await again.load();
        expect(again.previews, isTrue);
      },
    );

    test('the Resume reading card starts off and the choice is kept', () async {
      final store = open();
      await store.load();
      expect(store.resumeCard, isTrue);
      await store.setResumeCard(false);
      final reopened = open();
      await reopened.load();
      expect(reopened.resumeCard, isFalse);
      await reopened.setResumeCard(true);
      final again = open();
      await again.load();
      expect(again.resumeCard, isTrue);
    });

    test('privacy switches stop recording and clear what was kept', () async {
      final store = open();
      await store.load();
      final file = Uri.file('/docs/a.txt');
      await store.recordOpened(file, 'a.txt');
      await store.setRememberHistory(false);
      expect(store.history, isEmpty);
      await store.recordOpened(file, 'a.txt');
      expect(store.history, isEmpty);
      await store.savePosition(
        file,
        ReadingPosition(
          unit: PositionUnit.line,
          index: 5,
          updated: DateTime(2026),
        ),
      );
      await store.setSavePositions(false);
      expect(store.position(file), isNull);
      await store.savePosition(
        file,
        ReadingPosition(
          unit: PositionUnit.line,
          index: 5,
          updated: DateTime(2026),
        ),
      );
      expect(store.position(file), isNull);
    });

    test('damaged data starts with defaults instead of failing', () async {
      await File('${directory.path}/docs.json').writeAsString('{not json');
      final store = open();
      await store.load();
      expect(store.storageFailed, isTrue);
      expect(store.history, isEmpty);
      expect(store.resume, ResumeMode.ask);
    });

    test('first-seen dates are kept across refreshes', () {
      final store = DocumentStore();
      final file = Uri.file('/docs/x.pdf');
      store.markSeen([file]);
      final first = store.firstSeen(file);
      store.markSeen([file]);
      expect(store.firstSeen(file), first);
    });

    const dwell = Duration(milliseconds: 60);
    const settle = Duration(milliseconds: 160);
    Future<void> pause([Duration duration = settle]) =>
        Future<void>.delayed(duration);

    test('a place is saved only after the reader stays on it', () async {
      final store = DocumentStore();
      final file = Uri.file('/docs/x.txt');
      final tracker = ReadingTracker.forStore(
        store,
        file,
        'x.txt',
        10,
        dwell: dwell,
      );
      tracker.update(PositionUnit.line, 3, total: 9);
      expect(store.position(file), isNull, reason: 'not written on a change');
      await pause();
      expect(store.position(file)!.index, 3);
      expect(store.position(file)!.name, 'x.txt');
      tracker.close();
    });

    test(
      'moving on before the dwell time saves nothing for that place',
      () async {
        final store = DocumentStore();
        final file = Uri.file('/docs/x.txt');
        final tracker = ReadingTracker.forStore(
          store,
          file,
          'x.txt',
          10,
          dwell: dwell,
        );
        for (var line = 1; line <= 6; line++) {
          tracker.update(PositionUnit.line, line, total: 9);
          await pause(const Duration(milliseconds: 20));
        }
        expect(store.position(file), isNull, reason: 'a skim saves nothing');
        await pause();
        expect(
          store.position(file)!.index,
          6,
          reason: 'where the skim stopped',
        );
        tracker.close();
      },
    );

    test('closing does not save a place that was not held', () async {
      final store = DocumentStore();
      final file = Uri.file('/docs/x.txt');
      final tracker = ReadingTracker.forStore(
        store,
        file,
        'x.txt',
        10,
        dwell: dwell,
      );
      tracker.update(PositionUnit.line, 40, total: 90);
      tracker.close();
      await pause();
      expect(store.position(file), isNull);
    });

    test('a skim past a saved place leaves that place alone', () async {
      final store = DocumentStore();
      final file = Uri.file('/docs/x.txt');
      final reading = ReadingTracker.forStore(
        store,
        file,
        'x.txt',
        10,
        dwell: dwell,
      );
      reading.update(PositionUnit.line, 11, total: 90);
      await pause();
      reading.close();
      final skimming = ReadingTracker.forStore(
        store,
        file,
        'x.txt',
        10,
        dwell: dwell,
      );
      skimming.update(PositionUnit.line, 40, total: 90);
      skimming.close();
      await pause();
      expect(store.position(file)!.index, 11);
    });

    test('closed trackers ignore updates', () async {
      final store = DocumentStore();
      final file = Uri.file('/docs/x.txt');
      final tracker = ReadingTracker.forStore(
        store,
        file,
        'x.txt',
        10,
        dwell: dwell,
      );
      tracker.close();
      tracker.update(PositionUnit.line, 5);
      await pause();
      expect(store.position(file), isNull);
    });

    test('a document joins Recently opened only once it stays open', () async {
      final store = DocumentStore();
      final glanced = Uri.file('/docs/glanced.pdf');
      final read = Uri.file('/docs/read.pdf');
      final glance = ReadingTracker.forStore(
        store,
        glanced,
        'glanced.pdf',
        10,
        dwell: dwell,
      );
      await pause(const Duration(milliseconds: 20));
      glance.close();
      final staying = ReadingTracker.forStore(
        store,
        read,
        'read.pdf',
        10,
        dwell: dwell,
      );
      await pause();
      expect([for (final entry in store.history) entry.reference], [read]);
      staying.close();
    });

    test('Recently opened still honours the history switch', () async {
      final store = DocumentStore();
      await store.setRememberHistory(false);
      final tracker = ReadingTracker.forStore(
        store,
        Uri.file('/docs/a.pdf'),
        'a.pdf',
        10,
        dwell: dwell,
      );
      await pause();
      expect(store.history, isEmpty);
      tracker.close();
    });
  });

  group('Documents workspace', () {
    Future<(DocumentServices, LocalLibrary)> openWorkspace(
      WidgetTester tester,
      List<String> names, {
      String folder = '/docs',
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final documents = DocumentServices.inMemory();
      final library = LocalLibrary();
      for (final name in names) {
        await library.toggleFavorite(
          LibraryFile(
            Uri.file('$folder/$name'),
            FileDetails(name: name, byteLength: 1200),
          ),
        );
      }
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async => null,
          library: library,
          documents: documents,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Documents').first);
      await tester.tap(find.text('Documents').first);
      await tester.pumpAndSettle();
      await documents.loadedLibrary!.reload();
      await tester.pumpAndSettle();
      return (documents, library);
    }

    testWidgets('holding a document looks inside without opening it', (
      tester,
    ) async {
      final (documents, _) = await openWorkspace(tester, ['notes.txt']);
      await tester.longPress(find.text('notes.txt'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(PreviewCard), findsOneWidget);
      expect(find.text('1 selected'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(PreviewCard), findsNothing);
      expect(documents.store.history, isEmpty);
      expect(documents.store.position(Uri.file('/docs/notes.txt')), isNull);
    });

    testWidgets(
      'opens on Library, sorts by family and always reopens on Library',
      (tester) async {
        final (documents, _) = await openWorkspace(tester, [
          'notes.txt',
          'Budget.xlsx',
          'Thesis.pdf',
          'old.xlsb',
        ]);
        expect(documents.workspace, DocumentWorkspace.library);
        expect(find.text('4 documents'), findsOneWidget);
        expect(find.text('Continue reading'), findsOneWidget);
        await tester.tap(find.widgetWithText(Tab, 'PDF'));
        await tester.pumpAndSettle();
        expect(find.text('Thesis.pdf'), findsOneWidget);
        expect(find.text('notes.txt'), findsNothing);
        await tester.tap(find.widgetWithText(Tab, 'Spreadsheets'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Not supported yet'),
          findsOneWidget,
          reason: 'an unsupported format is labelled honestly',
        );

        await tester.tap(find.text('Explore'));
        await tester.pumpAndSettle();
        expect(documents.workspace, DocumentWorkspace.explore);
        await tester.tap(find.textContaining('4 documents'));
        await tester.pumpAndSettle();
        expect(find.text('Budget.xlsx'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.textContaining('4 documents ·'),
          findsOneWidget,
          reason: 'Back goes to the parent first',
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Documents').first);
        await tester.tap(find.text('Documents').first);
        await tester.pumpAndSettle();
        expect(
          documents.workspace,
          DocumentWorkspace.library,
          reason: 'Documents always opens on Library',
        );
        expect(find.text('Continue reading'), findsOneWidget);
      },
    );

    testWidgets(
      'Back in an Explore folder goes up, then to Library, then out',
      (tester) async {
        final (documents, _) = await openWorkspace(tester, ['notes.txt']);
        await tester.tap(find.text('Explore'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('1 document'));
        await tester.pumpAndSettle();
        expect(documents.exploreFolder, isNotNull);
        expect(find.text('notes.txt'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(documents.workspace, DocumentWorkspace.explore);
        expect(documents.exploreFolder, isNull, reason: 'one level up');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(documents.workspace, DocumentWorkspace.library);
        expect(find.byType(DocumentsWorkspaceScreen), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(DocumentsWorkspaceScreen), findsNothing);
      },
    );

    testWidgets('sort choice persists for its list', (tester) async {
      final (documents, _) = await openWorkspace(tester, [
        'b.txt',
        'a.txt',
        'c.txt',
      ]);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('a.txt'), lessThan(top('b.txt')));
      await tester.tap(find.byTooltip('Sort: Name, A to Z'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(documents.store.sortFor('library:all'), ('name', true));
      expect(top('c.txt'), lessThan(top('a.txt')));
    });

    testWidgets('type tabs are plain names and each list counts itself', (
      tester,
    ) async {
      await openWorkspace(tester, [
        'a.pdf',
        'b.pdf',
        'notes.txt',
        'Budget.xlsx',
      ]);
      Finder tab(String label) => find.widgetWithText(Tab, label);
      for (final name in ['All', 'PDF', 'Word', 'Spreadsheets', 'Slides']) {
        expect(tab(name), findsOneWidget, reason: '$name is just its name');
      }
      // Neither tiles nor numbers repeat what the open list already says.
      expect(find.byKey(const ValueKey('type-count-pdf')), findsNothing);
      expect(find.textContaining(RegExp(r'^PDF \d')), findsNothing);

      await tester.tap(tab('PDF'));
      await tester.pumpAndSettle();
      expect(find.text('2 documents'), findsOneWidget);
      expect(find.text('a.pdf'), findsOneWidget);
      expect(find.text('notes.txt'), findsNothing);
    });

    testWidgets('selected PDFs merge into one new file after confirming', (
      tester,
    ) async {
      Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('porta-merge'),
      ))!;
      addTearDown(() => directory.deleteSync(recursive: true));
      await tester.runAsync(() async {
        for (final name in ['a.pdf', 'b.pdf']) {
          await File('test/fixtures/documents/sample.pdf')
              .copy('${directory.path}/$name');
        }
      });
      await openWorkspace(tester, ['a.pdf', 'b.pdf'], folder: directory.path);
      await tester.longPress(find.text('a.pdf'));
      // The preview reads the file, which a test's clock does not wait for.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      expect(find.text('Merge PDFs'), findsNothing, reason: 'only one');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('b.pdf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Merge PDFs'));
      await tester.pumpAndSettle();
      expect(find.text('Merge 2 PDFs?'), findsOneWidget);
      await tester.tap(find.text('Merge'));
      final made = File('${directory.path}/a (merged).pdf');
      for (var attempt = 0; attempt < 120 && !made.existsSync(); attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 35)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(made.existsSync(), isTrue);
      for (var attempt = 0; attempt < 40; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 35)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('Saved as a (merged).pdf').evaluate().isNotEmpty) break;
      }
      expect(find.text('Saved as a (merged).pdf'), findsOneWidget);
      await tester.pump(); // the list hands its plain row back to the header
      expect(find.byTooltip('Cancel selection'), findsNothing);
    });

    testWidgets('grid view shows cards, is remembered and can go back', (
      tester,
    ) async {
      final (documents, _) = await openWorkspace(tester, [
        'a.pdf',
        'notes.txt',
        'Budget.xlsx',
      ]);
      expect(find.byType(DocumentTile), findsNWidgets(3));
      await tester.tap(find.byTooltip('Show as grid'));
      await tester.pumpAndSettle();
      expect(documents.store.gridView, isTrue);
      expect(find.byType(DocumentGridTile), findsNWidgets(3));
      expect(find.byType(DocumentTile), findsNothing);
      await tester.tap(find.byTooltip('Show as list'));
      await tester.pumpAndSettle();
      expect(documents.store.gridView, isFalse);
      expect(find.byType(DocumentTile), findsNWidgets(3));
    });

    testWidgets(
      'the banner stays at the start of the list while the tabs and chips '
      'slide back in with the finger',
      (tester) async {
        await openWorkspace(tester, [
          for (var i = 0; i < 40; i++)
            'doc ${i.toString().padLeft(2, '0')}.txt',
        ]);
        final nsv = tester.state<NestedScrollViewState>(
          find.byType(NestedScrollView),
        );
        double tabsTop() => tester.getTopLeft(find.byType(TabBar)).dy;
        expect(find.text('Explore'), findsOneWidget);
        expect(find.widgetWithText(Tab, 'All').hitTestable(), findsOneWidget);
        expect(find.text('Continue reading').hitTestable(), findsOneWidget);
        expect(
          find.text('Documents').hitTestable(),
          findsNWidgets(2),
          reason: 'the app bar title and the banner',
        );
        expect(
          tester.getTopLeft(find.text('doc 00.txt')).dy,
          greaterThan(tester.getBottomLeft(find.byType(TabBar)).dy),
          reason: 'the floating tabs leave the first row uncovered',
        );
        final restTabs = tabsTop();

        await tester.drag(find.text('doc 03.txt'), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(
          find.text('Explore'),
          findsOneWidget,
          reason: 'Explore stays in the top toolbar',
        );
        expect(find.widgetWithText(Tab, 'All').hitTestable(), findsNothing);
        expect(find.text('Continue reading').hitTestable(), findsNothing);
        expect(find.text('Documents').hitTestable(), findsOneWidget);
        final bannerGone = nsv.outerController.position.pixels;
        expect(bannerGone, greaterThan(0));
        final hiddenTabs = tabsTop();

        // Scrolling back a little mid-list slides the tabs back in by the
        // distance of the finger, a pixel for a pixel (the list moves by the
        // same amount), and the banner stays away.
        double rowTop() => tester.getTopLeft(find.text('doc 10.txt')).dy;
        final rowBefore = rowTop();
        await tester.drag(find.text('doc 10.txt'), const Offset(0, 40));
        await tester.pump();
        final moved = rowTop() - rowBefore;
        expect(moved, greaterThan(10));
        final first = tabsTop();
        expect(first - hiddenTabs, closeTo(moved, 1));
        await tester.drag(find.text('doc 10.txt'), const Offset(0, 25));
        await tester.pump();
        final movedMore = rowTop() - rowBefore;
        expect(movedMore, greaterThan(moved));
        expect(tabsTop() - hiddenTabs, closeTo(movedMore, 1));
        expect(find.text('Documents').hitTestable(), findsOneWidget);
        expect(nsv.outerController.position.pixels, bannerGone);

        // Fully back in, the tabs stop there and are usable, and still no
        // banner, however far the list is scrolled back while mid-list.
        await tester.drag(
          find.textContaining('doc').at(3),
          const Offset(0, 400),
        );
        await tester.pumpAndSettle();
        expect(find.widgetWithText(Tab, 'All').hitTestable(), findsOneWidget);
        expect(find.text('Continue reading').hitTestable(), findsOneWidget);
        expect(find.text('Documents').hitTestable(), findsOneWidget);
        expect(nsv.outerController.position.pixels, bannerGone);

        // Scrolling down again slides them out again.
        await tester.drag(
          find.textContaining('doc').at(3),
          const Offset(0, -300),
        );
        await tester.pumpAndSettle();
        expect(find.widgetWithText(Tab, 'All').hitTestable(), findsNothing);

        // Only at the very top of the list does the banner come back, and
        // everything is where it started.
        await tester.drag(
          find.textContaining('doc').at(3),
          const Offset(0, 3000),
        );
        await tester.pumpAndSettle();
        expect(nsv.outerController.position.pixels, 0);
        expect(find.text('Documents').hitTestable(), findsNWidgets(2));
        expect(find.widgetWithText(Tab, 'All').hitTestable(), findsOneWidget);
        expect(tabsTop(), closeTo(restTabs, 1));

        // Selection stays reachable, and Back cancels it before leaving.
        await tester.longPress(find.text('doc 01.txt'));
        // The preview reads the file, which a test's clock does not wait for.
        await tester.pump(const Duration(milliseconds: 600));
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(
          find.text('1 selected'),
          findsNothing,
          reason: 'Back cancels selection first',
        );
        expect(find.text('Explore'), findsOneWidget);
      },
    );

    testWidgets('swiping to another tab brings the slid-out tabs back', (
      tester,
    ) async {
      await openWorkspace(tester, [
        for (var i = 0; i < 40; i++) 'doc ${i.toString().padLeft(2, '0')}.txt',
        'paper.pdf',
      ]);
      await tester.drag(find.text('doc 03.txt'), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Tab, 'All').hitTestable(), findsNothing);
      await tester.drag(find.text('doc 10.txt'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Tab, 'PDF').hitTestable(), findsOneWidget);
      expect(find.text('paper.pdf').hitTestable(), findsOneWidget);
    });

    testWidgets(
      'the count, sort, view and select buttons come back with the tabs, so '
      'a selection can start from any point',
      (tester) async {
        await openWorkspace(tester, [
          for (var i = 0; i < 40; i++)
            'doc ${i.toString().padLeft(2, '0')}.txt',
        ]);
        expect(find.byTooltip('Select documents').hitTestable(), findsOne);
        await tester.drag(find.text('doc 03.txt'), const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Select documents').hitTestable(), findsNothing);
        expect(
          find.byTooltip('Sort: Name, A to Z').hitTestable(),
          findsNothing,
        );

        // A little scrolling back, mid-list, and they are there again.
        await tester.drag(find.text('doc 12.txt'), const Offset(0, 300));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Select documents').hitTestable(), findsOne);
        expect(find.byTooltip('Show as grid').hitTestable(), findsOne);
        expect(find.byTooltip('Sort: Name, A to Z').hitTestable(), findsOne);
        expect(find.text('40 documents').hitTestable(), findsOne);

        // Selecting from there needs no trip to the top, and the bar stays
        // at the top however far the list is scrolled afterwards.
        await tester.tap(find.byTooltip('Select documents'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('doc 12.txt'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected').hitTestable(), findsOne);
        expect(find.widgetWithText(Tab, 'All').hitTestable(), findsNothing);
        await tester.drag(find.text('doc 12.txt'), const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(find.text('1 selected').hitTestable(), findsOne);
        await tester.drag(
          find.byType(DocumentTile).at(4),
          const Offset(0, 250),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 selected').hitTestable(), findsOne);
        // The bar sits right under the app bar, with no gap above it.
        expect(
          tester.getTopLeft(find.byTooltip('Cancel selection')).dy -
              tester.getBottomLeft(find.byType(AppBar)).dy,
          lessThan(12),
        );
        expect(
          find.byTooltip('Select documents').hitTestable(),
          findsNothing,
          reason: 'the bar replaces the row',
        );
        await tester.tap(find.byTooltip('Cancel selection'));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsNothing);
        // Back to the plain row, which travels with the content again and
        // returns on the next scroll up.
        await tester.drag(
          find.byType(DocumentTile).at(4),
          const Offset(0, 300),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Select documents').hitTestable(), findsOne);
      },
    );

    testWidgets(
      'scrolling back brings the tabs and chips first and the count and '
      'buttons after them, each on its own',
      (tester) async {
        await openWorkspace(tester, [
          for (var i = 0; i < 40; i++)
            'doc ${i.toString().padLeft(2, '0')}.txt',
        ]);
        await tester.drag(find.text('doc 03.txt'), const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(find.text('Continue reading').hitTestable(), findsNothing);
        expect(find.byTooltip('Select documents').hitTestable(), findsNothing);

        // A little way back: the tabs and chips, and only them.
        await tester.drag(find.text('doc 12.txt'), const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(find.text('Continue reading').hitTestable(), findsOneWidget);
        expect(
          find.byTooltip('Select documents').hitTestable(),
          findsNothing,
          reason: 'the buttons come out from under the tabs afterwards',
        );
        expect(
          find.textContaining('on this device').hitTestable(),
          findsNothing,
        );

        // Further back, the buttons come out from under them.
        await tester.drag(find.text('doc 12.txt'), const Offset(0, 300));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Select documents').hitTestable(), findsOne);
        expect(find.text('Continue reading').hitTestable(), findsOneWidget);
        expect(
          find.textContaining('on this device').hitTestable(),
          findsNothing,
        );

        // Down again, the tabs go first and the buttons after them.
        await tester.drag(find.text('doc 12.txt'), const Offset(0, -60));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Select documents').hitTestable(), findsOne);
        await tester.drag(find.text('doc 12.txt'), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Select documents').hitTestable(), findsNothing);
        expect(find.text('Continue reading').hitTestable(), findsNothing);
      },
    );

    testWidgets('the tabs do not cover the selection bar mid-list', (
      tester,
    ) async {
      await openWorkspace(tester, [
        for (var i = 0; i < 40; i++) 'doc ${i.toString().padLeft(2, '0')}.txt',
      ]);
      await tester.drag(find.text('doc 03.txt'), const Offset(0, -900));
      await tester.pumpAndSettle();
      // Slide the tabs in, then select a document.
      await tester.drag(find.textContaining('doc').at(3), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Tab, 'All').hitTestable(), findsOneWidget);
      await tester.longPress(find.textContaining('doc').at(4));
      // The preview reads the file, which a test's clock does not wait for.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected').hitTestable(), findsOneWidget);
      expect(find.widgetWithText(Tab, 'All').hitTestable(), findsNothing);
      await tester.tap(find.byTooltip('Cancel selection'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsNothing);
    });

    testWidgets('pulling the list down at the top refreshes the library', (
      tester,
    ) async {
      final (documents, library) = await openWorkspace(tester, ['a.pdf']);
      var changes = 0;
      documents.loadedLibrary!.addListener(() => changes++);
      await library.toggleFavorite(
        LibraryFile(
          Uri.file('/docs/new.pdf'),
          FileDetails(name: 'new.pdf', byteLength: 10),
        ),
      );
      await tester.pumpAndSettle();
      changes = 0; // only what the pull itself causes counts
      await tester.fling(find.text('a.pdf'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(
        find.byType(RefreshIndicator),
        findsOneWidget,
        reason: 'the library list is wrapped in a pull to refresh',
      );
      expect(changes, greaterThan(0));
    });

    testWidgets('Continue reading and the search scope label', (tester) async {
      final (documents, _) = await openWorkspace(tester, ['Thesis.pdf']);
      await documents.store.savePosition(
        Uri.file('/docs/Thesis.pdf'),
        ReadingPosition(
          unit: PositionUnit.page,
          index: 4,
          total: 20,
          updated: DateTime(2026),
          name: 'Thesis.pdf',
        ),
      );
      // Without the Continue row, All opens straight on its list.
      await documents.store.setResumeCard(false);
      await tester.pumpAndSettle();
      expect(find.text('Page 5 of 20'), findsNothing);
      expect(find.textContaining('Page 5 of 20'), findsOneWidget);
      await tester.tap(find.text('Continue reading'));
      await tester.pumpAndSettle();
      expect(find.text('Thesis.pdf'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search documents'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('not the text inside documents'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'thesis');
      await tester.pumpAndSettle();
      expect(find.text('Thesis.pdf'), findsOneWidget);
    });
  });

  group('Continue reading row', () {
    testWidgets('is on All unless switched off', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final documents = DocumentServices.inMemory();
      final library = LocalLibrary();
      await library.toggleFavorite(
        LibraryFile(
          Uri.file('/docs/Thesis.pdf'),
          FileDetails(name: 'Thesis.pdf', byteLength: 1200),
        ),
      );
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async => null,
          library: library,
          documents: documents,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Documents').first);
      await tester.tap(find.text('Documents').first);
      await tester.pumpAndSettle();
      await documents.loadedLibrary!.reload();
      await documents.store.savePosition(
        Uri.file('/docs/Thesis.pdf'),
        ReadingPosition(
          unit: PositionUnit.page,
          index: 4,
          total: 20,
          updated: DateTime(2026),
          name: 'Thesis.pdf',
        ),
      );
      await tester.pumpAndSettle();
      // On unless turned off.
      expect(find.text('Continue reading'), findsWidgets);
      expect(find.text('Page 5 of 20'), findsOneWidget);

      await documents.store.setResumeCard(false);
      await tester.pumpAndSettle();
      expect(find.text('Page 5 of 20'), findsNothing);
    });
  });

  testWidgets('a CSV opens in the grid with find and go to cell', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async => memorySelection(
          'people.csv',
          utf8.encode('name,code\nAda,007\nGrace,042\n'),
        ),
      ),
    );
    await tester.tap(find.text('Open a file'));
    for (
      var i = 0;
      i < 60 && find.byType(SpreadsheetGrid).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();
    expect(find.byType(SpreadsheetGrid), findsOneWidget);
    expect(find.text('name'), findsOneWidget, reason: 'A1 in the cell bar');
    // Find sits at the bottom, within reach of a thumb.
    expect(
      tester.getCenter(find.byTooltip('Find in sheet')).dy,
      greaterThan(tester.getCenter(find.byType(SpreadsheetGrid)).dy),
    );
    await tester.tap(find.byTooltip('Find in sheet'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    // Back closes the search and keeps the sheet.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(SpreadsheetGrid), findsOneWidget);
    await tester.tap(find.byTooltip('Find in sheet'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '042');
    await tester.pumpAndSettle();
    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.text('B3'), findsOneWidget);
    expect(find.text('042'), findsWidgets, reason: 'leading zero kept');
    // Tapping a cell selects it.
    final grid = tester.getTopLeft(find.byType(SpreadsheetGrid));
    await tester.tapAt(grid + const Offset(60, 24 + 30));
    await tester.pumpAndSettle();
    expect(find.text('A2'), findsOneWidget);
    expect(find.text('Ada'), findsOneWidget);
  });

  testWidgets('XLSM workbook shows XLSM format label in file info dialog', (
    tester,
  ) async {
    final bytes = workbook({
      'Overview': '<row r="1"><c r="A1"><v>7</v></c></row>',
    });
    await tester.pumpWidget(
      PortaApp(pickFile: () async => memorySelection('macros.xlsm', bytes)),
    );
    await tester.tap(find.text('Open a file'));
    for (
      var i = 0;
      i < 60 && find.byType(SpreadsheetGrid).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pumpAndSettle();
    expect(find.byType(SpreadsheetGrid), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('File information'));
    await tester.pumpAndSettle();
    expect(find.text('Detected format: XLSM'), findsOneWidget);
  });
}
