import 'dart:math' as math;
import 'dart:ui';

import '../drawing/charts/chart_painter.dart';
import '../drawing/shapes.dart';
import '../fonts/font_registry.dart';
import '../model/display_list.dart';
import '../model/style.dart';
import '../paint/text_paragraph.dart';
import '../pptx/preset_geometry/presets.dart';
import '../theme/theme.dart';
import 'pptx_inheritance.dart';
import 'pptx_ir.dart';

/// Builds [DisplayList] commands from merged PPTX slide IR.
class PptxLayout {
  const PptxLayout();

  /// Optional [decodedImages] maps image part path → decoded [Image].
  DisplayList layout(
    PptxSlide slide,
    OfficeTheme theme, {
    Map<String, Image>? decodedImages,
    bool applyInheritance = true,
  }) {
    final merged = applyInheritance ? const PptxInheritance().merge(slide) : slide;
    final ops = <DisplayOp>[];
    final size = merged.size;

    final bg = merged.backgroundFill?.color ?? const Color(0xFFFFFFFF);
    ops.add(FillRectOp(Rect.fromLTWH(0, 0, size.width, size.height), bg));

    for (final node in merged.shapes) {
      _emitNode(ops, node, decodedImages, theme);
    }

    return DisplayList(ops: ops, size: size);
  }

  void _emitNode(
    List<DisplayOp> ops,
    PptxShapeNode node,
    Map<String, Image>? decodedImages,
    OfficeTheme theme,
  ) {
    if (node is PptxGroup) {
      ops.add(PushTransformOp(transformMatrixFor(node.transform)));
      for (final child in node.children) {
        _emitChildInGroup(ops, child, node.transform, decodedImages, theme);
      }
      ops.add(const PopTransformOp());
      return;
    }
    if (node is PptxShape) {
      if (node.hidden) return;
      _emitShape(ops, node, node.transform, decodedImages);
      return;
    }
    if (node is PptxPicture) {
      _emitPicture(ops, node, decodedImages);
      return;
    }
    if (node is PptxTable) {
      _emitTable(ops, node, theme);
      return;
    }
    if (node is PptxChart) {
      _emitChart(ops, node);
    }
  }

  void _emitChildInGroup(
    List<DisplayOp> ops,
    PptxShapeNode child,
    ShapeTransform groupXfrm,
    Map<String, Image>? decodedImages,
    OfficeTheme theme,
  ) {
    final childXfrm = _childTransformInGroup(child.transform, groupXfrm);
    if (child is PptxShape) {
      if (child.hidden) return;
      _emitShape(ops, child, childXfrm, decodedImages);
    } else if (child is PptxPicture) {
      _emitPicture(ops, child.copyTransform(childXfrm), decodedImages);
    } else if (child is PptxTable) {
      _emitTable(
        ops,
        PptxTable(
          transform: childXfrm,
          columnWidthsPt: child.columnWidthsPt,
          rows: child.rows,
          firstRow: child.firstRow,
          bandRow: child.bandRow,
          styleId: child.styleId,
        ),
        theme,
      );
    } else if (child is PptxChart) {
      _emitChart(
        ops,
        PptxChart(
          transform: childXfrm,
          chartXml: child.chartXml,
          titleFallback: child.titleFallback,
        ),
      );
    } else if (child is PptxGroup) {
      ops.add(PushTransformOp(transformMatrixFor(childXfrm)));
      for (final gc in child.children) {
        _emitChildInGroup(ops, gc, childXfrm, decodedImages, theme);
      }
      ops.add(const PopTransformOp());
    }
  }

  ShapeTransform _childTransformInGroup(
    ShapeTransform child,
    ShapeTransform group,
  ) {
    final gw = group.childExtentW > 0 ? group.childExtentW : group.width;
    final gh = group.childExtentH > 0 ? group.childExtentH : group.height;
    if (gw <= 0 || gh <= 0) {
      return child.copyWith(
        x: group.x + child.x,
        y: group.y + child.y,
      );
    }
    final sx = group.width / gw;
    final sy = group.height / gh;
    return child.copyWith(
      x: group.x + (child.x - group.childOffsetX) * sx,
      y: group.y + (child.y - group.childOffsetY) * sy,
      width: child.width * sx,
      height: child.height * sy,
    );
  }

  void _emitShape(
    List<DisplayOp> ops,
    PptxShape shape,
    ShapeTransform xfrm,
    Map<String, Image>? decodedImages,
  ) {
    final rect = Rect.fromLTWH(0, 0, xfrm.width, xfrm.height);
    final path = presetPath(
      shape.presetGeometry,
      rect,
      adjust: shape.adjustValues,
    );

    ops.add(PushTransformOp(transformMatrixFor(xfrm)));

    switch (shape.fill) {
      case SolidShapeFill(:final color):
        ops.add(FillPathOp(path, color));
      case GradientShapeFill(:final stops, angleDeg: _):
        if (stops.isNotEmpty) {
          ops.add(FillPathOp(path, _averageGradientColor(stops)));
        }
      case null:
        break;
    }

    final outline = shape.outline;
    if (outline != null && outline.fill != null && outline.widthPt > 0) {
      ops.add(StrokePathOp(
        path,
        outline.fill!.color,
        outline.widthPt,
      ));
    }

    final body = shape.textBody;
    if (body != null && xfrm.width > 0 && xfrm.height > 0) {
      _emitTextBody(ops, body, shape.placeholderType, xfrm);
    }

    ops.add(const PopTransformOp());
  }

  /// PORTA: lays out a text frame the way PowerPoint does — inside the
  /// frame's insets, anchored top, middle or bottom, with paragraph spacing,
  /// line spacing, every run's own style, and normal autofit (the stored
  /// font scale, or shrinking until the text fits). Text that still
  /// overflows is drawn, as PowerPoint draws it, rather than cut off.
  void _emitTextBody(
    List<DisplayOp> ops,
    PptxTextBody body,
    String? placeholderType,
    ShapeTransform xfrm,
  ) {
    if (body.paragraphs.isEmpty) return;
    final left = body.insetLeftPt ?? 7.2;
    final right = body.insetRightPt ?? 7.2;
    final top = body.insetTopPt ?? 3.6;
    final bottom = body.insetBottomPt ?? 3.6;
    final innerWidth = math.max(1.0, xfrm.width - left - right);
    final innerHeight = math.max(1.0, xfrm.height - top - bottom);

    List<({DrawTextRawOp op, double before, double height, double after})> measure(
      double scale,
      double spacingScale,
    ) {
      final result = <({DrawTextRawOp op, double before, double height, double after})>[];
      for (final para in body.paragraphs) {
        final first = para.runs.isNotEmpty ? para.runs.first.style : const ComputedRunStyle(fontSizePt: 18);
        final size = (first.fontSizePt <= 0 ? 18.0 : first.fontSizePt) * scale;
        final natural = naturalLineHeight(first.fontFamily, size);
        final style = para.style;
        final exact = style.lineSpacingExactPt != null && style.lineSpacingExactPt! > 0
            ? style.lineSpacingExactPt! * scale
            : null;
        double spacing(double value) => value < 0 ? -value * natural : value * scale;
        final runs = <TextRunSpec>[
          if (para.bullet != null && para.bullet!.isNotEmpty)
            TextRunSpec(
              '${para.bullet}  ',
              fontFamily: FontRegistry.instance.familyFor(first.fontFamily),
              fontSizePt: size,
              color: first.color,
            ),
          for (final run in para.runs)
            TextRunSpec(
              run.text.isEmpty ? '' : run.text,
              fontFamily: FontRegistry.instance.familyFor(run.style.fontFamily),
              fontSizePt: (run.style.fontSizePt <= 0 ? 18.0 : run.style.fontSizePt) * scale,
              bold: run.style.bold,
              italic: run.style.italic,
              underline: run.style.underline,
              strike: run.style.strike,
              color: run.style.color,
            ),
        ];
        final hasText = runs.any((r) => r.text.isNotEmpty);
        final indent = math.max(0.0, style.indentLeftPt);
        final op = DrawTextRawOp(
          text: runs.map((r) => r.text).join(),
          box: Rect.fromLTWH(left + indent, 0, math.max(1.0, innerWidth - indent), 0),
          fontFamily: FontRegistry.instance.familyFor(first.fontFamily),
          fontSizePt: size,
          bold: first.bold,
          italic: first.italic,
          color: first.color,
          align: style.alignment,
          runs: hasText ? runs : [TextRunSpec(' ', fontFamily: first.fontFamily, fontSizePt: size)],
          lineHeightPt: exact,
          forceLineHeight: exact != null,
          lineMultiple: exact == null ? style.lineSpacingMultiple * spacingScale : null,
          firstLineIndentPt: style.indentFirstPt > 0 ? style.indentFirstPt : 0,
        );
        final built = buildTextParagraph(op);
        result.add((
          op: op,
          before: spacing(style.spaceBeforePt),
          height: built.height,
          after: spacing(style.spaceAfterPt),
        ));
        built.dispose();
      }
      return result;
    }

    double total(List<({DrawTextRawOp op, double before, double height, double after})> items) {
      var sum = 0.0;
      for (var i = 0; i < items.length; i++) {
        if (i > 0) sum += items[i].before;
        sum += items[i].height;
        if (i < items.length - 1) sum += items[i].after;
      }
      return sum;
    }

    var scale = body.fontScale ?? 1.0;
    var spacingScale = 1.0 - (body.lineSpacingReduction ?? 0);
    var items = measure(scale, spacingScale);
    var height = total(items);
    // Shrink on overflow when PowerPoint did not store a scale.
    if (body.shrinkToFit && body.fontScale == null) {
      while (height > innerHeight + 0.5 && scale > 0.4) {
        scale -= 0.05;
        spacingScale = math.max(0.8, spacingScale - 0.02);
        items = measure(scale, spacingScale);
        height = total(items);
      }
    }

    final anchor = body.anchor ?? (_isTitleLike(placeholderType) ? 'ctr' : 't');
    var y = switch (anchor) {
      'ctr' => top + (innerHeight - height) / 2,
      'b' => top + innerHeight - height,
      _ => top,
    };
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (i > 0) y += item.before;
      ops.add(item.op.movedTo(Rect.fromLTWH(item.op.box.left, y, item.op.box.width, item.height)));
      y += item.height + item.after;
    }
  }

  bool _isTitleLike(String? type) =>
      type == 'title' || type == 'ctrTitle' || type == 'subTitle';

  void _emitTable(List<DisplayOp> ops, PptxTable table, OfficeTheme theme) {
    final xfrm = table.transform;
    if (xfrm.width <= 0 || xfrm.height <= 0) return;
    if (table.rows.isEmpty) return;

    final accent = theme.colorScheme.accent1;
    final headerFill = accent;
    // Medium Style 2 – Accent 1 band: ~20% tint of accent1 toward white.
    final bandFill = _tint(accent, 0.80);
    const plainFill = Color(0xFFFFFFFF);
    final grid = table.bandRow || table.firstRow
        ? const Color(0xFFFFFFFF)
        : const Color(0xFFB0B0B0);

    // Scale grid to the graphicFrame so tables sit in the slide frame
    // instead of painting at absolute EMU sizes that look over-zoomed.
    final colCount = table.rows
        .map((r) => r.cells.length)
        .fold<int>(0, (m, n) => n > m ? n : m);
    final rawCols = <double>[
      for (var c = 0; c < colCount; c++)
        c < table.columnWidthsPt.length && table.columnWidthsPt[c] > 0
            ? table.columnWidthsPt[c]
            : (xfrm.width / (colCount == 0 ? 1 : colCount)),
    ];
    final rawRows = <double>[
      for (final row in table.rows)
        row.heightPt > 0 ? row.heightPt : 24.0,
    ];
    final sumW = rawCols.fold<double>(0, (a, b) => a + b);
    final sumH = rawRows.fold<double>(0, (a, b) => a + b);
    final scaleX = sumW > 0 ? xfrm.width / sumW : 1.0;
    final scaleY = sumH > 0 ? xfrm.height / sumH : 1.0;
    final colWs = [for (final w in rawCols) w * scaleX];
    final rowHs = [for (final h in rawRows) h * scaleY];

    ops.add(PushTransformOp(transformMatrixFor(xfrm)));

    var y = 0.0;
    for (var r = 0; r < table.rows.length; r++) {
      final row = table.rows[r];
      final rowH = rowHs[r];
      final isHeader = table.firstRow && r == 0;
      final bodyIndex = table.firstRow ? r - 1 : r;
      final isBand = table.bandRow &&
          !isHeader &&
          bodyIndex >= 0 &&
          bodyIndex.isEven;
      var x = 0.0;
      for (var c = 0; c < row.cells.length; c++) {
        final cell = row.cells[c];
        final colW = c < colWs.length ? colWs[c] : 0.0;
        final cellRect = Rect.fromLTWH(x, y, colW, rowH);
        final fill = cell.fill ??
            (isHeader
                ? headerFill
                : isBand
                    ? bandFill
                    : plainFill);
        ops.add(FillRectOp(cellRect, fill));
        ops.add(StrokePathOp(Path()..addRect(cellRect), grid, 0.75));
        if (cell.text.trim().isNotEmpty) {
          final style = cell.style;
          final textColor = isHeader
              ? const Color(0xFFFFFFFF)
              : style.color;
          ops.add(DrawTextRawOp(
            text: cell.text,
            box: Rect.fromLTWH(x + 4, y + 4, colW - 8, rowH - 6),
            fontFamily: FontRegistry.instance.familyFor(style.fontFamily),
            fontSizePt: style.fontSizePt > 0 ? style.fontSizePt : 12,
            bold: isHeader || style.bold,
            italic: style.italic,
            color: textColor,
            align: TextAlign.left,
          ));
        }
        x += colW;
      }
      y += rowH;
    }

    ops.add(const PopTransformOp());
  }

  /// Mix [color] toward white by [amount] (0 = unchanged, 1 = white).
  Color _tint(Color color, double amount) {
    final a = amount.clamp(0.0, 1.0);
    return Color.fromARGB(
      255,
      (color.r * 255 * (1 - a) + 255 * a).round().clamp(0, 255),
      (color.g * 255 * (1 - a) + 255 * a).round().clamp(0, 255),
      (color.b * 255 * (1 - a) + 255 * a).round().clamp(0, 255),
    );
  }

  void _emitChart(List<DisplayOp> ops, PptxChart chart) {
    final xfrm = chart.transform;
    if (xfrm.width <= 0 || xfrm.height <= 0) return;

    final painted = const ChartPainter().paintCachedChart(
      chart.chartXml,
      size: Size(xfrm.width, xfrm.height),
      titleFallback: chart.titleFallback ?? 'Chart',
    );

    ops.add(PushTransformOp(transformMatrixFor(xfrm)));
    ops.addAll(painted.ops);
    ops.add(const PopTransformOp());
  }

  void _emitPicture(
    List<DisplayOp> ops,
    PptxPicture pic,
    Map<String, Image>? decodedImages,
  ) {
    final image = decodedImages?[pic.imagePartPath];
    if (image == null) return;
    final rect = pic.transform.boundsRect;
    ops.add(DrawImageOp(rect, image));
  }

  Color _averageGradientColor(List<GradientStop> stops) {
    if (stops.length == 1) return stops.first.color;
    var r = 0.0, g = 0.0, b = 0.0;
    for (final s in stops) {
      r += s.color.r;
      g += s.color.g;
      b += s.color.b;
    }
    final n = stops.length;
    return Color.fromARGB(
      255,
      (r / n * 255).round().clamp(0, 255),
      (g / n * 255).round().clamp(0, 255),
      (b / n * 255).round().clamp(0, 255),
    );
  }
}

extension on PptxPicture {
  PptxPicture copyTransform(ShapeTransform t) => PptxPicture(
        transform: t,
        imagePartPath: imagePartPath,
        imageBytes: imageBytes,
        placeholderType: placeholderType,
        placeholderIdx: placeholderIdx,
      );
}
