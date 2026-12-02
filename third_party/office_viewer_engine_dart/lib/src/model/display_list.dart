import 'dart:typed_data';
import 'dart:ui';

/// Immutable paint commands in document points.
sealed class DisplayOp {
  const DisplayOp();
}

class FillRectOp extends DisplayOp {
  const FillRectOp(this.rect, this.color);
  final Rect rect;
  final Color color;
}

class StrokePathOp extends DisplayOp {
  const StrokePathOp(this.path, this.color, this.strokeWidth);
  final Path path;
  final Color color;
  final double strokeWidth;
}

class FillPathOp extends DisplayOp {
  const FillPathOp(this.path, this.color);
  final Path path;
  final Color color;
}

class DrawParagraphOp extends DisplayOp {
  const DrawParagraphOp(this.offset, this.paragraph);
  final Offset offset;
  final Paragraph paragraph;
}

/// Text drawn at paint time (paragraph built from raw styling).
/// One styled stretch of text inside a [DrawTextRawOp] (PORTA addition).
class TextRunSpec {
  const TextRunSpec(
    this.text, {
    this.fontFamily = 'Liberation Sans',
    this.fontSizePt = 11,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.color = const Color(0xFF000000),
  });

  final String text;
  final String fontFamily;
  final double fontSizePt;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final Color color;
}

class DrawTextRawOp extends DisplayOp {
  const DrawTextRawOp({
    required this.text,
    required this.box,
    this.fontFamily = 'Liberation Sans',
    this.fontSizePt = 18,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color = const Color(0xFF000000),
    this.align = TextAlign.left,
    this.maxLines,
    this.runs,
    this.lineHeightPt,
    this.forceLineHeight = false,
    this.lineMultiple,
    this.firstLineIndentPt = 0,
  });

  /// Styled runs. When set, they replace [text] and the single style
  /// fields, which then describe the paragraph's base style (PORTA addition).
  final List<TextRunSpec>? runs;

  /// Line spacing (PORTA addition). With [lineMultiple], each run's line is
  /// that multiple of its font's own line height (Word "auto", PowerPoint
  /// percent). Otherwise [lineHeightPt] is exact when [forceLineHeight] is
  /// set, or a minimum ("at least").
  final double? lineHeightPt;
  final bool forceLineHeight;
  final double? lineMultiple;

  /// Indent of the first line only, in points (PORTA addition).
  final double firstLineIndentPt;

  /// A copy placed in another box, for paragraphs split across pages.
  DrawTextRawOp movedTo(Rect newBox) => DrawTextRawOp(
        text: text,
        box: newBox,
        fontFamily: fontFamily,
        fontSizePt: fontSizePt,
        bold: bold,
        italic: italic,
        underline: underline,
        color: color,
        align: align,
        maxLines: maxLines,
        runs: runs,
        lineHeightPt: lineHeightPt,
        forceLineHeight: forceLineHeight,
        lineMultiple: lineMultiple,
        firstLineIndentPt: firstLineIndentPt,
      );

  final String text;
  final Rect box;
  final String fontFamily;
  final double fontSizePt;
  final bool bold;
  final bool italic;
  final bool underline;
  final Color color;
  final TextAlign align;
  final int? maxLines;

  FontWeight get fontWeight => bold ? FontWeight.w700 : FontWeight.w400;
}

class DrawImageOp extends DisplayOp {
  const DrawImageOp(this.rect, this.image, {this.opacity = 1.0});
  final Rect rect;
  final Image image;
  final double opacity;
}

/// Image bytes decoded at tile-render time (layout stays sync).
class DrawImageBytesOp extends DisplayOp {
  const DrawImageBytesOp(this.rect, this.bytes, {this.opacity = 1.0});
  final Rect rect;
  final Uint8List bytes;
  final double opacity;
}

class PushClipOp extends DisplayOp {
  const PushClipOp(this.rect);
  final Rect rect;
}

class PopClipOp extends DisplayOp {
  const PopClipOp();
}

class PushTransformOp extends DisplayOp {
  const PushTransformOp(this.matrix);
  final Float64List matrix;
}

class PopTransformOp extends DisplayOp {
  const PopTransformOp();
}

class PushOpacityOp extends DisplayOp {
  const PushOpacityOp(this.opacity);
  final double opacity;
}

class PopOpacityOp extends DisplayOp {
  const PopOpacityOp();
}

class DisplayList {
  const DisplayList({required this.ops, required this.size});

  final List<DisplayOp> ops;
  final Size size;

  static DisplayList blankWhite(Size size) => DisplayList(
        size: size,
        ops: [
          FillRectOp(
            Rect.fromLTWH(0, 0, size.width, size.height),
            const Color(0xFFFFFFFF),
          ),
        ],
      );
}
