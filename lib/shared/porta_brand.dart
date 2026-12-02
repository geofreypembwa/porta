import 'package:material_ui/material_ui.dart';

class PortaBrand extends StatelessWidget {
  const PortaBrand({super.key, this.stacked = false, this.size = 28});

  final bool stacked;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wordmark = Text(
      'PORTA',
      style: theme.textTheme.titleLarge?.copyWith(
        fontSize: stacked ? size * .48 : null,
        fontWeight: FontWeight.w800,
        letterSpacing: .6,
      ),
    );
    final mark = CustomPaint(
      size: Size.square(size),
      painter: _Gateway(theme.colorScheme.onSurface, theme.colorScheme.primary),
    );
    return stacked
        ? Column(mainAxisSize: MainAxisSize.min, children: [mark, wordmark])
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              mark,
              const SizedBox(width: 8),
              Flexible(child: wordmark),
            ],
          );
  }
}

class _Gateway extends CustomPainter {
  const _Gateway(this.inner, this.outer);
  final Color inner;
  final Color outer;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 96, size.height / 96);
    for (final (inset, top, radius, width, color) in [
      (11.0, 48.0, 37.0, 11.0, outer),
      (30.0, 49.0, 18.0, 10.0, inner),
    ]) {
      final path = Path()
        ..moveTo(inset, 82)
        ..lineTo(inset, top)
        ..arcToPoint(Offset(96 - inset, top), radius: Radius.circular(radius))
        ..lineTo(96 - inset, 82);
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Gateway oldDelegate) =>
      inner != oldDelegate.inner || outer != oldDelegate.outer;
}
