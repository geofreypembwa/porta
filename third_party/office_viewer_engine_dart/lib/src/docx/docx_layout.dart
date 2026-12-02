import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../drawing/charts/chart_painter.dart';
import '../model/display_list.dart';
import '../model/style.dart';
import '../paint/text_paragraph.dart';
import 'docx_model.dart';
import 'docx_table_layout.dart';

/// Paginates a [DocxDocument] into per-page display lists (points).
///
/// PORTA changes (see PORTA_CHANGES.md): paragraphs and tables continue on
/// the next page instead of running off the bottom; line heights follow
/// Word (single spacing is the font's own line height, "at least" is a
/// minimum, "exact" is fixed); first-line indents apply to the first line
/// only; each run keeps its own font, size, weight, colour and decoration;
/// inline pictures follow the paragraph alignment; table rows are sized
/// from their measured content and never shrink below their stored height.
class DocxLayout {
  const DocxLayout();

  List<DisplayList> layout(DocxDocument doc) {
    final section = doc.sections.isNotEmpty
        ? doc.sections.first
        : _defaultSection();
    final pageSize = ui.Size(section.pageWidthPt, section.pageHeightPt);
    if (doc.body.isEmpty) return [DisplayList.blankWhite(pageSize)];

    final state = _LayoutState(section);
    final body = doc.body;
    DocParagraph? previous;
    for (var index = 0; index < body.length; index++) {
      final block = body[index];
      switch (block) {
        case DocSectionBreak():
          state.breakPage();
          previous = null;
        case DocParagraph():
          final next =
              index + 1 < body.length && body[index + 1] is DocParagraph
              ? body[index + 1] as DocParagraph
              : null;
          _paragraph(state, block, previous, next);
          previous = block;
        case DocTable():
          _table(state, block);
          previous = null;
      }
    }

    _paintHeadersFooters(doc, state.pages);
    _appendFootnotes(doc, state.pages, section);

    return [
      for (final page in state.pages)
        DisplayList(
          size: pageSize,
          ops: [
            FillRectOp(
              ui.Rect.fromLTWH(0, 0, pageSize.width, pageSize.height),
              const ui.Color(0xFFFFFFFF),
            ),
            ...page.ops,
          ],
        ),
    ];
  }

  DocSection _defaultSection() => const DocSection.withMargins(
    pageWidthPt: 612,
    pageHeightPt: 792,
    contentLeftPt: 72,
    contentTopPt: 72,
    contentRightPt: 72,
    contentBottomPt: 72,
  );

  // Paragraphs -------------------------------------------------------------

  void _paragraph(
    _LayoutState state,
    DocParagraph block,
    DocParagraph? previous,
    DocParagraph? next,
  ) {
    final style = block.paraStyle;
    if (block.pageBreakBefore) state.breakPage();

    final suppressBefore = _contextualSuppress(previous, block);
    // Word drops space before a paragraph that starts a later page.
    if (!suppressBefore && !(state.atTop && state.pages.length > 1)) {
      state.y += style.spaceBeforePt;
    }

    final isList = block.isList && block.listLabel != null;
    final left = state.contentLeft + style.indentLeftPt;
    final width =
        (state.contentWidth - style.indentLeftPt - style.indentRightPt).clamp(
          1.0,
          state.contentWidth,
        );
    // A positive first-line indent moves only the first line. Hanging
    // indents outside lists keep the body position.
    final firstIndent = !isList && style.indentFirstPt > 0
        ? style.indentFirstPt
        : 0.0;
    final baseStyle = _firstTextStyle(block);

    var runs = <TextRunSpec>[];
    var label = isList ? block.listLabel : null;
    var sawPageBreak = false;
    var hadContent = false;
    var firstChunk = true;

    void flush({bool emptyLine = false}) {
      if (runs.isEmpty && !emptyLine) return;
      _emitText(
        state,
        runs: runs,
        base: runs.isEmpty ? baseStyle : null,
        paragraph: style,
        left: left,
        width: width,
        firstIndent: firstChunk ? firstIndent : 0,
        label: label,
      );
      label = null;
      firstChunk = false;
      runs = [];
    }

    for (final run in block.runs) {
      if (run.field != null &&
          run.field!.instruction.toUpperCase().contains('PAGE')) {
        runs.add(_spec('${state.pages.length}', run.style));
        hadContent = true;
        continue;
      }
      if (run.brKind == DocBreakKind.page) {
        flush();
        state.breakPage();
        sawPageBreak = true;
        continue;
      }
      if (run.brKind == DocBreakKind.line) {
        runs.add(_spec('\n', run.style));
        continue;
      }
      if (run.image != null || run.chart != null) {
        flush();
        _object(state, run, style.alignment, left, width);
        hadContent = true;
        firstChunk = false;
        continue;
      }
      if (run.tab) {
        runs.add(_spec('\t', run.style));
        hadContent = true;
        continue;
      }
      if (run.text.isNotEmpty) {
        runs.add(_spec(run.text, run.style));
        hadContent = true;
      }
    }

    final pageBreakOnly = sawPageBreak && !hadContent && !isList;
    if (runs.isNotEmpty || label != null) {
      flush();
    } else if (!hadContent && !pageBreakOnly) {
      // An empty paragraph still takes one line, as in Word.
      flush(emptyLine: true);
    }

    final borderWidth = style.borderBottomWidthPt;
    final borderColor = style.borderBottomColor;
    if (borderWidth > 0 && borderColor != null) {
      state.y += style.borderBottomSpacePt;
      state.page.ops.add(
        FillRectOp(
          ui.Rect.fromLTWH(
            state.contentLeft,
            state.y,
            state.contentWidth,
            borderWidth,
          ),
          borderColor,
        ),
      );
      state.y += borderWidth + 2;
    }

    final suppressAfter = suppressBefore || _contextualSuppress(block, next);
    if (!suppressAfter && !pageBreakOnly) state.y += style.spaceAfterPt;
  }

  ComputedRunStyle _firstTextStyle(DocParagraph block) {
    for (final run in block.runs) {
      if (run.text.isNotEmpty) return run.style;
    }
    return block.runs.isNotEmpty
        ? block.runs.first.style
        : const ComputedRunStyle();
  }

  TextRunSpec _spec(String text, ComputedRunStyle style) => TextRunSpec(
    text,
    fontFamily: style.fontFamily,
    fontSizePt: style.fontSizePt,
    bold: style.bold,
    italic: style.italic,
    underline: style.underline,
    strike: style.strike,
    color: style.color,
  );

  /// Word's line spacing: "exact" and "at least" in points, otherwise a
  /// multiple of each font's own line height ("single" is 1.0).
  ({double? height, bool force, double? multiple}) _lineBox(
    ComputedParaStyle style,
  ) {
    final exact = style.lineSpacingExactPt;
    if (exact != null && exact > 0) {
      return (height: exact, force: !style.lineSpacingAtLeast, multiple: null);
    }
    return (height: null, force: false, multiple: style.lineSpacingMultiple);
  }

  DrawTextRawOp _textOp({
    required List<TextRunSpec> runs,
    required ComputedParaStyle style,
    required ui.Rect box,
    double firstIndent = 0,
    TextRunSpec? base,
  }) {
    final first =
        base ?? (runs.isNotEmpty ? runs.first : const TextRunSpec(''));
    final line = _lineBox(style);
    return DrawTextRawOp(
      text: runs.isEmpty ? '' : runs.map((r) => r.text).join(),
      box: box,
      fontFamily: first.fontFamily,
      fontSizePt: first.fontSizePt,
      bold: first.bold,
      italic: first.italic,
      underline: first.underline,
      color: first.color,
      align: style.alignment,
      runs: runs.isEmpty
          ? [
              TextRunSpec(
                ' ',
                fontFamily: first.fontFamily,
                fontSizePt: first.fontSizePt,
              ),
            ]
          : runs,
      lineHeightPt: line.height,
      forceLineHeight: line.force,
      lineMultiple: line.multiple,
      firstLineIndentPt: firstIndent,
    );
  }

  /// Draws text at the current position and continues it on following
  /// pages line by line when it does not fit, avoiding a single first or
  /// last line on its own page where possible.
  void _emitText(
    _LayoutState state, {
    required List<TextRunSpec> runs,
    required ComputedParaStyle paragraph,
    required double left,
    required double width,
    double firstIndent = 0,
    String? label,
    ComputedRunStyle? base,
  }) {
    final op = _textOp(
      runs: runs,
      style: paragraph,
      box: ui.Rect.fromLTWH(left, 0, width, 0),
      firstIndent: firstIndent,
      base: base == null ? null : _spec(' ', base),
    );
    final built = buildTextParagraph(op);
    final total = built.height;
    final heights = [
      for (final line in built.computeLineMetrics()) line.height,
    ];
    built.dispose();
    if (heights.isEmpty) heights.add(total);

    var consumed = 0.0;
    var index = 0;
    var labelPending = label;
    while (index < heights.length) {
      final available = state.contentBottom - state.y;
      var take = 0.0;
      var count = 0;
      while (index + count < heights.length &&
          take + heights[index + count] <= available + 0.01) {
        take += heights[index + count];
        count++;
      }
      final remaining = heights.length - index;
      if (count == 0 || (count == 1 && remaining > 1 && !state.atTop)) {
        // Nothing fits, or only an orphaned first line: start a new page.
        if (!state.atTop) {
          state.newPage();
          continue;
        }
        // A line taller than the page is drawn anyway.
        count = math.max(1, count);
        take = heights[index];
      } else if (count < remaining && count == remaining - 1 && count >= 3) {
        // Keep at least two lines together at the top of the next page.
        count--;
        take -= heights[index + count];
      }
      final whole = index == 0 && count == heights.length;
      final page = state.page;
      if (labelPending != null) {
        final gutter =
            (left -
                    (state.contentLeft +
                        paragraph.indentLeftPt +
                        paragraph.indentFirstPt))
                .clamp(10.0, 48.0);
        page.ops.add(
          _textOp(
            runs: [
              TextRunSpec(
                labelPending,
                fontFamily: op.fontFamily,
                fontSizePt: op.fontSizePt,
                bold: op.bold,
                italic: op.italic,
                color: op.color,
              ),
            ],
            style: ComputedParaStyle(
              alignment: ui.TextAlign.right,
              lineSpacingExactPt: heights.first,
            ),
            box: ui.Rect.fromLTWH(
              left - gutter,
              state.y,
              gutter - 3,
              heights.first,
            ),
          ),
        );
        labelPending = null;
      }
      final box = ui.Rect.fromLTWH(left, state.y - consumed, width, total);
      if (whole) {
        page.ops.add(op.movedTo(box));
      } else {
        page.ops
          ..add(PushClipOp(ui.Rect.fromLTWH(0, state.y, state.pageWidth, take)))
          ..add(op.movedTo(box))
          ..add(const PopClipOp());
      }
      state.y += take;
      consumed += take;
      index += count;
      if (index < heights.length) state.newPage();
    }
  }

  void _object(
    _LayoutState state,
    DocRun run,
    ui.TextAlign alignment,
    double left,
    double width,
  ) {
    final chart = run.chart;
    final image = run.image;
    final placement = chart?.placement ?? image!.placement;
    final wrap = chart?.wrap ?? image!.wrap;
    var objectWidth = chart?.widthPt ?? image!.widthPt;
    var objectHeight = chart?.heightPt ?? image!.heightPt;
    // A picture taller than the text area is scaled to fit one page.
    final maxHeight = state.contentBottom - state.contentTop;
    if (objectHeight > maxHeight && objectHeight > 0) {
      objectWidth *= maxHeight / objectHeight;
      objectHeight = maxHeight;
    }
    final flows =
        placement == DocImagePlacement.inline || wrap == DocWrapType.topBottom;
    if (state.y + objectHeight > state.contentBottom && !state.atTop) {
      state.newPage();
    }
    double x;
    if (placement == DocImagePlacement.inline) {
      x = switch (alignment) {
        ui.TextAlign.center => left + (width - objectWidth) / 2,
        ui.TextAlign.right || ui.TextAlign.end => left + width - objectWidth,
        _ => left,
      };
    } else {
      x = left + (chart?.offsetLeftPt ?? image!.offsetLeftPt);
    }
    final top =
        state.y +
        (placement == DocImagePlacement.inline ? 0 : (chart?.offsetTopPt ?? 0));
    final page = state.page;
    if (chart != null) {
      final painted = const ChartPainter().paintCachedChart(
        chart.chartXml,
        size: ui.Size(objectWidth, objectHeight),
        titleFallback: 'Chart',
      );
      page.ops
        ..add(
          PushTransformOp(
            Float64List.fromList([
              1,
              0,
              0,
              0,
              0,
              1,
              0,
              0,
              0,
              0,
              1,
              0,
              x,
              top,
              0,
              1,
            ]),
          ),
        )
        ..addAll(painted.ops)
        ..add(const PopTransformOp());
    } else {
      final rect = ui.Rect.fromLTWH(x, top, objectWidth, objectHeight);
      final bytes = image!.bytes;
      page.ops.add(
        bytes != null && bytes.isNotEmpty
            ? DrawImageBytesOp(rect, bytes)
            : FillRectOp(rect, const ui.Color(0xFFE0E0E0)),
      );
    }
    if (flows) state.y += objectHeight;
  }

  bool _contextualSuppress(DocParagraph? a, DocParagraph? b) {
    if (a == null || b == null) return false;
    if (!a.paraStyle.contextualSpacing && !b.paraStyle.contextualSpacing) {
      return false;
    }
    if (a.isList && b.isList && a.numId != null && a.numId == b.numId) {
      return true;
    }
    if (a.pStyleId != null && a.pStyleId == b.pStyleId) return true;
    return false;
  }

  // Tables -----------------------------------------------------------------

  static const _cellPadding = 5.4;

  double _cellHeight(DocTableCell cell, double widthPt) {
    final width = math.max(1.0, widthPt - _cellPadding * 2);
    var height = 2.0;
    for (final block in cell.blocks) {
      if (block is DocParagraph) {
        final runs = _cellRuns(block);
        final op = _textOp(
          runs: runs,
          style: block.paraStyle,
          box: ui.Rect.fromLTWH(0, 0, width, 0),
          base: runs.isEmpty ? _spec(' ', _firstTextStyle(block)) : null,
        );
        final built = buildTextParagraph(op);
        height +=
            block.paraStyle.spaceBeforePt +
            built.height +
            block.paraStyle.spaceAfterPt;
        built.dispose();
      } else if (block is DocTable) {
        height += block.rows.length * 18.0;
      }
    }
    return height + 2;
  }

  List<TextRunSpec> _cellRuns(DocParagraph block) => [
    for (final run in block.runs)
      if (run.text.isNotEmpty)
        _spec(run.text, run.style)
      else if (run.tab)
        _spec('\t', run.style)
      else if (run.brKind == DocBreakKind.line)
        _spec('\n', run.style),
  ];

  void _table(_LayoutState state, DocTable table) {
    const tableLayout = DocxTableLayout();
    final edges = <double>[];
    final cells = tableLayout.layout(
      table,
      state.contentWidth,
      measureCell: _cellHeight,
      rowEdges: edges,
    );
    if (cells.isEmpty || edges.length < 2) return;
    var maxCol = 0;
    for (final cell in cells) {
      maxCol = math.max(maxCol, cell.col + cell.colSpan);
    }

    // Assign each row to a page: rows that do not fit move to the next page.
    final rowCount = edges.length - 1;
    final rowPage = List<_PageBuilder?>.filled(rowCount, null);
    final rowShift = List<double>.filled(rowCount, 0);
    var offset = 0.0;
    var top = state.y;
    var firstOnPage = 0;
    for (var row = 0; row < rowCount; row++) {
      final bottom = top + edges[row + 1] - offset;
      if (bottom > state.contentBottom + 0.01 &&
          (row > firstOnPage || !state.atTop)) {
        state.newPage();
        offset = edges[row];
        top = state.y;
        firstOnPage = row;
      }
      rowPage[row] = state.page;
      rowShift[row] = top - offset;
    }

    for (final placement in cells) {
      final page = rowPage[placement.row]!;
      final shift = rowShift[placement.row];
      final r = placement.rect;
      var rect = ui.Rect.fromLTWH(
        state.contentLeft + r.left,
        shift + r.top,
        r.width,
        r.height,
      );
      // A merged cell that crosses a page break is cut at the page bottom.
      if (rect.bottom > state.contentBottom && rect.top < state.contentBottom) {
        rect = ui.Rect.fromLTRB(
          rect.left,
          rect.top,
          rect.right,
          state.contentBottom,
        );
      }
      final cell = placement.cell;
      if (cell.shading != null) page.ops.add(FillRectOp(rect, cell.shading!));

      final borders = <DisplayBorderOp>[];
      paintTableBorders(
        borders,
        placement,
        tableBorders: table.borders,
        rowCount: rowCount,
        colCount: maxCol,
      );

      final width = math.max(1.0, rect.width - _cellPadding * 2);
      var contentHeight = 0.0;
      final ops = <DisplayOp>[];
      var cy = 2.0;
      for (final inner in cell.blocks) {
        if (inner is! DocParagraph) continue;
        final runs = _cellRuns(inner);
        cy += inner.paraStyle.spaceBeforePt;
        final op = _textOp(
          runs: runs,
          style: inner.paraStyle,
          box: ui.Rect.fromLTWH(rect.left + _cellPadding, cy, width, 0),
          base: runs.isEmpty ? _spec(' ', _firstTextStyle(inner)) : null,
        );
        final built = buildTextParagraph(op);
        final height = built.height;
        built.dispose();
        if (runs.isNotEmpty) {
          ops.add(op.movedTo(ui.Rect.fromLTWH(op.box.left, cy, width, height)));
        }
        cy += height + inner.paraStyle.spaceAfterPt;
      }
      contentHeight = cy;
      final verticalShift = switch (cell.verticalAlign) {
        DocVerticalAlign.center => math.max(
          0.0,
          (rect.height - contentHeight) / 2,
        ),
        DocVerticalAlign.bottom => math.max(0.0, rect.height - contentHeight),
        DocVerticalAlign.top => 0.0,
      };
      page.ops.add(PushClipOp(rect));
      for (final op in ops) {
        final text = op as DrawTextRawOp;
        page.ops.add(
          text.movedTo(text.box.shift(ui.Offset(0, rect.top + verticalShift))),
        );
      }
      page.ops.add(const PopClipOp());
      for (final border in borders) {
        final box = border.rect.toRect().shift(
          ui.Offset(state.contentLeft, shift),
        );
        page.ops.add(
          StrokePathOp(
            ui.Path()..addRect(box),
            border.border.color,
            border.border.widthPt,
          ),
        );
      }
    }
    state.y = top + edges.last - offset;
  }

  // Headers, footers and notes ---------------------------------------------

  void _paintHeadersFooters(DocxDocument doc, List<_PageBuilder> pages) {
    final section = pages.first.section;
    final header = section.headerRelId != null
        ? doc.headers[section.headerRelId!]
        : null;
    final footer = section.footerRelId != null
        ? doc.footers[section.footerRelId!]
        : null;

    for (final page in pages) {
      if (header != null) {
        final text = _blocksPlainText(header.blocks);
        if (text.isNotEmpty) {
          page.ops.insert(
            0,
            DrawTextRawOp(
              text: text,
              box: ui.Rect.fromLTWH(
                section.contentLeftPt,
                section.headerDistancePt,
                section.contentWidthPt,
                24,
              ),
              fontSizePt: 10,
            ),
          );
        }
      }
      if (footer != null) {
        final text = _blocksPlainText(footer.blocks);
        if (text.isNotEmpty) {
          page.ops.add(
            DrawTextRawOp(
              text: text,
              box: ui.Rect.fromLTWH(
                section.contentLeftPt,
                section.pageHeightPt - section.footerDistancePt - 24,
                section.contentWidthPt,
                24,
              ),
              fontSizePt: 10,
            ),
          );
        }
      }
    }
  }

  void _appendFootnotes(
    DocxDocument doc,
    List<_PageBuilder> pages,
    DocSection section,
  ) {
    if (doc.footnotes.isEmpty || pages.isEmpty) return;
    final last = pages.last;
    var y = section.pageHeightPt - section.contentBottomPt - 40;
    for (final note in doc.footnotes) {
      final text = _blocksPlainText(note.blocks);
      if (text.isEmpty) continue;
      last.ops.add(
        DrawTextRawOp(
          text: '${note.id}. $text',
          box: ui.Rect.fromLTWH(
            section.contentLeftPt,
            y,
            section.contentWidthPt,
            14,
          ),
          fontSizePt: 9,
        ),
      );
      y += 14;
    }
  }

  String _blocksPlainText(List<DocBodyBlock> blocks) {
    final buffer = StringBuffer();
    for (final block in blocks) {
      if (block is DocParagraph) {
        for (final run in block.runs) {
          buffer.write(run.text);
        }
        buffer.write(' ');
      }
    }
    return buffer.toString().trim();
  }
}

class _LayoutState {
  _LayoutState(this.section)
    : contentTop = section.contentTopPt,
      contentBottom = section.pageHeightPt - section.contentBottomPt,
      contentLeft = section.contentLeftPt,
      contentWidth = section.contentWidthPt,
      pageWidth = section.pageWidthPt {
    pages.add(_PageBuilder(section, pageNumber: 1));
    y = contentTop;
  }

  final DocSection section;
  final double contentTop;
  final double contentBottom;
  final double contentLeft;
  final double contentWidth;
  final double pageWidth;
  final pages = <_PageBuilder>[];
  double y = 0;

  _PageBuilder get page => pages.last;

  /// At the top of a page with nothing drawn on it yet.
  bool get atTop => page.ops.isEmpty && y <= contentTop + 0.5;

  void newPage() {
    pages.add(_PageBuilder(section, pageNumber: pages.length + 1));
    y = contentTop;
  }

  /// Starts a new page unless the current one is still empty.
  void breakPage() {
    if (page.ops.isNotEmpty || y > contentTop + 0.5) {
      newPage();
    } else {
      y = contentTop;
    }
  }
}

class _PageBuilder {
  _PageBuilder(this.section, {required this.pageNumber});

  final DocSection section;
  final int pageNumber;
  final List<DisplayOp> ops = [];
}
