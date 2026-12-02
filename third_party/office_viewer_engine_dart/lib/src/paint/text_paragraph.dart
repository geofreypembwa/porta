// PORTA addition: one paragraph builder shared by layout (measuring) and
// painting, so the height reserved for text is the height that is drawn.
import 'dart:math' as math;
import 'dart:ui';

import '../fonts/font_registry.dart';
import '../model/display_list.dart';

/// Builds and lays out the paragraph for [op] at the width of its box.
Paragraph buildTextParagraph(DrawTextRawOp op) {
  final registry = FontRegistry.instance;
  final baseFamily = registry.familyFor(op.fontFamily);
  final baseSize = op.fontSizePt <= 0 ? 11.0 : op.fontSizePt;
  // Line heights are set per run rather than with a strut: a strut is
  // ignored when its font is not installed, and Word sizes each line from
  // the runs on it.
  double? runHeight(String family, double size) {
    final multiple = op.lineMultiple;
    if (multiple != null && multiple > 0) {
      return multiple * naturalLineHeight(family, size) / size;
    }
    final line = op.lineHeightPt;
    if (line == null || line <= 0) return null;
    final points = op.forceLineHeight
        ? line
        : math.max(line, naturalLineHeight(family, size));
    return points / size;
  }

  final builder = ParagraphBuilder(
    ParagraphStyle(
      textAlign: op.align,
      maxLines: op.maxLines,
      fontFamily: baseFamily,
      fontSize: baseSize,
      fontWeight: op.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: op.italic ? FontStyle.italic : FontStyle.normal,
      height: runHeight(op.fontFamily, baseSize),
      textHeightBehavior: const TextHeightBehavior(
        leadingDistribution: TextLeadingDistribution.even,
      ),
    ),
  );
  if (op.firstLineIndentPt > 0) {
    builder.addPlaceholder(
      op.firstLineIndentPt,
      0.01,
      PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      baselineOffset: 0,
    );
  }
  final runs =
      op.runs ??
      [
        TextRunSpec(
          op.text,
          fontFamily: op.fontFamily,
          fontSizePt: baseSize,
          bold: op.bold,
          italic: op.italic,
          underline: op.underline,
          color: op.color,
        ),
      ];
  for (final run in runs) {
    final size = run.fontSizePt <= 0 ? baseSize : run.fontSizePt;
    builder.pushStyle(
      TextStyle(
        color: run.color,
        fontFamily: registry.familyFor(run.fontFamily),
        fontSize: size,
        height: runHeight(run.fontFamily, size),
        fontWeight: run.bold ? FontWeight.w700 : FontWeight.w400,
        fontStyle: run.italic ? FontStyle.italic : FontStyle.normal,
        decoration: TextDecoration.combine([
          if (run.underline) TextDecoration.underline,
          if (run.strike) TextDecoration.lineThrough,
        ]),
      ),
    );
    builder.addText(run.text);
    builder.pop();
  }
  return builder.build()
    ..layout(ParagraphConstraints(width: math.max(1, op.box.width)));
}

final _natural = <String, double>{};

/// The height of one line of [family] at [sizePt] with the font's own
/// spacing: Word's "single" line spacing.
double naturalLineHeight(String family, double sizePt) {
  final resolved = FontRegistry.instance.familyFor(family);
  final size = sizePt <= 0 ? 11.0 : sizePt;
  return _natural.putIfAbsent('$resolved|$size', () {
    final builder =
        ParagraphBuilder(ParagraphStyle(fontFamily: resolved, fontSize: size))
          ..pushStyle(TextStyle(fontFamily: resolved, fontSize: size))
          ..addText('Hg');
    final paragraph = builder.build()
      ..layout(const ParagraphConstraints(width: 1000));
    final height = paragraph.height;
    paragraph.dispose();
    return height > 0 ? height : size * 1.2;
  });
}
