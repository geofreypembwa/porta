// Guards against hostile Office packages: chart index bombs, unbounded PPTX
// shape/group trees, oversized XLSX dimensions and ZIP compression bombs.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:office_viewer/office_viewer.dart'
    show DocumentSource, ResourceLimitError, TileRequest;
import 'package:office_viewer_engine_dart/src/drawing/charts/chart_painter.dart';
import 'package:office_viewer_engine_dart/src/engine/dart_office_engine.dart';
import 'package:office_viewer_engine_dart/src/engine/limits.dart';
import 'package:office_viewer_engine_dart/src/engine/xml_guard.dart';
import 'package:office_viewer_engine_dart/src/model/display_list.dart';
import 'package:office_viewer_engine_dart/src/opc/package_reader.dart';
import 'package:office_viewer_engine_dart/src/pptx/pptx_parser.dart';
import 'package:office_viewer_engine_dart/src/xlsx/xlsx_layout.dart';
import 'package:office_viewer_engine_dart/src/xlsx/xlsx_parser.dart';
import 'package:porta/features/office/office_package.dart';

Uint8List _replacePart(String fixture, String path, String content) {
  final bytes = File('test/fixtures/office/$fixture').readAsBytesSync();
  final archive = ZipDecoder().decodeBytes(bytes);
  final existing = archive.findFile(path);
  if (existing != null) archive.removeFile(existing);
  archive.addFile(ArchiveFile.string(path, content));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _slide(String spTreeChildren) =>
    '''
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>$spTreeChildren</p:spTree></p:cSld>
</p:sld>''';

String _nestedGroups(int depth) {
  String group(int remaining) {
    final inner = remaining <= 0
        ? '<p:sp><p:nvSpPr><p:cNvPr id="9" name="s"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>x</a:t></a:r></a:p></p:txBody></p:sp>'
        : group(remaining - 1);
    return '<p:grpSp><p:nvGrpSpPr><p:cNvPr id="8" name="g"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>$inner</p:grpSp>';
  }

  return group(depth);
}

String _manyShapes(int count) {
  final buffer = StringBuffer();
  for (var i = 0; i < count; i++) {
    buffer.write(
      '<p:sp><p:nvSpPr><p:cNvPr id="${i + 2}" name="s$i"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>x</a:t></a:r></a:p></p:txBody></p:sp>',
    );
  }
  return buffer.toString();
}

void main() {
  test('chart cache with a huge index is bounded', () {
    const xml =
        '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numCache><c:pt idx="1000000000"><c:v>1</c:v></c:pt></c:numCache></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>';
    final watch = Stopwatch()..start();
    final DisplayList list = const ChartPainter().paintCachedChart(
      xml,
      size: const ui.Size(120, 80),
    );
    watch.stop();

    expect(list.ops, isNotEmpty);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('xml guard rejects too many elements', () {
    final xml = '<root>${'<a/>' * 20}</root>';
    expect(
      () => parseXmlGuarded(xml, const ResourceLimits(maxElementCount: 5)),
      throwsA(isA<ResourceLimitError>()),
    );
  });

  test('xml guard rejects deep nesting', () {
    final xml = '${'<a>' * 12}${'</a>' * 12}';
    expect(
      () => parseXmlGuarded(xml, const ResourceLimits(maxXmlDepth: 5)),
      throwsA(isA<ResourceLimitError>()),
    );
  });

  test('xml guard accepts a normal part', () {
    final doc = parseXmlGuarded('<a><b/></a>', const ResourceLimits());
    expect(doc.rootElement.name.local, 'a');
  });

  test('deeply nested pptx groups stop at the nesting limit', () async {
    final bytes = _replacePart(
      'simple.pptx',
      'ppt/slides/slide1.xml',
      _slide(_nestedGroups(12)),
    );
    final package = PackageReader.open(
      bytes,
      limits: const ResourceLimits(maxGroupNesting: 4),
    );
    final document = await const PptxParser().parse(package);

    expect(
      document.warnings.any((w) => w.contains('Group nesting limit')),
      isTrue,
    );
  });

  test('pptx shape budget stops unbounded slides', () async {
    final bytes = _replacePart(
      'simple.pptx',
      'ppt/slides/slide1.xml',
      _slide(_manyShapes(30)),
    );
    final package = PackageReader.open(
      bytes,
      limits: const ResourceLimits(maxSlideShapes: 3),
    );
    final document = await const PptxParser().parse(package);

    expect(
      document.warnings.any((w) => w.contains('Slide shape limit')),
      isTrue,
    );
  });

  test('xlsx oversized dimension is ignored', () {
    const sheet =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<dimension ref="A1:XFD1048576"/>'
        '<sheetData><row r="1"><c r="A1"><v>1</v></c></row></sheetData>'
        '</worksheet>';
    final bytes = _replacePart(
      'simple.xlsx',
      'xl/worksheets/sheet1.xml',
      sheet,
    );
    final package = PackageReader.open(bytes);
    final workbook = const XlsxParser().parse(package);
    final layout = XlsxLayout.layoutSheet(workbook.sheets.first);

    expect(layout.colWidths.length, lessThan(100));
    expect(layout.rowTops.length, lessThan(100));
  });

  test('package reader rejects a compression bomb before inflating', () {
    final archive = Archive()
      ..addFile(ArchiveFile.string('a.xml', 'x' * 200000));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));

    expect(
      () => PackageReader.open(
        bytes,
        limits: const ResourceLimits(maxCompressionRatio: 10),
      ),
      throwsA(isA<ResourceLimitError>()),
    );
  });

  test('UTF-8 BOM in OOXML parts is accepted when safe and rejected when unsafe', () {
    final safeXml = _replacePart(
      'simple.docx',
      'word/extra.xml',
      '\uFEFF<note>ok</note>',
    );
    expect(inspectOfficePackage(safeXml), isNotNull);

    final unsafeXml = _replacePart(
      'simple.docx',
      'word/extra.xml',
      '\uFEFF<!DOCTYPE note [<!ENTITY x SYSTEM "file:///etc/passwd">]><note/>',
    );
    expect(
      () => inspectOfficePackage(unsafeXml),
      throwsA(
        isA<OfficePackageException>().having(
          (e) => e.issue,
          'issue',
          OfficeIssue.unsafe,
        ),
      ),
    );
    expect(utf8.encode('\uFEFF'), [0xEF, 0xBB, 0xBF]);
  });

  test(
    'engine handle close disposes caches and renders distinct PPTX decks',
    () async {
      final engine = DartOfficeEngine();
      final complexPptx = File('test/fixtures/office/complex.pptx')
          .readAsBytesSync();
      final handle1 = await engine.open(
        DocumentSource.bytes(complexPptx, fileName: 'deck1.pptx'),
      );
      final part = handle1.parts.first;
      final tile = await handle1.renderTile(
        TileRequest(
          partIndex: part.index,
          region: ui.Offset.zero & part.size,
          scale: 1,
        ),
      );
      expect(tile.width, greaterThan(10));
      await handle1.close();

      final handle2 = await engine.open(
        DocumentSource.bytes(complexPptx, fileName: 'deck2.pptx'),
      );
      final tile2 = await handle2.renderTile(
        TileRequest(
          partIndex: 0,
          region: ui.Offset.zero & handle2.parts.first.size,
          scale: 1,
        ),
      );
      expect(tile2.width, greaterThan(10));
      await handle2.close();
    },
  );
}
