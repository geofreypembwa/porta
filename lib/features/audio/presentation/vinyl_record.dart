import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

/// Where the progress arc starts and ends on the right of the record, in
/// degrees from the three o'clock position (positive is downwards).
const vinylArcStart = -38.0;
const vinylArcEnd = 38.0;

/// The record of the landscape player: a tinted disc with grooves, the cover
/// as its label, a tonearm that rests on it while playing and swings off when
/// paused, and an arc on the rim that shows how far the song has played and
/// can be dragged to seek.
///
/// The widget is laid out in a box of [diameter] plus room all round for the
/// arc and the tonearm; its centre is the disc's centre. The label turns while
/// [playing], unless the system asks for no animation.
class VinylRecord extends StatefulWidget {
  const VinylRecord({
    super.key,
    required this.diameter,
    required this.label,
    required this.playing,
    required this.progress,
    required this.disc,
    required this.accent,
    this.onSeek,
    this.onTap,
  });

  /// The disc's diameter.
  final double diameter;

  /// The cover, built for the diameter of the label (it is clipped to a
  /// circle here).
  final Widget Function(double labelDiameter) label;

  final bool playing;

  /// How far the song has played, 0 to 1.
  final double progress;

  /// The colour of the disc, tinted from the cover.
  final Color disc;

  /// The colour of the arc's played part.
  final Color accent;

  /// Called with the fraction (0 to 1) a finger chose on the arc.
  final ValueChanged<double>? onSeek;

  /// Called when the record itself is tapped.
  final VoidCallback? onTap;

  /// Room around the disc for the arc and the tonearm, on every side, as a
  /// share of its diameter.
  static const margin = 0.34;

  @override
  State<VinylRecord> createState() => _VinylRecordState();
}

class _VinylRecordState extends State<VinylRecord>
    with TickerProviderStateMixin {
  // One turn takes a little under four seconds: a slow 33 rpm.
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );
  late final AnimationController _arm = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  double? _dragging;

  @override
  void initState() {
    super.initState();
    _arm.value = widget.playing ? 1 : 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _apply();
  }

  @override
  void didUpdateWidget(VinylRecord old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) _apply();
  }

  void _apply() {
    final still = MediaQuery.disableAnimationsOf(context);
    if (widget.playing && !still) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
    final target = widget.playing ? 1.0 : 0.0;
    if (still) {
      _arm.value = target;
    } else {
      unawaited(_arm.animateTo(target, curve: Curves.easeInOutCubic));
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    _arm.dispose();
    super.dispose();
  }

  /// The arc fraction under [local], or null when it is not on the arc.
  double? _fractionAt(Offset local, Size size, {required bool strict}) {
    final radius = widget.diameter / 2;
    final centre = size.center(Offset.zero);
    final delta = local - centre;
    final distance = delta.distance;
    if (strict && (distance < radius * 0.9 || distance > radius * 1.3)) {
      return null;
    }
    final degrees = math.atan2(delta.dy, delta.dx) * 180 / math.pi;
    if (strict && degrees.abs() > vinylArcEnd + 14) return null;
    return ((degrees - vinylArcStart) / (vinylArcEnd - vinylArcStart)).clamp(
      0.0,
      1.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.diameter / 2;
    final side = widget.diameter * (1 + VinylRecord.margin * 2);
    final labelDiameter = radius * 0.92;
    final progress = (_dragging ?? widget.progress).clamp(0.0, 1.0);
    return SizedBox(
      width: side,
      height: side,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onPanStart: widget.onSeek == null
                ? null
                : (details) {
                    final fraction = _fractionAt(
                      details.localPosition,
                      size,
                      strict: true,
                    );
                    if (fraction != null) setState(() => _dragging = fraction);
                  },
            onPanUpdate: widget.onSeek == null
                ? null
                : (details) {
                    if (_dragging == null) return;
                    final fraction = _fractionAt(
                      details.localPosition,
                      size,
                      strict: false,
                    );
                    if (fraction != null) setState(() => _dragging = fraction);
                  },
            onPanEnd: (_) {
              final fraction = _dragging;
              setState(() => _dragging = null);
              if (fraction != null) widget.onSeek?.call(fraction);
            },
            onPanCancel: () => setState(() => _dragging = null),
            child: Stack(
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: size,
                    painter: _DiscPainter(radius: radius, disc: widget.disc),
                  ),
                ),
                // The label turns; the disc's grooves are rings, so turning
                // them would show nothing.
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _spin,
                    builder: (context, child) => Transform.rotate(
                      angle: _spin.value * 2 * math.pi,
                      child: child,
                    ),
                    child: ClipOval(
                      child: SizedBox.square(
                        dimension: labelDiameter,
                        child: widget.label(labelDiameter),
                      ),
                    ),
                  ),
                ),
                CustomPaint(
                  size: size,
                  painter: VinylArcPainter(
                    radius: radius,
                    progress: progress,
                    accent: widget.accent,
                    dragging: _dragging != null,
                  ),
                ),
                AnimatedBuilder(
                  animation: _arm,
                  builder: (context, _) => CustomPaint(
                    size: size,
                    painter: VinylTonearmPainter(
                      radius: radius,
                      down: _arm.value,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DiscPainter extends CustomPainter {
  const _DiscPainter({required this.radius, required this.disc});

  final double radius;
  final Color disc;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: centre, radius: radius);
    // A soft shadow so the record lifts off the background.
    canvas.drawCircle(
      centre.translate(0, radius * 0.03),
      radius,
      Paint()
        ..color = const Color(0x55000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.06),
    );
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Color.lerp(disc, const Color(0xFFFFFFFF), 0.10)!,
            disc,
            Color.lerp(disc, const Color(0xFF000000), 0.10)!,
          ],
          stops: const [0.0, 0.6, 1.0],
        ).createShader(rect),
    );
    // Grooves.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    for (var r = radius * 0.64; r < radius * 0.97; r += radius * 0.018) {
      final strong = ((r / radius * 100).round() % 5) == 0;
      groove.color = Color(strong ? 0x22FFFFFF : 0x0DFFFFFF);
      canvas.drawCircle(centre, r, groove);
    }
    // Two soft highlights across the grooves, like light on vinyl.
    canvas.drawCircle(
      centre,
      radius * 0.97,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.34
        ..shader = SweepGradient(
          colors: const [
            Color(0x00FFFFFF),
            Color(0x1AFFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0x14FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: const [0.0, 0.08, 0.16, 0.5, 0.58, 0.66],
        ).createShader(rect),
    );
    // The rim, and the lighter ring that carries the label.
    canvas.drawCircle(
      centre,
      radius - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0x40FFFFFF),
    );
    canvas.drawCircle(
      centre,
      radius * 0.6,
      Paint()..color = Color.lerp(disc, const Color(0xFFFFFFFF), 0.16)!,
    );
    canvas.drawCircle(
      centre,
      radius * 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0x30FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_DiscPainter old) =>
      old.radius != radius || old.disc != disc;
}

class VinylArcPainter extends CustomPainter {
  const VinylArcPainter({
    required this.radius,
    required this.progress,
    required this.accent,
    required this.dragging,
  });

  final double radius;
  final double progress;
  final Color accent;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final arcRadius = radius * 1.07;
    final rect = Rect.fromCircle(center: centre, radius: arcRadius);
    const start = vinylArcStart * math.pi / 180;
    const sweep = (vinylArcEnd - vinylArcStart) * math.pi / 180;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = dragging ? 5 : 3.5;
    canvas.drawArc(
      rect,
      start,
      sweep,
      false,
      stroke..color = const Color(0x40FFFFFF),
    );
    if (progress > 0) {
      canvas.drawArc(
        rect,
        start,
        sweep * progress,
        false,
        stroke..color = accent,
      );
    }
    final angle = start + sweep * progress;
    canvas.drawCircle(
      centre + Offset(math.cos(angle), math.sin(angle)) * arcRadius,
      dragging ? 7 : 5,
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(VinylArcPainter old) =>
      old.radius != radius ||
      old.progress != progress ||
      old.accent != accent ||
      old.dragging != dragging;
}

/// Paints the tonearm. [down] is 0 when it is swung away from the record and 1
/// when it rests on it.
class VinylTonearmPainter extends CustomPainter {
  const VinylTonearmPainter({required this.radius, required this.down});

  final double radius;

  /// 0 when swung away, 1 when resting on the record.
  final double down;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final pivot = centre + Offset(radius * 0.74, -radius * 0.7);
    final length = radius * 0.8;
    // Resting on the record the arm hangs a little towards the centre; swung
    // away it lies out to the right, clear of the rim.
    final swing = lerpDouble(-0.62, 0.07, Curves.easeOut.transform(down))!;
    canvas.save();
    canvas.translate(pivot.dx, pivot.dy);
    canvas.rotate(swing);
    final width = radius * 0.034;
    final arm = RRect.fromRectAndRadius(
      Rect.fromLTWH(-width / 2, 0, width, length),
      Radius.circular(width / 2),
    );
    canvas.drawRRect(
      arm.shift(Offset(radius * 0.012, radius * 0.02)),
      Paint()
        ..color = const Color(0x40000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.012),
    );
    canvas.drawRRect(arm, Paint()..color = const Color(0xF2FFFFFF));
    // The cartridge at the end.
    final head = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        -width * 0.9,
        length - radius * 0.03,
        width * 1.8,
        radius * 0.12,
      ),
      Radius.circular(width * 0.8),
    );
    canvas.drawRRect(head, Paint()..color = const Color(0xFFFFFFFF));
    canvas.restore();
    // The pivot.
    canvas.drawCircle(
      pivot,
      radius * 0.07,
      Paint()
        ..color = const Color(0x40000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.01),
    );
    canvas.drawCircle(
      pivot,
      radius * 0.06,
      Paint()..color = const Color(0xFFF4F4F4),
    );
    canvas.drawCircle(
      pivot,
      radius * 0.035,
      Paint()..color = const Color(0xFFD9D9D9),
    );
  }

  @override
  bool shouldRepaint(VinylTonearmPainter old) =>
      old.radius != radius || old.down != down;
}
