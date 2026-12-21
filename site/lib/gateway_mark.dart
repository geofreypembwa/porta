import 'package:material_ui/material_ui.dart';

/// The PORTA gateway mark: two arches, ember outside and the text colour
/// inside. The same drawing as the app's `PortaBrand`.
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
