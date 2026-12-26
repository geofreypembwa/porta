import 'package:material_ui/material_ui.dart';

/// The PORTA mark: a gate, in ember, with a lit file in its doorway, in the
/// text colour. The same drawing as the app's `PortaBrand`.
class GatewayMark extends StatelessWidget {
  const GatewayMark({super.key, this.size = 28, this.inner, this.outer});

  final double size;
  final Color? inner;
  final Color? outer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: _Gateway(inner ?? scheme.onSurface, outer ?? scheme.primary),
      ),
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
