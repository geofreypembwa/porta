import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:office_viewer/office_viewer.dart' as engine;
import 'package:office_viewer_engine_dart/office_viewer_engine_dart.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/office/office_package.dart';

import 'support/test_file_access.dart';

Uint8List fixture(String name) =>
    File('test/fixtures/office/$name').readAsBytesSync();

Uint8List withPart(
  String name,
  List<int> data, {
  String document = 'simple.docx',
}) {
  final archive = ZipDecoder().decodeBytes(fixture(document));
  final previous = archive.findFile(name);
  if (previous != null) archive.removeFile(previous);
  archive.addFile(ArchiveFile.bytes(name, data));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Matcher failsWith(OfficeIssue issue) => throwsA(
  isA<OfficePackageException>().having((e) => e.issue, 'issue', issue),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final kind in OfficeKind.values) {
    final extension = kind.label.toLowerCase();
    for (final complexity in ['simple', 'complex', 'mixed']) {
      test('renders actual $complexity $extension fixture', () async {
        final package = inspectOfficePackage(
          fixture('$complexity.$extension'),
        )!;
        expect(package.kind, kind);
        final document = await DartOfficeEngine().open(
          engine.DocumentSource.bytes(
            package.bytes,
            fileName: 'fixture.$extension',
          ),
        );
        try {
          expect(document.parts, isNotEmpty);
          if (kind == OfficeKind.workbook) {
            expect(
              document.parts.map((part) => part.name),
              complexity == 'simple' ? ['Overview'] : ['Overview', 'Details'],
            );
          }
          if (kind == OfficeKind.presentation) {
            expect(document.parts.length, complexity == 'simple' ? 1 : 2);
          }
          for (final part in document.parts) {
            final tile = await document.renderTile(
              engine.TileRequest(
                partIndex: part.index,
                region: ui.Offset.zero & part.size,
                scale: 1,
              ),
            );
            expect(tile.width, greaterThan(10));
            expect(tile.height, greaterThan(10));
            var darkPixels = 0;
            for (var i = 0; i < tile.rgba.length; i += 4) {
              if (tile.rgba[i + 3] == 255 &&
                  tile.rgba[i] < 200 &&
                  tile.rgba[i + 1] < 200 &&
                  tile.rgba[i + 2] < 200) {
                darkPixels++;
              }
            }
            expect(darkPixels, greaterThan(20));
          }
        } finally {
          await document.close();
        }
      });
    }
  }

  test('omits unsupported embedded vector artwork only from the preview', () {
    final original = withPart('word/media/diagram.wmf', [1, 2, 3]);
    final package = inspectOfficePackage(original)!;
    expect(package.omittedImages, 1);
    expect(
      ZipDecoder().decodeBytes(original).findFile('word/media/diagram.wmf'),
      isNotNull,
    );
    expect(
      ZipDecoder()
          .decodeBytes(package.bytes)
          .findFile('word/media/diagram.wmf'),
      isNull,
    );
  });

  test(
    'routes valid Office signatures even with misleading extensions',
    () async {
      for (final kind in OfficeKind.values) {
        final result = await routeFile(
          memorySelection(
            'misleading.txt',
            fixture('mixed.${kind.label.toLowerCase()}'),
          ),
        );
        if (kind == OfficeKind.workbook) {
          // Workbooks are shown by PORTA's own spreadsheet grid.
          expect(result, isA<SpreadsheetRoute>());
        } else {
          expect(
            result,
            isA<OfficeRoute>().having((r) => r.kind, 'kind', kind),
          );
        }
      }
    },
  );

  test(
    'preserves metadata for ordinary archives and rejects corrupt Office',
    () async {
      final zip = ZipEncoder().encode(
        Archive()..addFile(ArchiveFile.string('notes.txt', 'Hello')),
      );
      expect(
        await routeFile(memorySelection('notes.zip', zip)),
        isA<MetadataRoute>(),
      );
      expect(
        await routeFile(memorySelection('notes.docx', zip)),
        isA<OfficeProblemRoute>().having(
          (r) => r.issue,
          'issue',
          OfficeIssue.corrupt,
        ),
      );
      final bytes = fixture('simple.pptx');
      expect(
        () => inspectOfficePackage(bytes.sublist(0, 500)),
        failsWith(OfficeIssue.corrupt),
      );
    },
  );

  test(
    'preserves saved and missing formula results separately from literals',
    () {
      final package = inspectOfficePackage(fixture('mixed.xlsx'))!;
      final formulas = package.formulas['Overview']!;
      expect(formulas.map((f) => f.cell), ['B6', 'B7']);
      expect(formulas.first.savedValue, '21');
      expect(formulas.last.savedValue, isNull);
      expect(formulas.every((f) => f.expression.isNotEmpty), isTrue);
    },
  );

  test('rejects traversal, colliding names, and oversized components', () {
    expect(
      () => inspectOfficePackage(
        withPart('../outside.xml', utf8.encode('<note/>')),
      ),
      failsWith(OfficeIssue.unsafe),
    );
    expect(
      () => inspectOfficePackage(
        withPart('WORD/document.xml', utf8.encode('<note/>')),
      ),
      failsWith(OfficeIssue.unsafe),
    );
    expect(
      () => inspectOfficePackage(
        withPart('word/extra.xml', Uint8List(4 * 1024 * 1024 + 1)),
      ),
      failsWith(OfficeIssue.tooLarge),
    );
  });

  test('rejects active content, external images, and XML declarations', () {
    // Embedded objects, such as the workbook behind a chart, are left out
    // of the preview and counted instead of refusing the document.
    final embedded = inspectOfficePackage(
      withPart('word/embeddings/note.bin', [1, 2, 3]),
    )!;
    expect(embedded.omittedObjects, 1);
    expect(
      ZipDecoder()
          .decodeBytes(embedded.bytes)
          .findFile('word/embeddings/note.bin'),
      isNull,
    );
    expect(
      () => inspectOfficePackage(
        withPart(
          'word/_rels/document.xml.rels',
          utf8.encode(
            '<Relationships><Relationship Id="rId1" Type="image" '
            'TargetMode="External" Target="https://example.invalid/image.png"/>'
            '</Relationships>',
          ),
        ),
      ),
      failsWith(OfficeIssue.unsafe),
    );
    expect(
      () => inspectOfficePackage(
        withPart(
          'word/extra.xml',
          utf8.encode(
            '<!DOCTYPE note [<!ENTITY label "plain words">]><note>&label;</note>',
          ),
        ),
      ),
      failsWith(OfficeIssue.unsafe),
    );
  });

  test('normalizes logical left-to-right Word alignment in the preview', () {
    const ns = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
    const body =
        '<w:body><w:p><w:pPr><w:jc w:val="end"/>'
        '<w:ind w:start="720" w:end="240"/></w:pPr><w:r><w:t>Text</w:t></w:r>'
        '</w:p></w:body>';
    final input = withPart(
      'word/document.xml',
      utf8.encode('<w:document xmlns:w="$ns">$body</w:document>'),
    );
    final processed = inspectOfficePackage(input)!;
    final xml = utf8.decode(
      ZipDecoder()
          .decodeBytes(processed.bytes)
          .findFile('word/document.xml')!
          .readBytes()!,
    );
    expect(xml, contains('w:val="right"'));
    expect(xml, contains('w:left="720"'));
    expect(xml, contains('w:right="240"'));
    final rtlInput = withPart(
      'word/document.xml',
      utf8.encode(
        '<w:document xmlns:w="$ns">${body.replaceFirst('<w:pPr>', '<w:pPr><w:bidi/>')}</w:document>',
      ),
    );
    final rtlXml = utf8.decode(
      ZipDecoder()
          .decodeBytes(inspectOfficePackage(rtlInput)!.bytes)
          .findFile('word/document.xml')!
          .readBytes()!,
    );
    expect(rtlXml, contains('w:val="end"'));
    expect(rtlXml, isNot(contains('w:left=')));
  });

  test(
    'keeps the worksheet and saved values when charts are omitted',
    () async {
      final archive = ZipDecoder().decodeBytes(fixture('mixed.xlsx'));
      final sheet = archive.findFile('xl/worksheets/sheet1.xml')!;
      archive.addFile(
        ArchiveFile.string(
          sheet.name,
          utf8
              .decode(sheet.readBytes()!)
              .replaceFirst(
                '</worksheet>',
                '<drawing xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="rIdChartDrawing"/></worksheet>',
              ),
        ),
      );
      archive.addFile(
        ArchiveFile.string(
          'xl/charts/chart1.xml',
          '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:chart/></c:chartSpace>',
        ),
      );
      final input = Uint8List.fromList(ZipEncoder().encode(archive));
      final package = inspectOfficePackage(input)!;
      expect(package.omittedWorkbookDrawings, isTrue);
      expect(package.formulas['Overview']!.first.savedValue, '21');
      final output = ZipDecoder().decodeBytes(package.bytes);
      expect(output.findFile('xl/charts/chart1.xml'), isNull);
      expect(
        utf8.decode(output.findFile(sheet.name)!.readBytes()!),
        isNot(contains('rIdChartDrawing')),
      );
      final document = await DartOfficeEngine().open(
        engine.DocumentSource.bytes(package.bytes, fileName: 'charts.xlsx'),
      );
      try {
        expect(document.parts.map((part) => part.name), [
          'Overview',
          'Details',
        ]);
        final part = document.parts.first;
        final tile = await document.renderTile(
          engine.TileRequest(
            partIndex: part.index,
            region: ui.Offset.zero & part.size,
            scale: 1,
          ),
        );
        expect(tile.width, greaterThan(10));
      } finally {
        await document.close();
      }
    },
  );

  test('preserves slide rendering when an embedded raster exceeds the image budget', () async {
    final oversized = File('test/fixtures/images/sample.png').readAsBytesSync();
    ByteData.sublistView(oversized).setUint32(16, 8193);
    final input = withPart(
      'ppt/media/oversized.png',
      oversized,
      document: 'complex.pptx',
    );
    final package = inspectOfficePackage(input)!;
    expect(package.omittedImages, 1);
    final document = await DartOfficeEngine().open(
      engine.DocumentSource.bytes(package.bytes, fileName: 'slides.pptx'),
    );
    try {
      expect(document.parts.length, 2);
      final part = document.parts.first;
      final tile = await document.renderTile(
        engine.TileRequest(
          partIndex: part.index,
          region: ui.Offset.zero & part.size,
          scale: 1,
        ),
      );
      expect(tile.width, greaterThan(10));
    } finally {
      await document.close();
    }
  });

  test('rejects an oversized sparse worksheet grid at admission', () {
    expect(
      () => inspectOfficePackage(
        withPart(
          'xl/worksheets/sheet1.xml',
          utf8.encode(
            '<worksheet><sheetData><row r="100000"><c r="Z100000"><v>1</v></c>'
            '</row></sheetData></worksheet>',
          ),
          document: 'simple.xlsx',
        ),
      ),
      failsWith(OfficeIssue.worksheetBounds),
    );
  });
}
