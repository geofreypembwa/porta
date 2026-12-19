import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// One line of text that, when it does not fit, slowly scrolls to show the
/// part that is cut off and back again, instead of wrapping onto another line
/// or ending in an ellipsis.
///
/// A line that fits is drawn still and no animation runs. With animations
/// turned off in the system settings a long line ends in an ellipsis instead.
class MarqueeText extends StatefulWidget {
  const MarqueeText(
    this.text, {
    super.key,
    this.style,
    this.textKey,
    this.speed = 28,
    this.hold = const Duration(milliseconds: 1600),
  });

  /// Whether long lines scroll at all. Tests that wait for the screen to go
  /// quiet (`pumpAndSettle`) switch it off, because a scrolling line keeps
  /// asking for frames for as long as it is on screen.
  static bool enabled = true;

  final String text;
  final TextStyle? style;

  /// Key of the [Text] that draws the line, so tests and semantics can find it.
  final Key? textKey;

  /// Scroll speed in logical pixels per second.
  final double speed;

  /// How long the line rests at each end before it moves again.
  final Duration hold;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  double _configuredFor = -1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Offset in pixels at [v] (0 to 1) of one cycle: rest, scroll to the end,
  /// rest, scroll back.
  double _offsetAt(double v, double overflow) {
    final hold = widget.hold.inMilliseconds / 1000;
    final move = overflow / widget.speed;
    final total = 2 * hold + 2 * move;
    final time = v * total;
    if (time < hold) return 0;
    if (time < hold + move) return overflow * (time - hold) / move;
    if (time < 2 * hold + move) return overflow;
    return overflow * (1 - (time - 2 * hold - move) / move);
  }

  void _configure(double overflow, bool animate) {
    if (!animate || overflow <= 0.5) {
      _configuredFor = -1;
      if (_controller.isAnimating) _controller.stop();
      _controller.value = 0;
      return;
    }
    if ((overflow - _configuredFor).abs() <= 1) return;
    _configuredFor = overflow;
    final hold = widget.hold.inMilliseconds / 1000;
    final seconds = 2 * hold + 2 * overflow / widget.speed;
    _controller
      ..duration = Duration(milliseconds: (seconds * 1000).round())
      ..repeat();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final animate =
        MarqueeText.enabled && !MediaQuery.disableAnimationsOf(context);
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final lineWidth = painter.width;
    final lineHeight = painter.height;
    painter.dispose();

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : lineWidth;
        final overflow = math.max(0.0, lineWidth - available);
        // The line is laid out at its own width and clipped to the box. The
        // ellipsis is only the fallback when animation is off.
        final scrolls = animate && overflow > 0.5;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _configure(overflow, animate);
        });
        return SizedBox(
          width: available,
          height: lineHeight,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) => OverflowBox(
                alignment: AlignmentDirectional.centerStart,
                minWidth: 0,
                maxWidth: scrolls ? double.infinity : available,
                child: Transform.translate(
                  offset: Offset(
                    scrolls ? -_offsetAt(_controller.value, overflow) : 0,
                    0,
                  ),
                  child: child,
                ),
              ),
              child: Text(
                widget.text,
                key: widget.textKey,
                maxLines: 1,
                softWrap: false,
                overflow: scrolls
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: widget.style,
              ),
            ),
          ),
        );
      },
    );
  }
}
