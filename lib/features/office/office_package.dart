import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart' hide FileAccess;
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';

import '../files/file_access.dart';

const officeMaxBytes = 16 * 1024 * 1024;
const _maxXmlBytes = 4 * 1024 * 1024;
const _maxEntries = 1500;

enum OfficeKind {
  word('DOCX', 'word/document.xml', 'wordprocessingml.document'),
  workbook('XLSX', 'xl/workbook.xml', 'spreadsheetml.sheet'),
  presentation('PPTX', 'ppt/presentation.xml', 'presentationml.presentation');

  const OfficeKind(this.label, this.mainPart, this.contentTypeSuffix);
  final String label;
  final String mainPart;
  final String contentTypeSuffix;

  String get contentType =>
      'application/vnd.openxmlformats-officedocument.$contentTypeSuffix.main+xml';

  static bool matchesHint(String? extension, String? mime) => values.any(
    (kind) =>
        extension == kind.label.toLowerCase() ||
        mime == kind.contentType.replaceFirst('.main+xml', ''),
  );
}

enum OfficeIssue {
  corrupt('This is not a readable DOCX, XLSX or PPTX document.'),
  encrypted(
    'This file may be password-protected or in a legacy Office format. Try an unencrypted DOCX, XLSX or PPTX copy.',
  ),
  unsupported('This Office file uses a feature PORTA cannot preview yet.'),
  legacy(
    'Preview unavailable for this legacy Office file. Use a DOCX, XLSX or PPTX copy.',
  ),
  tooLarge('This Office document exceeds Porta’s preview limits.'),
  worksheetBounds(
    'The worksheet spans too many rows or columns for PORTA. Try a copy containing a smaller range.',
  ),
  xmlComplexity(
    'This document contains a part with too many elements or nested objects to preview safely.',
  ),
  unsafe(
    'This Office document contains components Porta cannot safely preview.',
  ),
  inaccessible('Porta could not read this Office file. Choose it again.');

  const OfficeIssue(this.message);
  final String message;
}

class OfficePackageException implements Exception {
  const OfficePackageException(this.issue);
  final OfficeIssue issue;
}

class OfficeFormula {
  const OfficeFormula(this.cell, this.expression, this.savedValue);
  final String cell;
  final String expression;
  final String? savedValue;
}

class OfficePackage {
  const OfficePackage(
    this.kind,
    this.bytes,
    this.formulas, {
    this.omittedImages = 0,
    this.omittedObjects = 0,
    this.omittedFonts = false,
    this.omittedWorkbookDrawings = false,
  });

  /// Fonts embedded in the document, which the preview does not use.
  final bool omittedFonts;

  final int omittedImages;

  /// Embedded objects (chart data workbooks, OLE objects) left out of the
  /// preview. They are never opened or run.
  final int omittedObjects;
  final bool omittedWorkbookDrawings;
  final OfficeKind kind;
  final Uint8List bytes;
  final Map<String, List<OfficeFormula>> formulas;
}

bool hasOfficeZipHeader(Uint8List prefix) =>
    prefix.length >= 4 &&
    prefix[0] == 0x50 &&
    prefix[1] == 0x4b &&
    prefix[2] == 0x03 &&
    prefix[3] == 0x04;

Future<OfficePackage?> readOfficePackage(FileAccess file) async {
  try {
    final bytes = await file.readAll(maxBytes: officeMaxBytes);
    return await Isolate.run(() => inspectOfficePackage(bytes));
  } on FileReadException catch (error) {
    throw OfficePackageException(
      error.failure == FileReadFailure.tooLarge
          ? OfficeIssue.tooLarge
          : OfficeIssue.inaccessible,
    );
  }
}

/// Admit only bounded, passive OOXML. Nothing is extracted to disk.
OfficePackage? inspectOfficePackage(Uint8List bytes) {
  if (bytes.length > officeMaxBytes) _fail(OfficeIssue.tooLarge);
  try {
    final directory = ZipDirectory();
    final names = <String>{};
    final paths = <String>{};
    var expandedBytes = 0;
    for (final header in directory.headers(
      InputMemoryStream(bytes),
      verify: true,
    )) {
      final path = header.filename;
      final lower = path.toLowerCase();
      final segments = path.split('/');
      if (path.length > 240 ||
          path.contains(RegExp(r'[:\\\x00-\x1f\x7f?#%]')) ||
          segments.first.isEmpty ||
          segments.any((segment) => segment == '..' || segment == '.') ||
          !names.add(lower) ||
          header.externalFileAttributes >> 16 & 0xf000 == 0xa000 ||
          header.generalPurposeBitFlag & 1 != 0 ||
          (header.compressionMethod != 0 && header.compressionMethod != 8) ||
          header.diskNumberStart != 0) {
        _fail(OfficeIssue.unsafe);
      }
      final local = header.file;
      if (local == null ||
          local.uncompressedSize != header.uncompressedSize ||
          local.compressedSize != header.compressedSize ||
          local.flags & 1 != 0 ||
          local.unsupportedMethod != null) {
        _fail(OfficeIssue.corrupt);
      }
      paths.add(path);
      final size = header.uncompressedSize;
      expandedBytes += size;
      if (size < 0 ||
          size > (_isXml(lower) ? _maxXmlBytes : 12 * 1024 * 1024) ||
          size > (header.compressedSize + 1024) * 100 ||
          expandedBytes > 48 * 1024 * 1024 ||
          names.length > _maxEntries) {
        _fail(OfficeIssue.tooLarge);
      }
    }
    if (paths.isEmpty || directory.filePosition < 0) _fail(OfficeIssue.corrupt);
    if (!paths.contains('[Content_Types].xml')) return null;
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    if (archive.length != paths.length) _fail(OfficeIssue.corrupt);
    final contentTypes = _readXml(archive.findFile('[Content_Types].xml')!);
    final types = _elements(contentTypes, 'Override').toList();
    final recognized = OfficeKind.values
        .where(
          (kind) => types.any(
            (entry) =>
                entry.getAttribute('ContentType') == kind.contentType &&
                entry.getAttribute('PartName') == '/${kind.mainPart}',
          ),
        )
        .toList();
    if (recognized.isEmpty) return null;
    if (recognized.length != 1) _fail(OfficeIssue.unsafe);
    final kind = recognized.single;
    if (!paths.contains(kind.mainPart)) _fail(OfficeIssue.corrupt);

    final packageTypes = contentTypes.rootElement.childElements.map(
      (entry) => (entry.getAttribute('ContentType') ?? '').toLowerCase(),
    );
    if (packageTypes.any(
      (type) =>
          const ['macroenabled', 'vbaproject', 'activex'].any(type.contains),
    )) {
      _fail(OfficeIssue.unsafe);
    }

    final workbookParts = <String, XmlDocument>{};
    var imagePixels = 0;
    var xmlBytes = 0;
    var workbookGrid = 0;
    final skippedParts = <ArchiveFile>[];
    final replacements = <ArchiveFile>[];
    final wordParts = <String, XmlDocument>{};
    final containsWorkbookCharts =
        kind == OfficeKind.workbook &&
        names.any((name) => name.startsWith('xl/charts/'));
    var omittedWorkbookDrawings = false;
    var omittedImages = 0;
    var omittedObjects = 0;
    var omittedFonts = false;
    final mediaPart = RegExp(r'^(word|xl|ppt)/media/[^/]+$');
    for (final part in archive.files) {
      if (!part.isFile) continue;
      final path = part.name;
      final lower = path.toLowerCase();
      // Embedded objects, such as the workbook behind a chart or an OLE
      // object, are inert data for the preview. They are left out rather
      // than refusing the whole document, which is what made documents with
      // charts fail to open before.
      if (lower.contains('/embeddings/')) {
        skippedParts.add(part);
        omittedObjects++;
        continue;
      }
      if (lower.contains('/externallinks/') ||
          lower.endsWith('/connections.xml') ||
          lower.contains('/activex/')) {
        _fail(OfficeIssue.unsafe);
      }
      if (_isXml(lower)) {
        xmlBytes += part.size;
        if (xmlBytes > 12 * 1024 * 1024) _fail(OfficeIssue.tooLarge);
        final xml = path == '[Content_Types].xml'
            ? contentTypes
            : _readXml(part);
        if (lower.endsWith('.rels')) _checkRelationships(xml);
        if (kind == OfficeKind.word &&
            lower.startsWith('word/') &&
            lower.endsWith('.xml')) {
          wordParts[path] = xml;
        }
        if (kind == OfficeKind.workbook && lower.startsWith('xl/')) {
          final isSheet = xml.rootElement.name.local == 'worksheet';
          if (isSheet) {
            workbookGrid += _limitWorksheet(xml);
            if (workbookGrid > 100000) _fail(OfficeIssue.worksheetBounds);
            if (containsWorkbookCharts) {
              final drawings = xml.rootElement.childElements
                  .where((element) => element.name.local == 'drawing')
                  .toList();
              if (drawings.isNotEmpty) {
                omittedWorkbookDrawings = true;
                for (final drawing in drawings) {
                  drawing.parent!.children.remove(drawing);
                }
                replacements.add(ArchiveFile.string(path, xml.toXmlString()));
              }
            }
          }
          // Unbounded chart anchors can expand the grid independently of cells.
          // Omit worksheet drawings in a chart-bearing workbook as a group.
          if (containsWorkbookCharts &&
              (lower.startsWith('xl/charts/') ||
                  lower.startsWith('xl/drawings/'))) {
            skippedParts.add(part);
            omittedWorkbookDrawings = true;
          }
          if (isSheet ||
              path == kind.mainPart ||
              path == 'xl/_rels/workbook.xml.rels') {
            workbookParts[path] = xml;
          }
        }
      } else {
        // Raster dimensions are checked before Flutter can decode pixels.
        final data = part.readBytes();
        if (data == null) _fail(OfficeIssue.corrupt);
        if (RegExp(r'^(word|xl|ppt)/printersettings/[^/]+[.]bin$')
            .hasMatch(lower)) {
          skippedParts.add(part);
          continue;
        }
        // This package cover thumbnail is metadata, not a page or slide image.
        if (RegExp(r'^docprops/thumbnail[.](png|jpe?g)$').hasMatch(lower)) {
          skippedParts.add(part);
          continue;
        }
        final embedded = mediaPart.hasMatch(lower);
        if (embedded &&
            const [
              '.emf',
              '.wmf',
              '.svg',
              '.tif',
              '.tiff',
              '.bmp',
              '.gif',
              '.webp',
              '.ico',
            ].any(lower.endsWith)) {
          // These formats are never sent to a decoder or an SVG interpreter.
          skippedParts.add(part);
          omittedImages++;
          continue;
        }
        final (width, height) = _imageDimensions(data);
        if (width < 1 || height < 1) {
          // Not a PNG or JPEG the preview can draw: embedded fonts, audio,
          // video, digital signatures or other binary data. It is inert for
          // the preview, so it is left out instead of refusing the whole
          // document, which made such files fail to open before.
          skippedParts.add(part);
          if (RegExp(r'^(word|ppt)/fonts/').hasMatch(lower)) {
            omittedFonts = true;
          } else if (embedded && RegExp(r'[.](png|jpe?g)$').hasMatch(lower)) {
            omittedImages++;
          } else if (embedded) {
            omittedObjects++;
          }
          continue;
        }
        final pixels = width * height;
        if (width > 8192 || height > 8192 || pixels > 8 * 1000 * 1000) {
          if (!embedded) _fail(OfficeIssue.tooLarge);
          skippedParts.add(part);
          omittedImages++;
          continue;
        }
        if (imagePixels + pixels > 24 * 1000 * 1000) {
          if (!embedded) _fail(OfficeIssue.tooLarge);
          skippedParts.add(part);
          omittedImages++;
          continue;
        }
        imagePixels += pixels;
      }
    }
    // The engine recognizes physical left/right properties only. Map logical
    // equivalents when the Word parts contain no right-to-left settings.
    if (!wordParts.values.any(
      (xml) =>
          _elements(xml, 'bidi').isNotEmpty || _elements(xml, 'rtl').isNotEmpty,
    )) {
      for (final part in wordParts.entries) {
        if (_normalizeWordAlignment(part.value)) {
          replacements.add(
            ArchiveFile.string(part.key, part.value.toXmlString()),
          );
        }
      }
    }
    final formulas = kind == OfficeKind.workbook
        ? _readFormulas(workbookParts)
        : const <String, List<OfficeFormula>>{};
    // Only the bounded, in-memory preview reaches the renderer.
    for (final part in skippedParts) {
      archive.removeFile(part);
    }
    for (final part in replacements) {
      if (part.size > _maxXmlBytes) _fail(OfficeIssue.tooLarge);
      // Replace the original part instead of appending a duplicate entry.
      final existing = archive.findFile(part.name);
      if (existing != null) archive.removeFile(existing);
      archive.addFile(part);
    }
    final preview = skippedParts.isEmpty && replacements.isEmpty
        ? bytes
        : Uint8List.fromList(ZipEncoder().encode(archive));
    if (preview.length > officeMaxBytes) _fail(OfficeIssue.tooLarge);
    return OfficePackage(
      kind,
      preview,
      formulas,
      omittedImages: omittedImages,
      omittedObjects: omittedObjects,
      omittedFonts: omittedFonts,
      omittedWorkbookDrawings: omittedWorkbookDrawings,
    );
  } on ArchiveException {
    _fail(OfficeIssue.corrupt);
  } on FormatException {
    _fail(OfficeIssue.corrupt);
  } on XmlException {
    _fail(OfficeIssue.corrupt);
  } on RangeError {
    _fail(OfficeIssue.corrupt);
  } on StateError {
    _fail(OfficeIssue.corrupt);
  }
}

bool _isXml(String path) => path.endsWith('.xml') || path.endsWith('.rels');

XmlDocument _readXml(ArchiveFile part) {
  final bytes = part.readBytes();
  if (bytes == null) _fail(OfficeIssue.corrupt);
  var source = utf8.decode(bytes);
  if (source.startsWith('\uFEFF')) source = source.substring(1);
  if (source.contains(RegExp(r'<!\s*(DOCTYPE|ENTITY)', caseSensitive: false))) {
    _fail(OfficeIssue.unsafe);
  }
  var depth = 0;
  var count = 0;
  for (final event in parseEvents(source)) {
    if (event is XmlStartElementEvent) {
      count++;
      if (!event.isSelfClosing) depth++;
      if (count > 80000 || depth > 64) _fail(OfficeIssue.xmlComplexity);
    } else if (event is XmlEndElementEvent) {
      depth--;
    }
  }
  return XmlDocument.parse(source);
}

void _checkRelationships(XmlDocument xml) {
  for (final relationship in _elements(xml, 'Relationship')) {
    final target = relationship.getAttribute('Target') ?? '';
    // Ordinary hyperlinks are inert in the raster canvas. Reject all other
    // external relationships, including linked images and spreadsheets.
    if (relationship.getAttribute('TargetMode')?.toLowerCase() == 'external' &&
        relationship.getAttribute('Type')?.endsWith('/hyperlink') == true) {
      continue;
    }
    final uri = Uri.tryParse(target);
    if (relationship.getAttribute('TargetMode')?.toLowerCase() == 'external' ||
        uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        target.contains(RegExp(r'[:\\\x00-\x1f\x7f%]'))) {
      _fail(OfficeIssue.unsafe);
    }
  }
}

Iterable<XmlElement> _elements(XmlNode parent, String name) => parent
    .descendants
    .whereType<XmlElement>()
    .where((element) => element.name.local == name);

bool _normalizeWordAlignment(XmlDocument xml) {
  const wordNamespace =
      'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  const sides = {'start': 'left', 'end': 'right'};
  var changed = false;
  for (final element in _elements(xml, 'pPr')) {
    for (final property in element.childElements) {
      if (property.name.namespaceUri != wordNamespace) continue;
      if (property.name.local == 'jc') {
        final value = property.getAttributeNode(
          'val',
          namespace: wordNamespace,
        );
        final side = sides[value?.value];
        if (side != null) {
          value!.value = side;
          changed = true;
        }
      } else if (property.name.local == 'ind') {
        for (final side in sides.entries) {
          final value = property.getAttributeNode(
            side.key,
            namespace: wordNamespace,
          );
          if (value != null) {
            property.setAttribute(
              side.value,
              value.value,
              namespace: wordNamespace,
            );
            changed = true;
          }
        }
      }
    }
  }
  return changed;
}

// The renderer paints grid lines for the complete used rectangle. Bound
// dimensions and merged areas even when the actual cell list is sparse.
int _limitWorksheet(XmlDocument worksheet) {
  var lastColumn = 10;
  var lastRow = 25;
  var mergedArea = 0;
  final address = RegExp(r'^([A-Z]{1,3})([1-9][0-9]{0,6})$');
  for (final element in worksheet.descendants.whereType<XmlElement>()) {
    final kind = element.name.local;
    if (kind != 'c' && kind != 'mergeCell') continue;
    final reference = element.getAttribute(kind == 'c' ? 'r' : 'ref');
    if (reference == null) _fail(OfficeIssue.corrupt);
    final corners = reference.split(':');
    if (corners.length != (kind == 'c' ? 1 : 2)) {
      _fail(OfficeIssue.corrupt);
    }
    final positions = <(int, int)>[];
    for (final corner in corners) {
      final match = address.firstMatch(corner);
      if (match == null) _fail(OfficeIssue.corrupt);
      var column = 0;
      for (final letter in match[1]!.codeUnits) {
        column = column * 26 + letter - 64;
      }
      final row = int.parse(match[2]!);
      if (column > lastColumn) lastColumn = column;
      if (row > lastRow) lastRow = row;
      positions.add((column, row));
    }
    if (kind == 'mergeCell') {
      mergedArea +=
          ((positions.last.$1 - positions.first.$1).abs() + 1) *
          ((positions.last.$2 - positions.first.$2).abs() + 1);
    }
    if (lastColumn * lastRow > 50000 || mergedArea > 25000) {
      _fail(OfficeIssue.worksheetBounds);
    }
  }
  return lastColumn * lastRow;
}

Map<String, List<OfficeFormula>> _readFormulas(Map<String, XmlDocument> parts) {
  final workbook = parts[OfficeKind.workbook.mainPart];
  if (workbook == null || workbook.rootElement.name.local != 'workbook') {
    _fail(OfficeIssue.corrupt);
  }
  final relationships = parts['xl/_rels/workbook.xml.rels'];
  if (relationships == null) return const {};
  final targets = {
    for (final entry in _elements(relationships, 'Relationship'))
      entry.getAttribute('Id'): entry.getAttribute('Target') ?? '',
  };
  final result = <String, List<OfficeFormula>>{};
  for (final sheet in _elements(workbook, 'sheet')) {
    final state = sheet.getAttribute('state');
    if (state == 'hidden' || state == 'veryHidden') continue;
    final name = sheet.getAttribute('name');
    final id = sheet.attributes.where((a) => a.name.local == 'id').firstOrNull;
    if (name == null || id == null) continue;
    final target = targets[id.value];
    if (target == null) continue;
    final path = Uri(path: '/xl/workbook.xml')
        .resolve(target)
        .path
        .substring(1);
    final worksheet = parts[path];
    if (worksheet == null) continue;
    final formulas = <OfficeFormula>[];
    for (final cell in _elements(worksheet, 'c')) {
      final address = cell.getAttribute('r');
      final formula = cell.childElements
          .where((e) => e.name.local == 'f')
          .firstOrNull;
      if (formula == null || address == null) continue;
      final saved = cell.childElements
          .where((e) => e.name.local == 'v')
          .firstOrNull
          ?.innerText;
      formulas.add(
        OfficeFormula(
          address,
          formula.innerText,
          saved == null || saved.isEmpty ? null : saved,
        ),
      );
      if (formulas.length > 2000) _fail(OfficeIssue.tooLarge);
    }
    if (formulas.isNotEmpty) result[name] = formulas;
  }
  return result;
}

(int, int) _imageDimensions(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length >= 24 &&
      data.getUint32(0) == 0x89504e47 &&
      data.getUint32(4) == 0x0d0a1a0a &&
      data.getUint32(8) == 13 &&
      data.getUint32(12) == 0x49484452) {
    // APNG can multiply decoded memory across frames. Only admit still images.
    var offset = 8;
    while (offset + 12 <= bytes.length) {
      final size = data.getUint32(offset);
      if (size > bytes.length - offset - 12) return (0, 0);
      if (data.getUint32(offset + 4) == 0x6163544c) return (0, 0);
      offset += 12 + size;
    }
    return (data.getUint32(16), data.getUint32(20));
  }
  if (bytes.length < 4 || data.getUint16(0) != 0xffd8) return (0, 0);
  var offset = 2;
  while (offset + 4 <= bytes.length && bytes[offset++] == 0xff) {
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset + 3 > bytes.length) break;
    final marker = bytes[offset++];
    if (marker == 0xda || marker == 0xd9) break;
    final size = data.getUint16(offset);
    if (size < 2 || size > bytes.length - offset) break;
    if (const {0xc0, 0xc1, 0xc2}.contains(marker) && size >= 8) {
      return (data.getUint16(offset + 5), data.getUint16(offset + 3));
    }
    offset += size;
  }
  return (0, 0);
}

Never _fail(OfficeIssue issue) => throw OfficePackageException(issue);
