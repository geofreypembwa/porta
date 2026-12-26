import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../spreadsheet/sheet_model.dart';

/// Pictures drawn by PORTA for documents that have no page to render: the
/// first lines of a text file, or the first cells of a spreadsheet. They are
/// drawn from text already read, with plain painting only. Nothing in a file
/// is run, followed or fetched.

const _paper = Color(0xFFFCFBF8);
const _ink = Color(0xFF2B2B2B);
const _rule = Color(0xFFD9D6CF);
const _header = Color(0xFFEDEAE2);

/// The text between the tags. One pass along the file: patterns that look
/// ahead for a closing tag take very long on a file that never closes one.
String _withoutMarkup(String html) {
  final lower = html.toLowerCase();
  final out = StringBuffer();
  var at = 0;
  while (at < html.length) {
    final open = html.indexOf('<', at);
    if (open < 0) break;
    out.write(html.substring(at, open));
    final comment = lower.startsWith('<!--', open);
    final end = comment
        ? lower.indexOf('-->', open + 4)
        : lower.indexOf('>', open + 1);
    // What is never closed is dropped with the rest.
    if (end < 0) return out.toString();
    at = end + (comment ? 3 : 1);
    if (comment) continue;
    final tag = _tagName.matchAsPrefix(lower, open + 1)?.group(0) ?? '';
    if (tag == 'script' || tag == 'style' || tag == 'head') {
      final close = lower.indexOf('</$tag', at);
      final after = close < 0 ? -1 : lower.indexOf('>', close);
      if (after < 0) return out.toString();
      at = after + 1;
    }
    final closing = lower.startsWith('/', open + 1)
        ? _tagName.matchAsPrefix(lower, open + 2)?.group(0)
        : null;
    out.write(tag == 'br' || _blocks.contains(closing) ? '\n' : ' ');
  }
  out.write(html.substring(at));
  return out.toString();
}

final _tagName = RegExp('[a-z][a-z0-9]*');
const _blocks = {'p', 'div', 'li', 'tr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// The text of an HTML file without its markup, scripts or styles, for the
/// preview only. Not a parser: it keeps what a reader would see first.
String htmlToPreviewText(String html) {
  var text = _withoutMarkup(html);
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"');
  return text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}

/// A page-like card with the first lines of [text], in a small monospace
/// face. [width] is in pixels; the card is a little taller than wide.
Future<ui.Image?> renderTextCard(String text, {int width = 240}) async {
  final lines = text
      .split(RegExp(r'\r?\n'))
      .map((line) => line.replaceAll('\t', '    '))
      .take(24)
      .toList();
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  if (lines.isEmpty) return null;
  final height = (width * 1.3).round();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = _paper,
  );
  const margin = 16.0;
  final fontSize = width / 17;
  final lineHeight = fontSize * 1.45;
  var y = margin;
  for (final line in lines) {
    if (y + lineHeight > height - margin / 2) break;
    if (line.trim().isNotEmpty) {
      final painter = TextPainter(
        text: TextSpan(
          text: line.length > 60 ? line.substring(0, 60) : line,
          style: TextStyle(
            color: _ink,
            fontSize: fontSize,
            fontFamily: 'monospace',
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: width - 2 * margin);
      painter.paint(canvas, Offset(margin, y));
      painter.dispose();
    }
    y += lineHeight;
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

/// A grid with the first cells of [sheet]: up to [maxRows] rows and
/// [maxColumns] columns, the first row shaded as a header.
Future<ui.Image?> renderTableCard(
  Worksheet sheet, {
  int width = 240,
  int maxRows = 11,
  int maxColumns = 4,
}) async {
  final rows = math.min(sheet.usedRows, maxRows);
  final columns = math.min(sheet.usedColumns, maxColumns);
  if (rows == 0 || columns == 0) return null;
  final height = (width * 1.3).round();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = _paper,
  );
  const margin = 10.0;
  final cellWidth = (width - 2 * margin) / columns;
  final rowHeight = math.min(26.0, (height - 2 * margin) / math.max(rows, 8));
  final fontSize = rowHeight * 0.5;
  final line = Paint()
    ..color = _rule
    ..strokeWidth = 1;
  canvas.drawRect(
    Rect.fromLTWH(margin, margin, width - 2 * margin, rowHeight),
    Paint()..color = _header,
  );
  for (var row = 0; row < rows; row++) {
    final top = margin + row * rowHeight;
    for (var column = 0; column < columns; column++) {
      final cell = sheet.cell(row, column);
      final value = cell?.text ?? '';
      if (value.isEmpty) continue;
      final painter = TextPainter(
        text: TextSpan(
          text: value.length > 24 ? value.substring(0, 24) : value,
          style: TextStyle(
            color: _ink,
            fontSize: fontSize,
            fontWeight: row == 0 ? FontWeight.w700 : FontWeight.w400,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: cellWidth - 8);
      painter.paint(
        canvas,
        Offset(
          margin + column * cellWidth + 4,
          top + (rowHeight - painter.height) / 2,
        ),
      );
      painter.dispose();
    }
  }
  for (var row = 0; row <= rows; row++) {
    final y = margin + row * rowHeight;
    canvas.drawLine(
      Offset(margin, y),
      Offset(margin + columns * cellWidth, y),
      line,
    );
  }
  for (var column = 0; column <= columns; column++) {
    final x = margin + column * cellWidth;
    canvas.drawLine(
      Offset(x, margin),
      Offset(x, margin + rows * rowHeight),
      line,
    );
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}
