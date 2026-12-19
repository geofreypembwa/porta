import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'now_playing_screen.dart';

/// Route for [NowPlayingScreen] that expands from and collapses back into the
/// mini-player card while supporting 1:1 finger-tracking drags both ways.
class NowPlayingRoute extends PageRoute<void> {
  NowPlayingRoute({
    this.sourceRect,
    this.initialProgress,
    this.initialVelocityDy = 0,
    this.handoffKey,
  });

  final Rect? sourceRect;
  final double? initialProgress;
  final double initialVelocityDy;
  final Key? handoffKey;

  bool _userGestureActive = false;
  bool _linearTransition = false;

  /// Vertical distance traversed between the mini-player card and full screen.
  static double travelDistance(Size screenSize, Rect? sourceRect) {
    final top = sourceRect?.top ?? (screenSize.height - 76.0);
    return math.max(240.0, top.clamp(240.0, screenSize.height));
  }

  /// Whether a completed vertical drag should settle open rather than closing.
  static bool shouldOpenAfterDrag({
    required double progress,
    required double velocityDy,
    required bool dismissGesture,
  }) {
    if (velocityDy.abs() > 240) {
      return velocityDy < 0;
    }
    return dismissGesture ? progress > 0.76 : progress > 0.16;
  }

  /// Velocity-scaled settle duration in milliseconds for drag release curves.
  static int settleDurationMs({
    required double distance,
    required double speedAlongDirection,
    required double minSpeed,
    required int minMs,
    required int maxMs,
  }) {
    final effectiveSpeed = math.max(
      speedAlongDirection.clamp(0.0, 10.0),
      minSpeed,
    );
    return ((distance.clamp(0.0, 1.0) / effectiveSpeed) * 1000).round().clamp(
      minMs,
      maxMs,
    );
  }

  /// Builds the floating card-to-sheet transition frame shared by [NowPlayingRoute]
  /// and interactive drag-up overlay transitions from the mini-player.
  static Widget buildSheetFrame({
    required BuildContext context,
    required Animation<double> animation,
    required Rect? sourceRect,
    required bool linear,
    required Widget child,
  }) {
    return child;
  }

  @override
  bool get opaque => true;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  // Measured against Lark Player: card -> Now Playing ~450 ms,
  // Now Playing -> card ~350 ms ease-out.
  Duration get transitionDuration => const Duration(milliseconds: 450);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 350);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => NowPlayingScreen(
    key: handoffKey,
    routeAnimation: animation,
    sourceRect: sourceRect,
  );

  void _handleLinearReleaseStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      _linearTransition = false;
      controller?.removeStatusListener(_handleLinearReleaseStatus);
    }
  }

  @override
  TickerFuture didPush() {
    final start = initialProgress;
    if (start == null) return super.didPush();
    final ctrl = controller;
    if (ctrl == null) return super.didPush();

    final startValue = start.clamp(0.001, 1.0);
    ctrl.value = startValue;
    _linearTransition = true;
    ctrl.addStatusListener(_handleLinearReleaseStatus);

    final nav = navigator;
    final travel = nav == null
        ? 700.0
        : travelDistance(MediaQuery.sizeOf(nav.context), sourceRect);
    final durationMs = settleDurationMs(
      distance: 1.0 - startValue,
      speedAlongDirection: -initialVelocityDy / travel,
      minSpeed: 2.4,
      minMs: 160,
      maxMs: transitionDuration.inMilliseconds,
    );

    final ticker = super.didPush();
    if (startValue >= 1.0) {
      _linearTransition = false;
      ctrl.removeStatusListener(_handleLinearReleaseStatus);
      return ticker;
    }
    return ctrl.animateTo(
      1.0,
      duration: Duration(milliseconds: durationMs),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    controller?.removeStatusListener(_handleLinearReleaseStatus);
    _endUserGesture();
    super.dispose();
  }

  void _beginUserGesture() {
    if (_userGestureActive) return;
    _userGestureActive = true;
    navigator?.didStartUserGesture();
  }

  void _endUserGesture() {
    if (!_userGestureActive) return;
    _userGestureActive = false;
    navigator?.didStopUserGesture();
  }

  /// Starts tracking a downward swipe-to-hide gesture from [NowPlayingScreen].
  void startDismissDrag() {
    if (!isActive || !isCurrent) return;
    controller?.stop();
    _beginUserGesture();
  }

  /// Updates the expand/collapse progress 1:1 with the finger's vertical [deltaDy].
  void updateDragByDelta(double deltaDy) {
    final ctrl = controller;
    final nav = navigator;
    if (ctrl == null || nav == null || !isActive) return;
    final travel = travelDistance(MediaQuery.sizeOf(nav.context), sourceRect);
    ctrl.value = (ctrl.value - (deltaDy / travel)).clamp(0.0, 1.0);
  }

  /// Settles the expand or collapse transition using release [velocityDy].
  void endDrag({required double velocityDy, required bool dismissGesture}) {
    final ctrl = controller;
    final nav = navigator;
    if (ctrl == null || nav == null) {
      _endUserGesture();
      return;
    }
    final travel = travelDistance(MediaQuery.sizeOf(nav.context), sourceRect);
    final progress = ctrl.value;

    final openTarget =
        isActive &&
        shouldOpenAfterDrag(
          progress: progress,
          velocityDy: velocityDy,
          dismissGesture: dismissGesture,
        );

    if (openTarget) {
      final durationMs = settleDurationMs(
        distance: 1.0 - progress,
        speedAlongDirection: -velocityDy / travel,
        minSpeed: 2.4,
        minMs: 160,
        maxMs: transitionDuration.inMilliseconds,
      );
      ctrl
          .animateTo(
            1.0,
            duration: Duration(milliseconds: durationMs),
            curve: Curves.easeOutCubic,
          )
          .whenCompleteOrCancel(_endUserGesture);
      return;
    }

    final durationMs = settleDurationMs(
      distance: progress,
      speedAlongDirection: velocityDy / travel,
      minSpeed: 2.6,
      minMs: 140,
      maxMs: reverseTransitionDuration.inMilliseconds,
    );

    if (isCurrent && nav.canPop()) {
      nav.pop();
    }
    if (ctrl.isAnimating || ctrl.value > 0.0) {
      ctrl
          .animateBack(
            0.0,
            duration: Duration(milliseconds: durationMs),
            curve: Curves.easeOutCubic,
          )
          .whenCompleteOrCancel(_endUserGesture);
    } else {
      _endUserGesture();
    }
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context) &&
        !_userGestureActive &&
        !_linearTransition) {
      return child;
    }
    return child;
  }
}

/// Opens Now Playing for the current session. Never starts a new session.
Future<void> openNowPlaying(
  BuildContext context, {
  Rect? sourceRect,
  double? initialProgress,
  double initialVelocityDy = 0,
  Key? handoffKey,
}) => Navigator.of(context).push<void>(
  NowPlayingRoute(
    sourceRect: sourceRect,
    initialProgress: initialProgress,
    initialVelocityDy: initialVelocityDy,
    handoffKey: handoffKey,
  ),
);
