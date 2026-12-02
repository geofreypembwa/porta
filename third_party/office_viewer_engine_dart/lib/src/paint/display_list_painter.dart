import 'dart:ui';

import '../model/display_list.dart';
import 'text_paragraph.dart';

class DisplayListPainter {
  const DisplayListPainter();

  static void paint(Canvas canvas, DisplayList list) {
    const painter = DisplayListPainter();
    painter._paint(canvas, list);
  }

  void _paint(Canvas canvas, DisplayList list) {
    for (final op in list.ops) {
      switch (op) {
        case FillRectOp(:final rect, :final color):
          final paint = Paint()..color = color;
          canvas.drawRect(rect, paint);
        case StrokePathOp(:final path, :final color, :final strokeWidth):
          final paint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth;
          canvas.drawPath(path, paint);
        case FillPathOp(:final path, :final color):
          final paint = Paint()..color = color;
          canvas.drawPath(path, paint);
        case DrawParagraphOp(:final offset, :final paragraph):
          canvas.drawParagraph(paragraph, offset);
        case DrawTextRawOp():
          // PORTA: shared builder keeps painting identical to layout.
          final paragraph = buildTextParagraph(op);
          canvas.drawParagraph(paragraph, Offset(op.box.left, op.box.top));
          paragraph.dispose();
        case DrawImageOp(:final rect, :final image, :final opacity):
          final paint = Paint()..color = Color.fromRGBO(255, 255, 255, opacity);
          canvas.drawImageRect(
            image,
            Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
            rect,
            paint,
          );
        case DrawImageBytesOp(:final rect):
          // Prefer TileRenderer resolving bytes → DrawImageOp first.
          canvas.drawRect(rect, Paint()..color = const Color(0xFFE0E0E0));
        case PushClipOp(:final rect):
          canvas.save();
          canvas.clipRect(rect);
        case PopClipOp():
          canvas.restore();
        case PushTransformOp(:final matrix):
          canvas.save();
          canvas.transform(matrix);
        case PopTransformOp():
          canvas.restore();
        case PushOpacityOp(:final opacity):
          canvas.saveLayer(
            null,
            Paint()..color = Color.fromRGBO(255, 255, 255, opacity),
          );
        case PopOpacityOp():
          canvas.restore();
      }
    }
  }
}
