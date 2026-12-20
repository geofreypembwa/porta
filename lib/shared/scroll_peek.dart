import 'dart:async';

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

/// Shows that a row of tabs or chips goes on past the edge.
///
/// The first time a row appears with part of it hidden, it opens already
/// showing its end, rests there for a moment, then glides back to where it
/// belongs, so the listener sees there is more there. It happens once for each
/// [peekId] while PORTA is running, never when everything already fits, and
/// stops the moment a finger touches the row or animations are turned off.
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
  // The row can only be moved once it has been laid out, which takes a frame
  // or two; this looks every frame and gives up after a short while.
  late final Ticker _wait = createTicker((elapsed) {
    if (elapsed > const Duration(milliseconds: 600)) {
      _wait.stop();
      return;
    }
    final position = _find();
    if (position == null || !position.hasContentDimensions) return;
    _wait.stop();
    unawaited(_peek(position));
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

  Future<void> _peek(ScrollPosition position) async {
    if (!mounted || _touched || MediaQuery.disableAnimationsOf(context)) return;
    final start = position.pixels;
    final end = position.maxScrollExtent;
    // Nothing hidden, or already scrolled by something else: no hint needed.
    if (end - start < 24) return;
    ScrollPeek._seen.add(widget.peekId);
    // Show the end straight away, before the row has been seen at its start.
    position.jumpTo(end);
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted || _touched) return;
    final travel = end - start;
    await position.animateTo(
      start,
      duration: Duration(milliseconds: (travel * 3).clamp(500, 1000).round()),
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
