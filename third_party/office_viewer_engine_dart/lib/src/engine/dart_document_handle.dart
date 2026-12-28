import 'dart:ui' as ui;

import 'package:office_viewer/office_viewer.dart';

import '../model/display_list.dart';
import '../opc/package_reader.dart';
import '../paint/tile_renderer.dart';

class DartDocumentHandle implements OfficeDocumentHandle {
  DartDocumentHandle({
    required this.format,
    required this.parts,
    required this.package,
    required List<DisplayList> displayLists,
    List<ui.Image> ownedImages = const [],
    TileRenderer? tileRenderer,
  }) : _displayLists = displayLists, // ignore: prefer_initializing_formals
       _ownedImages = List<ui.Image>.from(ownedImages),
       _tileRenderer = tileRenderer ?? TileRenderer();

  final PackageReader package;
  final List<DisplayList> _displayLists;
  final List<ui.Image> _ownedImages;
  final TileRenderer _tileRenderer;
  bool _closed = false;

  @override
  final OfficeFormat format;

  @override
  final List<PartInfo> parts;

  List<DisplayList> get displayLists => _displayLists;

  @override
  Future<RenderedTile> renderTile(TileRequest request) async {
    if (_closed) {
      throw const CorruptDocumentError('Document already closed');
    }
    if (request.partIndex < 0 || request.partIndex >= parts.length) {
      throw CorruptDocumentError('Bad part index ${request.partIndex}');
    }
    return _tileRenderer.render(
      _displayLists[request.partIndex],
      request.region,
      request.scale,
    );
  }

  /// PORTA addition: finds [query] in the drawn text of each part and
  /// returns the part and the box of each match. Only text drawn as whole
  /// strings is searched; a match split across lines is not found.
  @override
  Future<List<SearchHit>> search(String query) async {
    const limit = 2000;
    final term = query.trim().toLowerCase();
    if (_closed || term.isEmpty) return const [];
    final hits = <SearchHit>[];
    for (var part = 0; part < _displayLists.length; part++) {
      for (final op in _displayLists[part].ops) {
        if (op is! DrawTextRawOp) continue;
        final text = op.text.toLowerCase();
        var from = 0;
        while (hits.length < limit) {
          final at = text.indexOf(term, from);
          if (at < 0) break;
          hits.add(SearchHit(partIndex: part, rects: [op.box]));
          from = at + term.length;
        }
        if (hits.length >= limit) return hits;
      }
    }
    return hits;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _displayLists.clear();
    _tileRenderer.dispose();
    for (final image in _ownedImages) {
      image.dispose();
    }
    _ownedImages.clear();
  }
}
