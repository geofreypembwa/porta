import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Where the card sits at [progress] (0 = the Mini-Player's own rectangle,
/// 1 = the whole screen) and how round its top corners are.
///
/// The top edge follows the finger one to one: the drag distance is the
/// distance the Mini-Player's top has to travel to reach the screen's top.
({Rect rect, double radius}) growingCardFrame(
  Size screen,
  Rect? source,
  double progress,
) {
  final from = source ?? Rect.fromLTWH(0, screen.height - 76, screen.width, 76);
  final t = progress.clamp(0.0, 1.0);
  final rect = Rect.lerp(from, Offset.zero & screen, t)!;
  // Square at rest and when full, rounded in between, so the card reads as a
  // card while it grows and meets the screen edges cleanly when it arrives.
  final radius = 28.0 * math.min(1.0, t / 0.12) * (1.0 - t);
  return (rect: rect, radius: radius);
}

/// Clips [child] to a card that grows from the Mini-Player to the full screen
/// and dims the screen behind it.
///
/// Outside the card nothing is painted but the dim layer, so the previous
/// screen stays visible there. At `progress >= 1` it is the full screen and
/// the clip is switched off. The widget tree has the same shape at every
/// progress, so the player below it is never remounted.
class GrowingPlayerCard extends StatelessWidget {
  const GrowingPlayerCard({
    super.key,
    required this.progress,
    required this.sourceRect,
    required this.child,
  });

  final double progress;
  final Rect? sourceRect;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final frame = growingCardFrame(screen, sourceRect, progress);
    final full = progress >= 1.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: ColoredBox(
            key: const ValueKey('growing-card-scrim'),
            color: Colors.black.withValues(
              alpha: 0.5 * progress.clamp(0.0, 1.0),
            ),
          ),
        ),
        ClipRRect(
          clipBehavior: full ? Clip.none : Clip.antiAlias,
          clipper: _CardClipper(frame.rect, frame.radius),
          child: child,
        ),
      ],
    );
  }
}

class _CardClipper extends CustomClipper<RRect> {
  const _CardClipper(this.rect, this.radius);

  final Rect rect;
  final double radius;

  @override
  RRect getClip(Size size) => RRect.fromRectAndCorners(
    rect,
    topLeft: Radius.circular(radius),
    topRight: Radius.circular(radius),
  );

  @override
  bool shouldReclip(_CardClipper old) =>
      old.rect != rect || old.radius != radius;
}
