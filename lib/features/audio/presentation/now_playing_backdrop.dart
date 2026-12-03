import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Now Playing's living background: three soft colour fields in the
/// track's colours that drift slowly, over a faint film grain.
///
/// The drift follows the playback position rather than a clock, so it moves
/// while music plays, rests when it is paused, and never keeps the screen
/// redrawing on its own. With reduced motion the fields stay still.
class NowPlayingBackdrop extends StatelessWidget {
  const NowPlayingBackdrop({
    super.key,
    required this.position,
    required this.playing,
  });

  final Duration position;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final still = MediaQuery.disableAnimationsOf(context);
    final t = still ? 0.0 : position.inMilliseconds / 1000;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final w = bounds.maxWidth;
              final h = bounds.maxHeight;
              return Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  _Field(
                    t: t,
                    period: 16,
                    phase: 0,
                    still: still,
                    left: -0.16 * w,
                    top: -0.08 * h,
                    size: 0.95 * w,
                    color: colors.primary.withValues(alpha: dark ? .34 : .28),
                  ),
                  _Field(
                    t: t,
                    period: 19,
                    phase: 1.7,
                    still: still,
                    left: 0.5 * w,
                    top: 0.2 * h,
                    size: 0.9 * w,
                    color: colors.tertiary.withValues(alpha: dark ? .22 : .30),
                  ),
                  _Field(
                    t: t,
                    period: 21,
                    phase: 3.1,
                    still: still,
                    left: 0.05 * w,
                    top: h - 0.55 * w,
                    size: w,
                    color: colors.secondary.withValues(alpha: dark ? .30 : .16),
                  ),
                  const Positioned.fill(
                    child: Opacity(
                      opacity: .035,
                      child: CustomPaint(
                        painter: _GrainPainter(),
                        isComplex: true,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One soft, round colour field. Its target place and scale come from the
/// playback time; the implicit animations glide between updates.
class _Field extends StatelessWidget {
  const _Field({
    required this.t,
    required this.period,
    required this.phase,
    required this.still,
    required this.left,
    required this.top,
    required this.size,
    required this.color,
  });

  final double t;
  final double period;
  final double phase;
  final bool still;
  final double left;
  final double top;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final angle = t / period * 2 * math.pi + phase;
    final duration = still ? Duration.zero : const Duration(milliseconds: 1800);
    return Positioned(
      left: left,
      top: top,
      width: size,
      height: size,
      child: AnimatedSlide(
        offset: Offset(math.sin(angle) * .06, math.cos(angle * .8) * .07),
        duration: duration,
        child: AnimatedScale(
          scale: 1 + math.sin(angle * 1.3) * .05,
          duration: duration,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [color, color.withValues(alpha: 0)],
                stops: const [0, 1],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A fixed pattern of tiny light and dark specks. It is the same on every
/// paint, so the raster cache keeps it.
class _GrainPainter extends CustomPainter {
  const _GrainPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(7);
    final light = Paint()..color = const Color(0xFFFFFFFF);
    final dark = Paint()..color = const Color(0xFF000000);
    final count = (size.width * size.height / 90).round();
    for (var i = 0; i < count; i++) {
      canvas.drawRect(
        Rect.fromLTWH(
          random.nextDouble() * size.width,
          random.nextDouble() * size.height,
          1,
          1,
        ),
        i.isEven ? light : dark,
      );
    }
  }

  @override
  bool shouldRepaint(_GrainPainter oldDelegate) => false;
}

/// Three small bars beside the "Now Playing" title that bounce while music
/// plays and rest low when it is paused. Driven by the playback position.
class NowPlayingLevels extends StatelessWidget {
  const NowPlayingLevels({
    super.key,
    required this.position,
    required this.playing,
  });

  final Duration position;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final still = MediaQuery.disableAnimationsOf(context);
    final t = position.inMilliseconds / 1000;
    return ExcludeSemantics(
      child: SizedBox(
        width: 10,
        height: 10,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var i = 0; i < 3; i++)
              AnimatedContainer(
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 280),
                width: 2,
                height: playing && !still
                    ? 3 + 7 * (math.sin(t * (5 + i * 1.7) + i * 2).abs())
                    : 3.5,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
