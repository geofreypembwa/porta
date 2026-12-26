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

/// The mark of the launcher icon: a gate with a lit file in its doorway.
class _Gateway extends CustomPainter {
  const _Gateway(this.inner, this.outer);
  final Color inner;
  final Color outer;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    // The icon's shapes live in a 108 square and fill 28 to 80 of it.
    canvas.scale(size.width / 62);
    canvas.translate(-23, -22.5);
    canvas.drawPath(
      Path()
        ..moveTo(33, 76)
        ..lineTo(33, 52)
        ..arcToPoint(const Offset(75, 52), radius: const Radius.circular(21))
        ..lineTo(75, 76),
      Paint()
        ..color = outer
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      Path()
        ..moveTo(45, 53)
        ..arcToPoint(const Offset(54, 44), radius: const Radius.circular(9))
        ..lineTo(56, 44)
        ..lineTo(63, 51)
        ..lineTo(63, 79)
        ..arcToPoint(const Offset(61, 81), radius: const Radius.circular(2))
        ..lineTo(47, 81)
        ..arcToPoint(const Offset(45, 79), radius: const Radius.circular(2))
        ..close(),
      Paint()..color = inner,
    );
    canvas.drawPath(
      Path()
        ..moveTo(56, 44)
        ..lineTo(63, 51)
        ..lineTo(58, 51)
        ..arcToPoint(const Offset(56, 49), radius: const Radius.circular(2))
        ..close(),
      Paint()..color = outer,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Gateway oldDelegate) =>
      inner != oldDelegate.inner || outer != oldDelegate.outer;
}
