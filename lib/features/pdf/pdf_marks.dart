import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../documents/data/document_notes.dart';

/// Turns selected text ranges into marks: one mark per page, with one
/// rectangle per line of text, so a selection over several lines is not
/// marked as one big box.
List<DocumentMark> marksFromRanges(
  MarkKind kind,
  List<PdfPageTextRange> ranges, {
  String note = '',
}) {
  final byPage = <int, List<PdfPageTextRange>>{};
  for (final range in ranges) {
    byPage.putIfAbsent(range.pageNumber, () => []).add(range);
  }
  return [
    for (final MapEntry(:key, :value) in byPage.entries)
      DocumentMark(
        kind: kind,
        page: key,
        rects: [for (final range in value) ..._lineRects(range)]
            .take(DocumentMark.maxRects)
            .toList(),
        excerpt: _excerpt(value),
        note: note,
      ),
  ];
}

List<MarkRect> _lineRects(PdfPageTextRange range) {
  final text = range.pageText;
  final rects = <MarkRect>[];
  for (final fragment in text.fragments) {
    final start = math.max(range.start, fragment.index);
    final end = math.min(range.end, fragment.end);
    if (start >= end) continue;
    final box = text.charRects.boundingRect(start: start, end: end);
    // A line break or a space at the end of a line has no width to mark.
    if (box.width <= 0 || box.height <= 0) continue;
    rects.add(MarkRect(box.left, box.top, box.right, box.bottom));
  }
  if (rects.isEmpty) {
    final box = range.bounds;
    rects.add(MarkRect(box.left, box.top, box.right, box.bottom));
  }
  return rects;
}

String _excerpt(List<PdfPageTextRange> ranges) {
  final joined = ranges
      .map((range) => range.text)
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return joined.length > DocumentMark.maxExcerpt
      ? joined.substring(0, DocumentMark.maxExcerpt)
      : joined;
}

const highlightColor = Color(0x66FFD54F);
const noteColor = Color(0x5590CAF9);
const lineColor = Color(0xFFE53935);

/// Draws [marks] over a page shown in [pageRect].
void paintDocumentMarks(
  Canvas canvas,
  Rect pageRect,
  PdfPage page,
  List<DocumentMark> marks,
) {
  for (final mark in marks) {
    for (final rect in mark.rects) {
      final box = PdfRect(
        rect.left,
        rect.top,
        rect.right,
        rect.bottom,
      ).toRectInDocument(page: page, pageRect: pageRect);
      final stroke = Paint()
        ..color = lineColor
        ..strokeWidth = math.max(1, box.height / 12);
      switch (mark.kind) {
        case MarkKind.highlight:
          canvas.drawRect(box, Paint()..color = highlightColor);
        case MarkKind.note:
          canvas.drawRect(box, Paint()..color = noteColor);
        case MarkKind.underline:
          canvas.drawLine(box.bottomLeft, box.bottomRight, stroke);
        case MarkKind.strike:
          canvas.drawLine(box.centerLeft, box.centerRight, stroke);
      }
    }
  }
}
