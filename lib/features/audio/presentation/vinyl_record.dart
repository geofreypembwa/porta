import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

/// The record of the landscape player: a tinted disc with grooves, the cover
/// as its label, and a tonearm that rests on it while playing and swings off
/// when paused.
///
/// Turning the record with a finger seeks: clockwise goes forward, the other
/// way goes back, and the record follows the finger. The widget reports how
/// many turns the finger has made ([onTurn], clockwise positive); the player
/// decides how much time a turn is worth.
///
/// The widget is laid out in a box of [diameter] plus room all round for the
/// tonearm and the shadow; its centre is the disc's centre. The label turns
/// while [playing], unless the system asks for no animation.
class VinylRecord extends StatefulWidget {
  const VinylRecord({
    super.key,
    required this.diameter,
    required this.label,
    required this.playing,
    required this.disc,
    this.onTurnStart,
    this.onTurn,
    this.onTurnEnd,
    this.onTap,
  });

  /// The disc's diameter.
  final double diameter;

  /// The cover, built for the diameter of the label (it is clipped to a
  /// circle here).
  final Widget Function(double labelDiameter) label;

  final bool playing;

  /// The colour of the disc, tinted from the cover.
  final Color disc;

  /// A finger started turning the record.
  final VoidCallback? onTurnStart;

  /// How far the finger has turned the record since it started, in whole and
  /// part turns: clockwise is positive. Null turns nothing.
  final ValueChanged<double>? onTurn;

  /// The finger lifted.
  final VoidCallback? onTurnEnd;

  /// Called when the record itself is tapped.
  final VoidCallback? onTap;

  /// Room around the disc for the tonearm and the shadow, on every side, as a
  /// share of its diameter.
  static const margin = 0.16;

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
  // The turn a finger has given the record, on top of its own spin.
  double _extra = 0;
  double _lastAngle = 0;
  double _turned = 0;
  bool _turning = false;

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
    if (widget.playing && !still && !_turning) {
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

  double _angleAt(Offset local, Size size) {
    final delta = local - size.center(Offset.zero);
    return math.atan2(delta.dy, delta.dx);
  }

  void _turnStart(Offset local, Size size) {
    // Too near the middle, an angle means nothing.
    final delta = local - size.center(Offset.zero);
    if (delta.distance < widget.diameter * 0.05) return;
    _lastAngle = _angleAt(local, size);
    _turned = 0;
    setState(() => _turning = true);
    _spin.stop();
    widget.onTurnStart?.call();
  }

  void _turnUpdate(Offset local, Size size) {
    if (!_turning) return;
    final delta = local - size.center(Offset.zero);
    if (delta.distance < widget.diameter * 0.05) return;
    final angle = _angleAt(local, size);
    var step = angle - _lastAngle;
    // Across the half-turn mark the angle jumps by a whole turn.
    if (step > math.pi) step -= 2 * math.pi;
    if (step < -math.pi) step += 2 * math.pi;
    _lastAngle = angle;
    _turned += step;
    setState(() => _extra += step);
    widget.onTurn?.call(_turned / (2 * math.pi));
  }

  void _turnEnd() {
    if (!_turning) return;
    setState(() => _turning = false);
    widget.onTurnEnd?.call();
    _apply();
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.diameter / 2;
    final side = widget.diameter * (1 + VinylRecord.margin * 2);
    final labelDiameter = radius * 0.92;
    return SizedBox(
      width: side,
      height: side,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            // Count the turn from where the finger came down.
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: widget.onTurn == null
                ? null
                : (details) => _turnStart(details.localPosition, size),
            onPanUpdate: widget.onTurn == null
                ? null
                : (details) => _turnUpdate(details.localPosition, size),
            onPanEnd: (_) => _turnEnd(),
            onPanCancel: _turnEnd,
            child: Stack(
              alignment: Alignment.center,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: size,
                    painter: _DiscPainter(radius: radius, disc: widget.disc),
                  ),
                ),
                // The label and the light on the grooves turn; the grooves are
                // rings, so turning them would show nothing.
                RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _spin,
                    builder: (context, child) => Transform.rotate(
                      angle: _spin.value * 2 * math.pi + _extra,
                      child: child,
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // The light on the grooves turns with the record, so
                        // the turning shows on the whole disc.
                        CustomPaint(
                          size: size,
                          painter: _SheenPainter(
                            radius: radius,
                            disc: widget.disc,
                          ),
                        ),
                        ClipOval(
                          child: SizedBox.square(
                            dimension: labelDiameter,
                            child: widget.label(labelDiameter),
                          ),
                        ),
                      ],
                    ),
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

/// The soft highlights across the grooves, like light on vinyl. They turn with
/// the record.
class _SheenPainter extends CustomPainter {
  const _SheenPainter({required this.radius, required this.disc});

  final double radius;
  final Color disc;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: centre, radius: radius);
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
  }

  @override
  bool shouldRepaint(_SheenPainter old) =>
      old.radius != radius || old.disc != disc;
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
