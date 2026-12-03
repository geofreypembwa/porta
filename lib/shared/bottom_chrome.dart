import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

/// Shared state of PORTA's phone bottom chrome: the video mini-player, the
/// audio mini-player and the navigation dock. Scrolling hides the dock
/// only; the mini-players stay and take its place.
///
/// [hidden] runs from 0 (fully shown) to 1 (fully hidden). While the user
/// scrolls, it follows the finger; when scrolling stops it settles on the
/// nearer end. One controller lives above the [Navigator], so Home and every
/// library workspace read the same value and the chrome never jumps when a
/// route changes.
class BottomChromeController extends ChangeNotifier {
  BottomChromeController(TickerProvider vsync)
    : _animation = AnimationController(vsync: vsync) {
    _animation.addListener(notifyListeners);
  }

  /// Scroll distance, in logical pixels, that moves the chrome from fully
  /// shown to fully hidden. Close to the dock and mini-player's own height,
  /// so the chrome appears to travel with the content.
  static const hideDistance = 120.0;

  /// Lists that scroll less than this never start hiding the chrome.
  static const minScrollExtent = 96.0;

  static const _settle = Duration(milliseconds: 180);

  final AnimationController _animation;
  bool _userScrolling = false;
  bool _disposed = false;

  /// True when the platform asks for reduced motion. The chrome then switches
  /// between shown and hidden without intermediate positions.
  bool reduceMotion = false;

  double get hidden => _animation.value;

  /// Shows the chrome, animating unless motion is reduced.
  void show({bool animate = true}) {
    if (_disposed || _animation.value == 0) return;
    if (!animate || reduceMotion) {
      _animation.value = 0;
    } else {
      _animation.animateTo(0, duration: _settle, curve: Curves.easeOutCubic);
    }
  }

  /// Brings the chrome back by up to [pixels] of a drag up and returns what
  /// is left. Used by workspaces that reveal the chrome before their own
  /// header (see `CollapsingHeaderPhysics`).
  double revealBy(double pixels) {
    if (_disposed || pixels <= 0 || _animation.value == 0) return pixels;
    if (reduceMotion) {
      _animation.value = 0;
      return pixels;
    }
    _animation.stop();
    final used = math.min(pixels, _animation.value * hideDistance);
    _animation.value = (_animation.value - used / hideDistance).clamp(0.0, 1.0);
    return pixels - used;
  }

  /// Follows a vertical scroll. Returns false so the notification keeps
  /// bubbling to other listeners.
  bool handleScroll(ScrollNotification notification) {
    if (_disposed || notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;
    // A short list never starts hiding the chrome. It does not force the
    // chrome back either: hiding gives the list more room and shortens its
    // scroll range, which would otherwise flip the chrome back and forth.
    final short =
        metrics.maxScrollExtent - metrics.minScrollExtent < minScrollExtent;
    switch (notification) {
      case UserScrollNotification(:final direction):
        if (direction == ScrollDirection.idle) {
          _userScrolling = false;
          _settleToNearest();
        } else {
          _userScrolling = true;
          if (reduceMotion) {
            if (direction == ScrollDirection.forward) {
              _animation.value = 0;
            } else if (!short) {
              _animation.value = 1;
            }
          }
        }
      case ScrollUpdateNotification(:final scrollDelta?, :final dragDetails):
        // Programmatic jumps, such as restoring a saved offset, never move
        // the chrome; only the user's drag and the fling that follows it do.
        if (dragDetails == null && !_userScrolling) break;
        if (metrics.pixels <= metrics.minScrollExtent) {
          _animation.value = 0;
          break;
        }
        // Overscroll at the end of a list would bounce the chrome.
        if (metrics.outOfRange || reduceMotion) break;
        if (short && scrollDelta > 0) break;
        _animation.stop();
        _animation.value = (_animation.value + scrollDelta / hideDistance)
            .clamp(0.0, 1.0);
      case ScrollEndNotification():
        if (!_userScrolling) _settleToNearest();
      default:
        break;
    }
    return false;
  }

  void _settleToNearest() {
    final value = _animation.value;
    if (value == 0 || value == 1 || _animation.isAnimating) return;
    final target = value >= 0.5 ? 1.0 : 0.0;
    if (reduceMotion) {
      _animation.value = target;
    } else {
      _animation.animateTo(
        target,
        duration: _settle,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _animation.dispose();
    super.dispose();
  }
}

/// Owns the one [BottomChromeController]. Placed in `MaterialApp.builder` so
/// it sits above every route.
class BottomChromeScope extends StatefulWidget {
  const BottomChromeScope({super.key, required this.child});

  final Widget child;

  /// The shared controller, or null outside a [BottomChromeScope] (for
  /// example in tests that pump a single screen).
  static BottomChromeController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BottomChromeInherited>()
      ?.controller;

  @override
  State<BottomChromeScope> createState() => _BottomChromeScopeState();
}

class _BottomChromeScopeState extends State<BottomChromeScope>
    with SingleTickerProviderStateMixin {
  late final _controller = BottomChromeController(this);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _controller.reduceMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return _BottomChromeInherited(controller: _controller, child: widget.child);
  }
}

// Not an InheritedNotifier: dependents only need the controller itself.
// Widgets that follow its value listen to it directly, so a scroll frame
// rebuilds only the chrome, not every screen that looked the scope up.
class _BottomChromeInherited extends InheritedWidget {
  const _BottomChromeInherited({
    required this.controller,
    required super.child,
  });

  final BottomChromeController controller;

  @override
  bool updateShouldNotify(_BottomChromeInherited old) =>
      controller != old.controller;
}

/// Marks a subtree whose route already shows the shared bottom chrome, so a
/// workspace inside it leaves out its own mini-player instead of showing a
/// second one. [active] is a flag rather than the widget's presence, so the
/// subtree keeps its state when a window crosses the phone breakpoint.
class BottomChromeHost extends InheritedWidget {
  const BottomChromeHost({
    super.key,
    required this.active,
    required super.child,
  });

  final bool active;

  static bool hosted(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BottomChromeHost>()?.active ??
      false;

  @override
  bool updateShouldNotify(BottomChromeHost old) => active != old.active;
}

/// Slides [child] down out of view as the shared chrome hides, giving its
/// height back to the content above it. Only a translation and a clip change
/// per frame; the child itself is not rebuilt.
///
/// Without a [BottomChromeScope] above it, the child is shown as is.
class BottomChromeSlide extends StatelessWidget {
  const BottomChromeSlide({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = BottomChromeScope.maybeOf(context);
    if (controller == null) return child;
    return ListenableBuilder(
      listenable: controller,
      child: child,
      // The tree keeps the same shape at every value, so the mini-players
      // (including the video surface) are never remounted while sliding.
      builder: (context, child) {
        final hidden = controller.hidden;
        return ExcludeSemantics(
          excluding: hidden == 1,
          child: IgnorePointer(
            ignoring: hidden >= 0.5,
            child: ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: 1 - hidden,
                child: FractionalTranslation(
                  translation: Offset(0, hidden),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
