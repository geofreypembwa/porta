import 'dart:async';

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

/// Shows that a row of tabs or chips goes on past the edge.
///
/// The first time a row appears with part of it hidden, it scrolls once to its
/// end and back to where it was, so the listener sees there is more there. It
/// happens once for each [peekId] while PORTA is running, never when
/// everything already fits, and stops the moment a finger touches the row or
/// animations are turned off.
class ScrollPeek extends StatefulWidget {
  const ScrollPeek({super.key, required this.peekId, required this.child});

  /// Names the row: it peeks once per name.
  final String peekId;
  final Widget child;

  /// Whether rows peek at all. Switched off in tests that would otherwise wait
  /// on the animation, and back on in the tests of the hint itself.
  static bool enabled = true;

  static final _seen = <String>{};

  /// Forgets which rows have peeked.
  static void reset() => _seen.clear();

  @override
  State<ScrollPeek> createState() => _ScrollPeekState();
}

class _ScrollPeekState extends State<ScrollPeek>
    with SingleTickerProviderStateMixin {
  // Waits for the row to settle after the screen opens before it moves.
  late final Ticker _wait = createTicker((elapsed) {
    if (elapsed < const Duration(milliseconds: 700)) return;
    _wait.stop();
    unawaited(_peek());
  });
  bool _touched = false;

  @override
  void initState() {
    super.initState();
    if (ScrollPeek.enabled && !ScrollPeek._seen.contains(widget.peekId)) {
      unawaited(_wait.start());
    }
  }

  @override
  void dispose() {
    _wait.dispose();
    super.dispose();
  }

  /// The horizontal scroll position inside [widget.child], however it was
  /// built (a TabBar keeps its own).
  ScrollPosition? _find() {
    ScrollPosition? found;
    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (position.axis == Axis.horizontal) {
          found = position;
          return;
        }
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return found;
  }

  Future<void> _peek() async {
    if (!mounted || _touched || MediaQuery.disableAnimationsOf(context)) return;
    final position = _find();
    if (position == null || !position.hasContentDimensions) return;
    final start = position.pixels;
    final end = position.maxScrollExtent;
    // Nothing hidden, or already scrolled by something else: no hint needed.
    if (end - start < 24) return;
    ScrollPeek._seen.add(widget.peekId);
    final travel = end - start;
    final out = Duration(milliseconds: (travel * 3).clamp(500, 1000).round());
    await position.animateTo(end, duration: out, curve: Curves.easeInOutCubic);
    if (!mounted || _touched) return;
    await position.animateTo(
      start,
      duration: out,
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    // A finger on the row ends the hint: the listener is already exploring.
    onPointerDown: (_) => _touched = true,
    child: widget.child,
  );
}
