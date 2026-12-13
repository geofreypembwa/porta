import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../media/playback_session.dart';
import '../../media/video_surface.dart';
import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../../media/play_queue.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import 'equalizer_screen.dart';
import 'now_playing_backdrop.dart';
import 'now_playing_palette.dart';
import 'now_playing_pull_up_bar.dart';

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
    final screenSize = MediaQuery.sizeOf(context);
    final t = linear
        ? animation.value
        : Curves.easeOutCubic.transform(animation.value);
    final travel = travelDistance(screenSize, sourceRect);
    final dy = travel * (1.0 - t);
    final radius = ui.lerpDouble(24, 0, t)!;
    final borderAlpha = 0.12 * (1.0 - t);

    return Stack(
      children: [
        IgnorePointer(
          child: ColoredBox(color: Colors.black.withValues(alpha: 0.48 * t)),
        ),
        Transform.translate(
          offset: Offset(0, dy),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
              border: borderAlpha > 0.005
                  ? Border(
                      top: BorderSide(
                        color: Colors.white.withValues(alpha: borderAlpha),
                      ),
                    )
                  : null,
              boxShadow: t > 0.0 && t < 0.99
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.36),
                        blurRadius: 24,
                        offset: const Offset(0, -6),
                      ),
                    ]
                  : const [],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
              child: RepaintBoundary(child: child),
            ),
          ),
        ),
      ],
    );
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
  ) => NowPlayingScreen(key: handoffKey);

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
    final linear =
        _linearTransition ||
        _userGestureActive ||
        (navigator?.userGestureInProgress ?? false);
    return buildSheetFrame(
      context: context,
      animation: animation,
      sourceRect: sourceRect,
      linear: linear,
      child: child,
    );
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

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key, this.embedded = false});

  /// True when shown as a pane beside other content on wide screens.
  final bool embedded;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen>
    with SingleTickerProviderStateMixin {
  double? _scrub;
  bool _remaining = false;

  late final AnimationController _sheetAnim =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 320),
          reverseDuration: const Duration(milliseconds: 240),
        )
        ..addListener(() => setState(() {}))
        ..addStatusListener(_onSheetStatus);
  NowPlayingSheetKind? _activeSheet;
  double _dragAccumulatedPx = 0;
  bool _sheetDragging = false;

  Uri? _lyricsTrackUri;
  String? _lyricsRevision;
  Future<Lyrics?>? _lyricsFuture;

  final ScrollController _scrollController = ScrollController();
  NowPlayingRoute? _dismissRoute;
  bool _draggingDismiss = false;

  @override
  void dispose() {
    _scrollController.dispose();
    _sheetAnim.dispose();
    super.dispose();
  }

  bool get _canDismissByDrag =>
      !widget.embedded &&
      _activeSheet == null &&
      (!_scrollController.hasClients || _scrollController.offset <= 0.5);

  void _onDismissScreenDragStart(DragStartDetails details) {
    if (!_canDismissByDrag) return;
    final route = ModalRoute.of(context);
    if (route is! NowPlayingRoute) return;
    _dismissRoute = route..startDismissDrag();
    _draggingDismiss = true;
  }

  void _onDismissScreenDragUpdate(DragUpdateDetails details) {
    if (!_draggingDismiss) {
      if (!_canDismissByDrag || details.delta.dy <= 0) return;
      final route = ModalRoute.of(context);
      if (route is! NowPlayingRoute) return;
      _dismissRoute = route..startDismissDrag();
      _draggingDismiss = true;
    }
    _dismissRoute?.updateDragByDelta(details.delta.dy);
  }

  void _onDismissScreenDragEnd(DragEndDetails details) {
    if (!_draggingDismiss) return;
    final route = _dismissRoute;
    _dismissRoute = null;
    _draggingDismiss = false;
    route?.endDrag(
      velocityDy: details.velocity.pixelsPerSecond.dy,
      dismissGesture: true,
    );
  }

  void _cancelDismissScreenDrag() {
    if (!_draggingDismiss) return;
    final route = _dismissRoute;
    _dismissRoute = null;
    _draggingDismiss = false;
    route?.endDrag(velocityDy: 0, dismissGesture: true);
  }

  void _onSheetStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _activeSheet != null &&
        mounted) {
      setState(() => _activeSheet = null);
    }
  }

  void _syncLyricsCache(AudioServices audio, AudioTrack track) {
    final addedText = audio.store.addedLyricsFor(track.reference)?.text;
    if (_lyricsTrackUri == track.reference && _lyricsRevision == addedText) {
      return;
    }
    _lyricsTrackUri = track.reference;
    _lyricsRevision = addedText;
    _lyricsFuture = _resolveTrackLyrics(audio, track);
  }

  Future<Lyrics?> _resolveTrackLyrics(
    AudioServices audio,
    AudioTrack track,
  ) async {
    final library = audio.loadedLibrary;
    if (library != null) return library.lyrics(track);
    final saved = audio.store.addedLyricsFor(track.reference);
    if (saved != null) {
      final parsed = parseLyrics(saved.text);
      if (!parsed.isEmpty) return parsed;
    }
    final embedded = track.tags.lyrics;
    if (embedded == null) return null;
    final parsed = parseLyrics(embedded);
    return parsed.isEmpty ? null : parsed;
  }

  Duration _animDuration({bool reverse = false}) {
    if (MediaQuery.disableAnimationsOf(context)) return Duration.zero;
    return Duration(milliseconds: reverse ? 240 : 320);
  }

  /// Detent a sheet opens to. Queue rests half open so the dimmed Now Playing
  /// cover keeps peeking above its rounded top; Equalizer and Lyrics open
  /// fully.
  double _restingProgress(NowPlayingSheetKind kind) =>
      kind == NowPlayingSheetKind.queue
      ? NowPlayingPullUpSheet.halfProgressFor(context)
      : 1.0;

  void _openSheet(NowPlayingSheetKind kind) {
    setState(() => _activeSheet = kind);
    unawaited(
      _sheetAnim.animateTo(
        _restingProgress(kind),
        duration: _animDuration(),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _closeSheet() {
    if (_activeSheet == null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheetAnim.value = 0;
      setState(() => _activeSheet = null);
      return;
    }
    unawaited(
      _sheetAnim
          .animateBack(
            0.0,
            duration: _animDuration(reverse: true),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (mounted && _sheetAnim.value == 0 && _activeSheet != null) {
              setState(() => _activeSheet = null);
            }
          }),
    );
  }

  void _onZoneDragStart(NowPlayingSheetKind kind, DragStartDetails details) {
    _sheetAnim.stop();
    _sheetDragging = false;
    setState(() {
      _activeSheet = kind;
      _dragAccumulatedPx = 0;
    });
  }

  double _sheetTravelDistance(NowPlayingSheetKind kind) =>
      kind == NowPlayingSheetKind.queue
      ? NowPlayingPullUpSheet.maxHeightFor(context, kind)
      : math.max(
          260.0,
          NowPlayingPullUpSheet.maxHeightFor(context, kind) * 0.94,
        );

  void _onZoneDragUpdate(DragUpdateDetails details) {
    final kind = _activeSheet;
    if (kind == null) return;
    _dragAccumulatedPx -= details.delta.dy;
    _sheetAnim.value = (_dragAccumulatedPx / _sheetTravelDistance(kind)).clamp(
      0.0,
      1.0,
    );
  }

  void _onZoneDragEnd(DragEndDetails details) {
    final kind = _activeSheet;
    if (kind == null) return;
    final upwardVelocity = -(details.primaryVelocity ?? 0);
    if (_dragAccumulatedPx > 22 || upwardVelocity > 180) {
      HapticFeedback.lightImpact();
      _openSheet(kind);
    } else if (_dragAccumulatedPx.abs() < 4 && upwardVelocity.abs() < 40) {
      _openSheet(kind);
    } else {
      _closeSheet();
    }
  }

  /// Re-sizes the open sheet by raw finger travel: positive [dyPx] is
  /// downward, so the sheet follows the finger 1:1 in both directions.
  void _onSheetDrag(double dyPx) {
    final kind = _activeSheet;
    if (kind == null) return;
    // A new grab during a snap finishes that snap and hands control back to the
    // finger, so the sheet never keeps easing away from a touch.
    if (!_sheetDragging) _sheetAnim.stop();
    _sheetDragging = true;
    _sheetAnim.value = (_sheetAnim.value - dyPx / _sheetTravelDistance(kind))
        .clamp(0.0, 1.0);
  }

  void _onSheetDragEnd(double velocityDy) {
    final kind = _activeSheet;
    if (kind == null || !_sheetDragging) return;
    _sheetDragging = false;
    if (kind == NowPlayingSheetKind.queue) {
      _settleQueueSheet(velocityDy);
      return;
    }
    if (_sheetAnim.value < 0.85 || velocityDy > 220) {
      _closeSheet();
    } else {
      _openSheet(kind);
    }
  }

  /// Release speed (logical px/s) above which a swipe is a flick: it then steps
  /// to the next detent in its direction instead of settling on the nearest one.
  static const double _queueFlingVelocity = 240;

  /// Settles the Queue sheet on a detent (closed, half, full). A flick moves one
  /// detent the way it was thrown, so a short upward swipe still reaches full
  /// and a short downward swipe closes from half; anything slower rests on the
  /// nearest detent to where the finger let go.
  void _settleQueueSheet(double velocityDy) {
    if (_activeSheet != NowPlayingSheetKind.queue) return;
    final half = NowPlayingPullUpSheet.halfProgressFor(context);
    final detents = <double>[0.0, half, 1.0];
    final current = _sheetAnim.value;
    final upward = -velocityDy;

    final double target;
    if (upward >= _queueFlingVelocity) {
      target = detents.firstWhere(
        (detent) => detent > current + 0.01,
        orElse: () => detents.last,
      );
    } else if (upward <= -_queueFlingVelocity) {
      target = detents.lastWhere(
        (detent) => detent < current - 0.01,
        orElse: () => detents.first,
      );
    } else {
      target = detents.reduce(
        (a, b) => (a - current).abs() <= (b - current).abs() ? a : b,
      );
    }
    if (target <= 0.0) {
      _closeSheet();
      return;
    }
    HapticFeedback.selectionClick();
    unawaited(
      _sheetAnim.animateTo(
        target,
        duration: _animDuration(),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Widget _buildPullUpBar(AudioServices audio, AudioTrack? track) {
    final offset = track == null
        ? Duration.zero
        : audio.store.lyricsOffset(track.reference);
    return NowPlayingPullUpBar(
      eqActive: audio.store.effects.changesSound,
      lyricsFuture: track == null ? null : _lyricsFuture,
      position: track == null
          ? Duration.zero
          : audio.controller.state.position - offset,
      onTapZone: _openSheet,
      onDragStart: _onZoneDragStart,
      onDragUpdate: _onZoneDragUpdate,
      onDragEnd: _onZoneDragEnd,
    );
  }

  Widget _buildSheetOverlay(AudioServices audio, AudioTrack track) {
    final controller = audio.controller;
    return NowPlayingPullUpSheet(
      kind: _activeSheet!,
      progress: _sheetAnim,
      track: track,
      lyricsFuture: _lyricsFuture,
      onDismiss: _closeSheet,
      onDragBy: _onSheetDrag,
      onDragEnd: _onSheetDragEnd,
      onOpenSpeed: () => unawaited(showSpeedSheet(context)),
      onOpenSleep: () => unawaited(showSleepTimerSheet(context)),
      onOpenFullLyrics: () => unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => LyricsScreen(track: track)),
        ),
      ),
      onAddOfflineLyrics: () => unawaited(
        pickAndSaveOfflineLyrics(context, track).then((parsed) {
          if (parsed != null && mounted) _syncLyricsCache(audio, track);
        }),
      ),
      onRemoveOfflineLyrics: () => unawaited(
        runAudioAction(
          context,
          () => audio.store.clearAddedLyrics(track.reference),
          success: 'Removed added offline lyrics.',
        ),
      ),
      sleepSummary: controller.sleepAfterTrack
          ? 'After track'
          : controller.sleepAt != null
          ? durationLabel(_until(controller.sleepAt!))
          : 'Off',
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        audio.store,
        ?audio.localLibrary,
      ]),
      builder: (context, _) {
        final track = controller.track;
        if (track != null) _syncLyricsCache(audio, track);
        // A track without a cover has no colour of its own, so it borrows one
        // from the curated set. The choice is derived from the track, so it
        // holds for as long as that track is on screen and only a different
        // track picks another.
        final chosen = NowPlayingPalette.forTrack(track);
        final base = Theme.of(context);
        final colors = chosen?.colorsFor(base.brightness);
        // Keep one Theme node regardless of whether the track carries a cover
        // or borrows a palette so track switches never remount the player tree.
        final themedData = colors == null
            ? base
            : base.copyWith(
                colorScheme: base.colorScheme.copyWith(
                  primary: colors.accent,
                  onPrimary: colors.onAccent,
                  primaryContainer: colors.container,
                  onPrimaryContainer: colors.onContainer,
                ),
                chipTheme: base.chipTheme.copyWith(
                  selectedColor: colors.container,
                ),
                // The app theme pins these to the fixed ember accent, so they are
                // restated here or the seek bar and the Equalizer faders would stay
                // orange on a tinted screen.
                sliderTheme: base.sliderTheme.copyWith(
                  activeTrackColor: colors.accent,
                  thumbColor: colors.accent,
                  overlayColor: colors.accent.withValues(alpha: 0.16),
                  inactiveTrackColor: colors.accent.withValues(alpha: 0.26),
                ),
                progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
                  color: colors.accent,
                ),
              );
        return Theme(
          data: themedData,
          // Everything below reads its colours from the theme, so the palette
          // reaches the transport, the seek bar, the favourite star and the
          // artwork placeholder without threading it through each widget.
          child: Builder(
            builder: (themed) =>
                _buildScreen(themed, audio, controller, track, chosen),
          ),
        );
      },
    );
  }

  Widget _buildScreen(
    BuildContext context,
    AudioServices audio,
    AudioController controller,
    AudioTrack? track,
    NowPlayingPalette? chosen,
  ) {
    final mediaSize = MediaQuery.sizeOf(context);
    final wideViewport = mediaSize.width >= 720 && mediaSize.height < 700;
    final body = track == null
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nothing is playing. Choose a track in Audio.'),
            ),
          )
        : _content(context, audio, track);
    if (widget.embedded) {
      return Stack(
        children: [
          Positioned.fill(
            child: NowPlayingBackdrop(track: track, palette: chosen),
          ),
          body,
          if (track != null && _activeSheet != null && _sheetAnim.value > 0)
            _buildSheetOverlay(audio, track),
        ],
      );
    }
    return PopScope(
      canPop: _activeSheet == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _activeSheet != null) _closeSheet();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): () =>
              unawaited(controller.togglePlay()),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              unawaited(controller.seekBy(audio.store.skipForward)),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              unawaited(controller.seekBy(-audio.store.skipBack)),
        },
        child: Focus(
          autofocus: true,
          child: Stack(
            children: [
              Positioned.fill(
                child: NowPlayingBackdrop(track: track, palette: chosen),
              ),
              Scaffold(
                // The backdrop sits behind the whole screen, including the
                // header and the bottom section.
                backgroundColor: Colors.transparent,
                appBar: PreferredSize(
                  preferredSize: const Size.fromHeight(kToolbarHeight),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    dragStartBehavior: DragStartBehavior.down,
                    onVerticalDragStart: _activeSheet == null
                        ? _onDismissScreenDragStart
                        : null,
                    onVerticalDragUpdate: _activeSheet == null
                        ? _onDismissScreenDragUpdate
                        : null,
                    onVerticalDragEnd: _activeSheet == null
                        ? _onDismissScreenDragEnd
                        : null,
                    onVerticalDragCancel: _cancelDismissScreenDrag,
                    child: AppBar(
                      backgroundColor: Colors.transparent,
                      leading: IconButton(
                        tooltip: 'Collapse',
                        icon: const Icon(Icons.keyboard_arrow_down),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      title: const Text('Now Playing'),
                      centerTitle: true,
                      titleTextStyle: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontSize: 16),
                    ),
                  ),
                ),
                body: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  dragStartBehavior: DragStartBehavior.down,
                  onVerticalDragStart: _activeSheet == null
                      ? _onDismissScreenDragStart
                      : null,
                  onVerticalDragUpdate: _activeSheet == null
                      ? _onDismissScreenDragUpdate
                      : null,
                  onVerticalDragEnd: _activeSheet == null
                      ? _onDismissScreenDragEnd
                      : null,
                  onVerticalDragCancel: _cancelDismissScreenDrag,
                  child: SafeArea(top: false, child: body),
                ),
                bottomNavigationBar: track == null || wideViewport
                    ? null
                    : _buildPullUpBar(audio, track),
              ),
              if (track != null && _activeSheet != null && _sheetAnim.value > 0)
                _buildSheetOverlay(audio, track),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, AudioServices audio, AudioTrack track) {
    final controller = audio.controller;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = PortaPalette.of(context);
    final dark = theme.brightness == Brightness.dark;
    // Secondary metadata sits on the artwork wash rather than on the flat
    // surface, so it is tinted from the body colour instead of the muted
    // token, which would drop below 4.5:1 over a bright cover.
    final secondaryStyle = TextStyle(
      fontSize: 13,
      height: 17 / 13,
      color: palette.text.withValues(alpha: 0.84),
    );
    final state = controller.state;
    final status = controller.status;
    final longForm = (track.duration ?? state.duration) >= longFormDuration;
    final favorite = isFavorite(audio, track);

    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 720 && bounds.maxHeight < 700;
        // Tall phones carry far more height than the phone composition needs,
        // so the cover is allowed to grow into it. Without that the extra room
        // collects as one empty band above the bottom section.
        final artSize = wide
            ? (bounds.maxHeight - 80).clamp(120.0, 342.0)
            : math
                  .min(bounds.maxWidth - 48, bounds.maxHeight * 0.5)
                  .clamp(120.0, 446.0);
        final surface = switch (controller.player) {
          final VideoSurfaceSource source => source.surface,
          _ => null,
        };
        final Widget artwork;
        if (track.isVideo) {
          final videoWidth = wide
              ? math.min(bounds.maxWidth * 0.5, 560.0)
              : math.min(bounds.maxWidth - 48, 560.0);
          artwork = GestureDetector(
            onTap: controller.togglePlay,
            child: Semantics(
              label: surface == null
                  ? 'Opening music video'
                  : 'Music video. Tap to play or pause.',
              child: SizedBox(
                width: videoWidth,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: surface == null
                        ? const ColoredBox(
                            color: Color(0xFF111111),
                            child: Center(
                              child: CircularProgressIndicator(
                                semanticsLabel: 'Opening music video',
                              ),
                            ),
                          )
                        : Video(
                            controller: surface,
                            controls: NoVideoControls,
                            fit: BoxFit.contain,
                          ),
                  ),
                ),
              ),
            ),
          );
        } else {
          final entries = controller.queue.entries;
          final nextIdx = controller.queue.manualNext;
          final prevIdx = controller.queue.manualPrevious;
          final nextTrack = nextIdx != null && nextIdx < entries.length
              ? entries[nextIdx].track
              : null;
          final prevTrack = prevIdx != null && prevIdx < entries.length
              ? entries[prevIdx].track
              : null;
          artwork = _ArtworkCarousel(
            track: track,
            previousTrack: prevTrack,
            previousIndex: prevIdx,
            nextTrack: nextTrack,
            size: artSize,
            dark: dark,
            clipToCard: wide || widget.embedded,
            controller: controller,
            skipBack: audio.store.skipBack,
            skipForward: audio.store.skipForward,
          );
        }

        final metadataBlock = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          controller.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (track.isVideo)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: MusicVideoBadge(),
                          ),
                        ),
                      const SizedBox(height: 7),
                      Text(
                        controller.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 18 / 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (track.tags.album?.trim().isNotEmpty ?? false) ...[
                        const SizedBox(height: 3),
                        Text(
                          track.tags.album!.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: secondaryStyle,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (canFavorite(track)) ...[
                      _IconAction(
                        tooltip: favorite
                            ? 'Remove from Favorites'
                            : 'Add to Favorites',
                        selected: favorite,
                        foreground: favorite ? colors.primary : null,
                        icon: favorite
                            ? Icons.star_rounded
                            : Icons.star_outline_rounded,
                        onPressed: () =>
                            setFavorite(context, [track], favorite: !favorite),
                      ),
                      const SizedBox(width: 4),
                    ],
                    _moreMenu(context, audio, track),
                  ],
                ),
              ],
            ),
            if (controller.message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(message, style: TextStyle(color: colors.error)),
                ),
              ),
          ],
        );

        final progressBlock = _progress(context, audio, controller, status);
        final transport = _transport(context, audio, longForm);

        if (wide || widget.embedded) {
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 900 : 480),
                child: wide
                    ? Row(
                        children: [
                          artwork,
                          const SizedBox(width: 32),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                metadataBlock,
                                const SizedBox(height: 22),
                                progressBlock,
                                const SizedBox(height: 24),
                                transport,
                                const SizedBox(height: 12),
                                _buildPullUpBar(audio, track),
                              ],
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: artwork),
                          const SizedBox(height: 28),
                          metadataBlock,
                          const SizedBox(height: 22),
                          progressBlock,
                          const SizedBox(height: 24),
                          transport,
                          const SizedBox(height: 12),
                          _buildPullUpBar(audio, track),
                        ],
                      ),
              ),
            ),
          );
        }

        // A tall phone has more height than the composition needs. The cover
        // grows into it and whatever is left becomes even air above and below
        // the block, instead of one empty band trapped under the transport.
        return SingleChildScrollView(
          controller: _scrollController,
          clipBehavior: Clip.none,
          padding: const EdgeInsets.fromLTRB(0, 20, 0, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 528,
                minHeight: math.max(0, bounds.maxHeight - 36),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: artwork),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 26),
                        metadataBlock,
                        const SizedBox(height: 30),
                        progressBlock,
                        const SizedBox(height: 22),
                        transport,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// [context] has to be passed in rather than read from the state: a track
  /// without a cover wraps this screen in the theme that carries its palette,
  /// and the state's own context sits above that wrapper.
  Widget _progress(
    BuildContext context,
    AudioServices audio,
    AudioController controller,
    PlaybackStatus? status,
  ) {
    final colors = Theme.of(context).colorScheme;
    final state = controller.state;
    final duration = state.duration.inMilliseconds.toDouble();
    final seekable = status == PlaybackStatus.ready && duration > 0;
    final position = (_scrub ?? state.position.inMilliseconds.toDouble()).clamp(
      0.0,
      duration > 0 ? duration : 0.0,
    );
    final elapsed = Duration(milliseconds: position.round());
    final remaining = state.duration - elapsed;
    final palette = PortaPalette.of(context);
    final sleepAt = controller.sleepAt;
    final timeStyle = TextStyle(
      fontSize: 12,
      height: 16 / 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.2,
      color: palette.text.withValues(alpha: 0.84),
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );

    return Column(
      children: [
        Row(
          children: [
            Text(durationLabel(elapsed), style: timeStyle),
            const Spacer(),
            // Only surfaces itself while a sleep timer is armed.
            if (controller.sleepAfterTrack || sleepAt != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bedtime_outlined,
                      size: 14,
                      color: colors.primary,
                      semanticLabel: controller.sleepAfterTrack
                          ? 'Sleep timer: end of track'
                          : 'Sleep timer running',
                    ),
                    const SizedBox(width: 4),
                    DefaultTextStyle.merge(
                      style: timeStyle.copyWith(color: colors.primary),
                      child: controller.sleepAfterTrack
                          ? const Text('Track')
                          : _Countdown(until: sleepAt!),
                    ),
                  ],
                ),
              ),
            InkWell(
              onTap: () => setState(() => _remaining = !_remaining),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Text(
                  duration <= 0
                      ? '—'
                      : _remaining
                      ? '-${durationLabel(remaining)}'
                      : durationLabel(state.duration),
                  style: timeStyle,
                  semanticsLabel: _remaining
                      ? 'Remaining ${durationLabel(remaining)}. Tap to show duration.'
                      : 'Duration ${durationLabel(state.duration)}. Tap to show remaining time.',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (controller.loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: LinearProgressIndicator(semanticsLabel: 'Opening audio'),
          )
        else
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              trackShape: const RoundedRectSliderTrackShape(),
              activeTrackColor: colors.primary,
              inactiveTrackColor:
                  NowPlayingPalette.forTrack(controller.track) == null
                  ? palette.border
                  : colors.primary.withValues(alpha: 0.26),
              secondaryActiveTrackColor: palette.muted.withValues(alpha: 0.42),
              thumbColor: colors.primary,
              overlayColor: colors.primary.withValues(alpha: 0.12),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 6,
                elevation: 0,
                pressedElevation: 0,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Semantics(
              label: 'Playback position',
              child: Slider(
                value: position,
                max: duration > 0 ? duration : 1,
                secondaryTrackValue: duration > 0
                    ? state.buffer.inMilliseconds.toDouble().clamp(
                        0.0,
                        duration,
                      )
                    : null,
                onChanged: seekable
                    ? (value) => setState(() => _scrub = value)
                    : null,
                // One seek when the drag ends, so the engine is not flooded.
                onChangeEnd: seekable
                    ? (value) {
                        setState(() => _scrub = null);
                        unawaited(
                          controller.seek(
                            Duration(milliseconds: value.round()),
                          ),
                        );
                      }
                    : null,
                semanticFormatterCallback: (value) =>
                    durationLabel(Duration(milliseconds: value.round())),
              ),
            ),
          ),
      ],
    );
  }

  Widget _transport(BuildContext context, AudioServices audio, bool longForm) {
    final controller = audio.controller;
    final playing = controller.playing;
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _TransportToggle(
          tooltip: controller.shuffle ? 'Shuffle on' : 'Shuffle off',
          icon: Icons.shuffle_rounded,
          on: controller.shuffle,
          onPressed: () {
            unawaited(controller.setShuffle(!controller.shuffle));
            _announce(controller.shuffle ? 'Shuffle on' : 'Shuffle off');
          },
        ),
        if (longForm)
          IconButton(
            tooltip: 'Back ${audio.store.skipBack.inSeconds} seconds',
            icon: const Icon(Icons.replay),
            onPressed: () => controller.seekBy(-audio.store.skipBack),
          ),
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: 'Previous',
            iconSize: 26,
            color: palette.text,
            icon: const Icon(Icons.skip_previous_rounded),
            onPressed: controller.hasPrevious ? controller.previous : null,
          ),
        ),
        SizedBox.square(
          dimension: 72,
          child: FilledButton(
            style: FilledButton.styleFrom(
              shape: const CircleBorder(),
              padding: EdgeInsets.zero,
              backgroundColor: colors.primary,
              foregroundColor: colors.onPrimary,
            ),
            onPressed: controller.togglePlay,
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 34,
              semanticLabel: playing ? 'Pause' : 'Play',
            ),
          ),
        ),
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: 'Next',
            iconSize: 26,
            color: palette.text,
            icon: const Icon(Icons.skip_next_rounded),
            onPressed: controller.hasNext ? controller.next : null,
          ),
        ),
        if (longForm)
          IconButton(
            tooltip: 'Forward ${audio.store.skipForward.inSeconds} seconds',
            icon: const Icon(Icons.forward_30),
            onPressed: () => controller.seekBy(audio.store.skipForward),
          ),
        _TransportToggle(
          tooltip: '${controller.repeat.label}. Tap to change.',
          icon: controller.repeat == QueueRepeat.one
              ? Icons.repeat_one
              : Icons.repeat,
          on: controller.repeat != QueueRepeat.off,
          onPressed: () {
            controller.cycleRepeat();
            _announce(controller.repeat.label);
          },
        ),
      ],
    );
  }

  void _announce(String text) {
    showAudioMessage(context, text);
  }

  Widget _moreMenu(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
  ) {
    final palette = PortaPalette.of(context);
    return IconButton(
      tooltip: 'More options',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      iconSize: 23,
      icon: Icon(Icons.more_vert, color: palette.muted),
      onPressed: () => _showMoreSheet(context, audio, track),
    );
  }

  void _showMoreSheet(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      isScrollControlled: true,
      builder: (sheetContext) => _MoreOptionsSheet(
        audio: audio,
        track: track,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    );
  }
}

/// Frosted 3-dot options sheet (Lark-style): track header plus grouped rows.
class _MoreOptionsSheet extends StatelessWidget {
  const _MoreOptionsSheet({
    required this.audio,
    required this.track,
    required this.onClose,
  });

  final AudioServices audio;
  final AudioTrack track;
  final VoidCallback onClose;

  Widget _row(
    BuildContext context,
    IconData icon,
    String label, {
    VoidCallback? onTap,
    Color? color,
  }) => ListTile(
    leading: Icon(icon, color: color),
    title: Text(label, style: TextStyle(color: color)),
    onTap: () {
      onClose();
      onTap?.call();
    },
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: colors.surface.withValues(alpha: 0.72),
          child: Container(
            padding: const EdgeInsets.only(bottom: 12),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.muted.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: AudioArtwork(track: track, size: 44),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                track.tags.artist ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit tags',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () {
                            onClose();
                            unawaited(showTrackInfo(context, track));
                          },
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 24),
                  _row(
                    context,
                    Icons.bookmarks_outlined,
                    'Bookmarks',
                    onTap: () => unawaited(showBookmarksSheet(context, track)),
                  ),
                  _row(
                    context,
                    Icons.speed,
                    'Playback speed',
                    onTap: () => unawaited(showSpeedSheet(context)),
                  ),
                  _row(
                    context,
                    Icons.bedtime_outlined,
                    'Sleep timer',
                    onTap: () => unawaited(showSleepTimerSheet(context)),
                  ),
                  _row(
                    context,
                    Icons.equalizer,
                    'Full equalizer',
                    onTap: () => unawaited(openEqualizer(context)),
                  ),
                  _row(
                    context,
                    Icons.info_outline,
                    'File information',
                    onTap: () => unawaited(showTrackInfo(context, track)),
                  ),
                  if (canFavorite(track))
                    _row(
                      context,
                      Icons.playlist_add,
                      'Add to playlist',
                      onTap: () => unawaited(addToPlaylist(context, [track])),
                    ),
                  const Divider(height: 24),
                  _row(
                    context,
                    Icons.stop_circle_outlined,
                    'Stop and close player',
                    color: colors.error,
                    onTap: () async {
                      await audio.controller.stop();
                      if (context.mounted) Navigator.maybePop(context);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A transport toggle whose on-state is a tonal field plus the accent glyph,
/// so the state reads by shape as well as colour. The tooltip and the spoken
/// announcement after each press carry it too.
class _TransportToggle extends StatelessWidget {
  const _TransportToggle({
    required this.tooltip,
    required this.icon,
    required this.on,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool on;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: on,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: 44,
          child: Material(
            color: on ? colors.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Icon(
                icon,
                size: 21,
                color: on ? colors.primary : palette.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A 44px circular icon action that stays bare without a background highlight
/// so it matches sibling toolbar icon buttons.
class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.foreground,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool selected;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: selected,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: 44,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Icon(icon, size: 22, color: foreground ?? palette.muted),
            ),
          ),
        ),
      ),
    );
  }
}

/// Visual overlay badge shown briefly when double-tapping cover zones.
@immutable
class _CoverFeedback {
  const _CoverFeedback({
    required this.icon,
    required this.alignment,
    this.label,
  });

  final IconData icon;
  final Alignment alignment;
  final String? label;
}

/// Interactive Now Playing album cover supporting double-tap zone seeking/play
/// and smooth finger-following horizontal cover transitions between tracks.
class _ArtworkCarousel extends StatefulWidget {
  const _ArtworkCarousel({
    required this.track,
    required this.previousTrack,
    required this.previousIndex,
    required this.nextTrack,
    required this.size,
    required this.dark,
    required this.clipToCard,
    required this.controller,
    required this.skipBack,
    required this.skipForward,
  });

  final AudioTrack track;
  final AudioTrack? previousTrack;
  final int? previousIndex;
  final AudioTrack? nextTrack;
  final double size;
  final bool dark;
  final bool clipToCard;
  final AudioController controller;
  final Duration skipBack;
  final Duration skipForward;

  @override
  State<_ArtworkCarousel> createState() => _ArtworkCarouselState();
}

class _ArtworkCarouselState extends State<_ArtworkCarousel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slideAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(() => setState(() {}));

  double _dragPx = 0;
  double _animStartPx = 0;
  double _animEndPx = 0;
  bool _animating = false;
  AudioTrack? _outgoingTrack;
  AudioTrack? _incomingTrack;
  AudioTrack? _pendingTargetTrack;

  late Uri _lastTrackRef;
  late int _lastQueueIndex;

  Offset? _doubleTapPos;
  _CoverFeedback? _feedback;
  Timer? _feedbackTimer;
  DateTime _lastSeekTap = DateTime.fromMillisecondsSinceEpoch(0);
  int _seekTapSeconds = 0;

  double get _step => widget.size + 24;

  @override
  void initState() {
    super.initState();
    _lastTrackRef = widget.track.reference;
    _lastQueueIndex = widget.controller.queue.index;
  }

  @override
  void didUpdateWidget(covariant _ArtworkCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_pendingTargetTrack != null &&
        widget.track.reference == _pendingTargetTrack!.reference) {
      _pendingTargetTrack = null;
    }
    final newIndex = widget.controller.queue.index;
    final len = widget.controller.queue.length;
    if (!_animating &&
        (widget.track.reference != _lastTrackRef ||
            newIndex != _lastQueueIndex)) {
      _pendingTargetTrack = null;
      final oldIndex = _lastQueueIndex;
      _lastTrackRef = widget.track.reference;
      _lastQueueIndex = newIndex;
      if (oldWidget.track.reference != widget.track.reference &&
          len > 0 &&
          !MediaQuery.disableAnimationsOf(context)) {
        final forwardWrap = oldIndex == len - 1 && newIndex == 0;
        final backwardWrap = oldIndex == 0 && newIndex == len - 1;
        final forward = forwardWrap || (!backwardWrap && newIndex > oldIndex);
        _runSlideAnimation(
          outgoing: oldWidget.track,
          incoming: widget.track,
          startPx: 0,
          endPx: forward ? -_step : _step,
          duration: const Duration(milliseconds: 240),
        );
      }
    }
  }

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _slideAnim.dispose();
    super.dispose();
  }

  void _runSlideAnimation({
    required AudioTrack? outgoing,
    required AudioTrack? incoming,
    required double startPx,
    required double endPx,
    required Duration duration,
  }) {
    _slideAnim.stop();
    setState(() {
      _outgoingTrack = outgoing;
      _incomingTrack = incoming;
      _animStartPx = startPx;
      _animEndPx = endPx;
      _animating = true;
    });
    _slideAnim.value = 0;
    _slideAnim
        .animateTo(1.0, duration: duration, curve: Curves.easeOutCubic)
        .whenCompleteOrCancel(() {
          if (!mounted) return;
          setState(() {
            _animating = false;
            _dragPx = 0;
            _outgoingTrack = null;
            _incomingTrack = null;
          });
        });
  }

  void _onDragStart(DragStartDetails details) {
    _pendingTargetTrack = null;
    if (_animating) {
      _slideAnim.stop();
      setState(() {
        _animating = false;
        _outgoingTrack = null;
        _incomingTrack = null;
        _dragPx = 0;
      });
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final next = _dragPx + details.delta.dx;
    if (next > 0 && widget.previousTrack == null) {
      _dragPx = (_dragPx + details.delta.dx * 0.28).clamp(0.0, 52.0);
    } else if (next < 0 && widget.nextTrack == null) {
      _dragPx = (_dragPx + details.delta.dx * 0.28).clamp(-52.0, 0.0);
    } else {
      _dragPx = next.clamp(-_step, _step);
    }
    setState(() {});
  }

  void _onDragEnd(DragEndDetails details) {
    final vx = details.primaryVelocity ?? 0;
    final threshold = widget.size * 0.26;
    final commitNext =
        widget.nextTrack != null && (vx < -360 || _dragPx <= -threshold);
    final commitPrev =
        widget.previousTrack != null &&
        widget.previousIndex != null &&
        (vx > 360 || _dragPx >= threshold);

    if (commitNext) {
      final target = widget.nextTrack!;
      final nextIndex = widget.controller.queue.manualNext;
      _lastTrackRef = target.reference;
      if (nextIndex != null) _lastQueueIndex = nextIndex;
      _pendingTargetTrack = target;
      unawaited(widget.controller.next());
      final remaining = ((_step + _dragPx) / _step).clamp(0.1, 1.0);
      _runSlideAnimation(
        outgoing: widget.track,
        incoming: target,
        startPx: _dragPx,
        endPx: -_step,
        duration: Duration(
          milliseconds: (remaining * 240).round().clamp(110, 240),
        ),
      );
      return;
    }

    if (commitPrev) {
      final target = widget.previousTrack!;
      final prevIndex = widget.previousIndex!;
      _lastTrackRef = target.reference;
      _lastQueueIndex = prevIndex;
      _pendingTargetTrack = target;
      unawaited(widget.controller.jumpTo(prevIndex));
      final remaining = ((_step - _dragPx) / _step).clamp(0.1, 1.0);
      _runSlideAnimation(
        outgoing: widget.track,
        incoming: target,
        startPx: _dragPx,
        endPx: _step,
        duration: Duration(
          milliseconds: (remaining * 240).round().clamp(110, 240),
        ),
      );
      return;
    }

    if (_dragPx != 0) {
      _runSlideAnimation(
        outgoing: widget.track,
        incoming: null,
        startPx: _dragPx,
        endPx: 0,
        duration: const Duration(milliseconds: 200),
      );
    }
  }

  void _onDragCancel() => _onDragEnd(DragEndDetails());

  void _onDoubleTap() {
    final x = _doubleTapPos?.dx ?? widget.size / 2;
    if (x < widget.size / 3) {
      _triggerSeek(forward: false);
      return;
    }
    if (x >= widget.size * 2 / 3) {
      _triggerSeek(forward: true);
      return;
    }
    final willPlay = !widget.controller.playing;
    unawaited(widget.controller.togglePlay());
    _showFeedback(
      _CoverFeedback(
        icon: willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded,
        alignment: Alignment.center,
      ),
    );
  }

  void _triggerSeek({required bool forward}) {
    final step = forward
        ? widget.skipForward.inSeconds
        : -widget.skipBack.inSeconds;
    final now = DateTime.now();
    final continuing =
        now.difference(_lastSeekTap) < const Duration(milliseconds: 1200) &&
        _seekTapSeconds.sign == step.sign;
    _seekTapSeconds = continuing ? _seekTapSeconds + step : step;
    _lastSeekTap = now;
    unawaited(widget.controller.seekBy(Duration(seconds: step)));
    _showFeedback(
      _CoverFeedback(
        icon: forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
        alignment: forward ? Alignment.centerRight : Alignment.centerLeft,
        label: '${_seekTapSeconds > 0 ? '+' : '−'}${_seekTapSeconds.abs()} s',
      ),
    );
  }

  void _showFeedback(_CoverFeedback feedback) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = feedback);
    _feedbackTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  Widget _coverCard(AudioTrack cardTrack, double offsetPx) {
    final scale = 1.0 - (offsetPx.abs() / _step * 0.05).clamp(0.0, 0.05);
    return KeyedSubtree(
      key: ValueKey(cardTrack.reference),
      child: Transform.translate(
        offset: Offset(offsetPx, 0),
        child: Transform.scale(
          scale: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              // A neutral contact shadow; the cover carries its own depth
              // instead of glowing in the accent colour.
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: widget.dark ? 0.62 : 0.28,
                  ),
                  blurRadius: 30,
                  offset: const Offset(0, 16),
                  spreadRadius: -12,
                ),
              ],
            ),
            child: AudioArtwork(
              key: ValueKey(cardTrack.reference),
              track: cardTrack,
              size: widget.size,
              radius: 28,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final offsetPx = _animating
        ? ui.lerpDouble(
            _animStartPx,
            _animEndPx,
            Curves.easeOutCubic.transform(_slideAnim.value),
          )!
        : _dragPx;

    final activeTrack = _pendingTargetTrack ?? widget.track;
    final cards = <Widget>[];
    if (_animating && _incomingTrack != null && _outgoingTrack != null) {
      final incomingOffset = _animEndPx < 0
          ? offsetPx + _step
          : offsetPx - _step;
      cards.add(_coverCard(_outgoingTrack!, offsetPx));
      cards.add(_coverCard(_incomingTrack!, incomingOffset));
    } else {
      final primary = _outgoingTrack ?? activeTrack;
      if (offsetPx > 0 && widget.previousTrack != null) {
        cards.add(_coverCard(widget.previousTrack!, offsetPx - _step));
      } else if (offsetPx < 0 && widget.nextTrack != null) {
        cards.add(_coverCard(widget.nextTrack!, offsetPx + _step));
      }
      cards.add(_coverCard(primary, offsetPx));
    }

    return Semantics(
      label: 'Album artwork. Double-tap left or right to seek, center to play or pause, swipe left or right to change track.',
      child: SizedBox.square(
        dimension: widget.size,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTapDown: (details) => _doubleTapPos = details.localPosition,
          onDoubleTap: _onDoubleTap,
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          onHorizontalDragCancel: _onDragCancel,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: widget.clipToCard ? Clip.hardEdge : Clip.none,
            children: [
              ...cards,
              if (_feedback case final fb?)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        child: Align(
                          alignment: fb.alignment,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.56),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: fb.label == null
                                ? Icon(fb.icon, color: Colors.white, size: 32)
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        fb.icon,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        fb.label!,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A sleep-timer countdown that ticks once a second on its own timer, so it
/// does not depend on playback updates.
class _Countdown extends StatefulWidget {
  const _Countdown({required this.until});

  final DateTime until;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(durationLabel(_until(widget.until)));
}

String _speed(double rate) =>
    rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate';

Duration _until(DateTime time) {
  final left = time.difference(DateTime.now());
  return left.isNegative ? Duration.zero : left;
}

// Playback speed -------------------------------------------------------------

Future<void> showSpeedSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.controller,
      builder: (sheet, _) {
        final controller = audio.controller;
        final rate = controller.rate;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Playback speed',
                  style: Theme.of(sheet).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '${_speed(rate)}× · Pitch is preserved.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
                Slider(
                  value: rate.clamp(0.5, 3.0),
                  min: 0.5,
                  max: 3,
                  divisions: 50,
                  label: '${_speed(rate)}×',
                  onChanged: controller.setRate,
                  semanticFormatterCallback: (value) =>
                      '${value.toStringAsFixed(2)} times',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final speed in playbackSpeeds)
                      ChoiceChip(
                        label: Text('${_speed(speed)}×'),
                        selected: (rate - speed).abs() < 0.001,
                        onSelected: (_) => controller.setRate(speed),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => controller.setRate(1),
                    child: const Text('Reset to normal speed'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Sleep timer ----------------------------------------------------------------

Future<void> showSleepTimerSheet(BuildContext context) async {
  final controller = AudioScope.of(context).controller;
  const custom = Duration(days: 1);
  const afterTrack = Duration(days: 2);
  final choice = await showModalBottomSheet<Duration?>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Sleep timer',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
              subtitle: const Text('Playback pauses when the timer ends.'),
            ),
            for (final minutes in [5, 10, 15, 30, 45, 60])
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('$minutes minutes'),
                onTap: () => Navigator.pop(sheet, Duration(minutes: minutes)),
              ),
            ListTile(
              leading: const Icon(Icons.music_off_outlined),
              title: const Text('End of current track'),
              onTap: () => Navigator.pop(sheet, afterTrack),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Custom duration'),
              onTap: () => Navigator.pop(sheet, custom),
            ),
            if (controller.sleepTimerActive)
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Turn off sleep timer'),
                onTap: () => Navigator.pop(sheet, Duration.zero),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == Duration.zero) {
    controller.cancelSleepTimer();
  } else if (choice == afterTrack) {
    controller.sleepAfterCurrentTrack();
  } else if (choice == custom) {
    final text = await askForText(
      context,
      title: 'Custom sleep timer',
      label: 'Minutes (1 to 720)',
      action: 'Start',
      maxLength: 3,
    );
    final minutes = int.tryParse(text?.trim() ?? '');
    if (minutes == null || minutes < 1 || minutes > 720) {
      if (text != null && context.mounted) {
        showAudioMessage(context, 'Enter a number of minutes from 1 to 720.');
      }
      return;
    }
    controller.setSleepTimer(Duration(minutes: minutes));
  } else {
    controller.setSleepTimer(choice);
  }
}

// Bookmarks ------------------------------------------------------------------

Future<void> showBookmarksSheet(
  BuildContext context,
  AudioTrack track,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.store,
      builder: (sheet, _) {
        final marks = audio.store.bookmarks(track.reference);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    'Bookmarks',
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                  subtitle: Text(track.title, maxLines: 1),
                ),
                if (canFavorite(track))
                  ListTile(
                    leading: const Icon(Icons.bookmark_add_outlined),
                    title: Text(
                      'Add bookmark at ${durationLabel(audio.controller.state.position)}',
                    ),
                    onTap: () => runAudioAction(
                      sheet,
                      () => audio.store.addBookmark(
                        track.reference,
                        Bookmark(audio.controller.state.position),
                      ),
                    ),
                  )
                else
                  const ListTile(
                    title: Text(
                      'Bookmarks are available for files in your library.',
                    ),
                  ),
                if (marks.isEmpty && canFavorite(track))
                  const ListTile(title: Text('No bookmarks yet.')),
                for (final (index, mark) in marks.indexed)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(durationLabel(mark.position)),
                    subtitle: mark.label.isEmpty ? null : Text(mark.label),
                    onTap: () {
                      Navigator.pop(sheet);
                      unawaited(audio.controller.seek(mark.position));
                    },
                    trailing: IconButton(
                      tooltip: 'Remove bookmark',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => runAudioAction(
                        sheet,
                        () =>
                            audio.store.removeBookmark(track.reference, index),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Track information ----------------------------------------------------------

/// Shows the facts PORTA knows about [track]. Missing values are omitted
/// rather than invented.
Future<void> showTrackInfo(BuildContext context, AudioTrack track) {
  final audio = AudioScope.of(context);
  final resolved = audio.loadedLibrary?.resolve(track) ?? track;
  final controller = audio.controller;
  final current = controller.track?.reference == track.reference;
  final state = controller.state;
  final params = state.audioParams;
  final tags = resolved.tags;
  final location = resolved.reference.scheme == 'file'
      ? resolved.reference.toFilePath()
      : null;
  final facts = <(String, String)>[
    ('Title', resolved.title),
    ('Filename', resolved.filename),
    if (tags.artist case final value?) ('Artist', value),
    if (tags.album case final value?) ('Album', value),
    if (tags.albumArtist case final value?) ('Album artist', value),
    if (tags.composer case final value?) ('Composer', value),
    if (tags.genre case final value?) ('Genre', value),
    if (tags.year case final value?) ('Year', '$value'),
    if (tags.track case final value?) ('Track number', '$value'),
    if (tags.disc case final value?) ('Disc number', '$value'),
    if (resolved.duration ?? (current ? state.duration : null) case final value?
        when value > Duration.zero)
      ('Duration', durationLabel(value)),
    if (resolved.format case final value?) ('Format', value),
    if (current)
      if (state.track.audio.codec case final codec? when codec.isNotEmpty)
        ('Codec', codec),
    if (current)
      if (state.audioBitrate case final bitrate?
          when bitrate.isFinite && bitrate > 0)
        ('Bitrate', '${(bitrate / 1000).round()} kb/s'),
    if (current)
      if (params.sampleRate case final rate?) ('Sample rate', '$rate Hz'),
    if (current)
      if (params.channelCount case final channels?)
        (
          'Channels',
          channels == 1
              ? 'Mono'
              : channels == 2
              ? 'Stereo'
              : '$channels',
        ),
    ('File size', resolved.details.sizeLabel),
    if (resolved.volume case final value?) ('Storage', value),
    if (location != null) ('Location', location),
    if (resolved.modified case final value?) ('Modified', dateLabel(value)),
  ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              'File information',
              style: Theme.of(sheet).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final (label, value) in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Semantics(
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 120,
                        child: Text(
                          label,
                          style: TextStyle(
                            color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(child: SelectableText(value)),
                    ],
                  ),
                ),
              ),
            if (!current)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Codec, bitrate and sample rate appear while this track plays.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy information'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: [
                          for (final (label, value) in facts) '$label: $value',
                        ].join('\n'),
                      ),
                    );
                    if (sheet.mounted) showAudioMessage(sheet, 'Copied.');
                  },
                ),
                if (canFavorite(track))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Add to playlist'),
                    onPressed: () {
                      Navigator.pop(sheet);
                      addToPlaylist(context, [track]);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

// Lyrics ---------------------------------------------------------------------

/// Picks an offline `.lrc` or text lyrics file, validates it, and persists
/// it in [AudioStore] for [track] without altering the audio file.
Future<Lyrics?> pickAndSaveOfflineLyrics(
  BuildContext context,
  AudioTrack track, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
}) async {
  final file = await pickFile();
  if (file == null) return null;
  try {
    final bytes = await file.access.readAll(maxBytes: 512 * 1024);
    final text = utf8.decode(bytes, allowMalformed: true);
    final parsed = parseLyrics(text);
    if (!context.mounted) return null;
    if (parsed.isEmpty) {
      showAudioMessage(context, 'That file has no lyrics PORTA can read.');
      return null;
    }
    final store = AudioScope.of(context).store;
    final saved = await runAudioAction(
      context,
      () => store.setAddedLyrics(
        track.reference,
        text,
        sourceName: file.details.name,
      ),
      success: 'Added offline lyrics for ${track.title}.',
    );
    return saved ? parsed : null;
  } on FileReadException {
    if (context.mounted) {
      showAudioMessage(
        context,
        'Lyrics files must be 512 KiB or smaller and readable.',
      );
    }
    return null;
  } finally {
    await file.releaseSelection?.call();
  }
}

/// Offline lyrics from a matching `.lrc` file, embedded tags, or a lyrics file
/// the listener opens. PORTA never downloads lyrics and never changes them.
///
/// Opened for the playing track, the screen follows track changes. Results
/// of a lookup that finishes after the track changed are ignored.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({
    super.key,
    required this.track,
    this.pickFile = pickSystemFile,
  });

  final AudioTrack track;
  final Future<SelectedFile?> Function() pickFile;

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  late AudioServices _audio;
  late AudioTrack _track = widget.track;
  late bool _following;
  Future<Lyrics?>? _lyrics;
  bool _follow = true;
  int _line = -1;
  Map<int, GlobalKey> _keys = {};
  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lyrics != null) return;
    _audio = AudioScope.of(context);
    _following = _audio.controller.track == widget.track;
    _audio.controller.current.addListener(_trackChanged);
    _load(widget.track);
  }

  @override
  void dispose() {
    _audio.controller.current.removeListener(_trackChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _load(AudioTrack track) {
    _track = track;
    _line = -1;
    _follow = true;
    // New keys for a new set of lines; old line widgets are discarded.
    _keys = {};
    final library = _audio.loadedLibrary;
    _lyrics = library?.lyrics(track) ?? Future.value(null);
  }

  void _trackChanged() {
    final current = _audio.controller.track;
    if (!_following || current == null || current == _track || !mounted) {
      return;
    }
    setState(() => _load(current));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _openFile() async {
    final track = _track;
    final parsed = await pickAndSaveOfflineLyrics(
      context,
      track,
      pickFile: widget.pickFile,
    );
    if (!mounted || track != _track || parsed == null) return;
    setState(() {
      _keys = {};
      _line = -1;
      _lyrics = Future.value(parsed);
    });
  }

  Future<void> _removeAdded() async {
    final track = _track;
    final removed = await runAudioAction(
      context,
      () => _audio.store.clearAddedLyrics(track.reference),
      success: 'Removed added offline lyrics.',
    );
    if (!mounted || !removed || track != _track) return;
    setState(() => _load(track));
  }

  void _followLine(int line) {
    if (line == _line) return;
    _line = line;
    if (!_follow || line < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _keys[line]?.currentContext;
      if (target == null || !mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.25,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final audio = _audio;
    final store = audio.store;
    final colors = Theme.of(context).colorScheme;
    final scale = store.lyricsScale;
    final centered = store.lyricsCentered;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_track.tags.artist case final artist?)
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Smaller text',
            icon: const Icon(Icons.text_decrease),
            onPressed: scale <= 0.8
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale - 0.1),
                  ),
          ),
          IconButton(
            tooltip: 'Larger text',
            icon: const Icon(Icons.text_increase),
            onPressed: scale >= 2.0
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale + 0.1),
                  ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Lyrics options',
            onSelected: (value) {
              switch (value) {
                case 'align':
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsStyle(centered: !centered),
                    ),
                  );
                case 'open':
                  unawaited(_openFile());
                case 'removeAdded':
                  unawaited(_removeAdded());
                case 'earlier' || 'later' || 'reset':
                  final current = store.lyricsOffset(_track.reference);
                  final next = switch (value) {
                    'earlier' => current - const Duration(milliseconds: 500),
                    'later' => current + const Duration(milliseconds: 500),
                    _ => Duration.zero,
                  };
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsOffset(_track.reference, next),
                      success: next == Duration.zero
                          ? 'Lyrics timing reset.'
                          : 'Lyrics timing ${_offsetLabel(next)}.',
                    ),
                  );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'align',
                child: Text(centered ? 'Align left' : 'Centre lines'),
              ),
              const PopupMenuItem(
                value: 'earlier',
                child: Text('Show lines 0.5 s earlier'),
              ),
              const PopupMenuItem(
                value: 'later',
                child: Text('Show lines 0.5 s later'),
              ),
              if (store.lyricsOffset(_track.reference) != Duration.zero)
                PopupMenuItem(
                  value: 'reset',
                  child: Text(
                    'Reset timing (${_offsetLabel(store.lyricsOffset(_track.reference))})',
                  ),
                ),
              const PopupMenuItem(
                value: 'open',
                child: Text('Open lyrics file'),
              ),
              if (store.hasAddedLyrics(_track.reference))
                const PopupMenuItem(
                  value: 'removeAdded',
                  child: Text('Remove added lyrics'),
                ),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => FutureBuilder<Lyrics?>(
          future: _lyrics,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final lyrics = snapshot.data;
            if (lyrics == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'No lyrics found for this track.\n\nPORTA reads offline lyrics added here, embedded lyrics in the file, or a .lrc file with the same name in the same folder.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: _openFile,
                      ),
                    ],
                  ),
                ),
              );
            }
            return NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                if (lyrics.synced && _follow) setState(() => _follow = false);
                return false;
              },
              child: ListenableBuilder(
                listenable: audio.controller,
                builder: (context, _) {
                  final playingThis = audio.controller.track == _track;
                  final line = playingThis
                      ? lyrics.lineAt(
                          audio.controller.state.position -
                              store.lyricsOffset(_track.reference),
                        )
                      : -1;
                  _followLine(line);
                  final base = Theme.of(context).textTheme.titleMedium!;
                  return Stack(
                    children: [
                      ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
                        itemCount: lyrics.lines.length,
                        itemBuilder: (context, index) {
                          final entry = lyrics.lines[index];
                          final current = index == line;
                          final instrumental = entry.text.trim().isEmpty;
                          final displayText = instrumental ? '•••' : entry.text;
                          // Distance-based opacity ramp (Obsidian-style): the
                          // active line is full strength, neighbours fade to
                          // ~55%, and lines further away step down to ~20%.
                          final distance = lyrics.synced && line >= 0
                              ? (index - line).abs()
                              : 0;
                          final opacity = lyrics.synced && line >= 0
                              ? (distance == 0
                                    ? 1.0
                                    : distance == 1
                                    ? 0.55
                                    : distance == 2
                                    ? 0.35
                                    : 0.2)
                              : 1.0;
                          final text = Semantics(
                            label: instrumental ? 'Instrumental Break' : null,
                            child: Text(
                              displayText,
                              textAlign: centered
                                  ? TextAlign.center
                                  : TextAlign.start,
                              style: base.copyWith(
                                fontSize: (base.fontSize ?? 16) * scale,
                                height: 1.4,
                                fontWeight: current
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: (!lyrics.synced || current)
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          );
                          return Opacity(
                            opacity: opacity,
                            child: Padding(
                              key: _keys.putIfAbsent(index, GlobalKey.new),
                              padding: EdgeInsets.symmetric(
                                vertical: instrumental ? 10 : 6,
                              ),
                              // Synchronized lines can be tapped to play from
                              // their real timestamp. Plain lyrics have no
                              // timestamps, so they never seek.
                              child: lyrics.synced && playingThis
                                  ? InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () {
                                        setState(() => _follow = true);
                                        unawaited(
                                          audio.controller.seek(
                                            entry.time! +
                                                store.lyricsOffset(
                                                  _track.reference,
                                                ),
                                          ),
                                        );
                                      },
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: text,
                                      ),
                                    )
                                  : SizedBox(
                                      width: double.infinity,
                                      child: text,
                                    ),
                            ),
                          );
                        },
                      ),
                      if (lyrics.synced && !_follow && playingThis)
                        Positioned(
                          bottom: 24,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: FilledButton.tonalIcon(
                              icon: const Icon(Icons.my_location),
                              label: const Text('Return to current line'),
                              onPressed: () {
                                setState(() => _follow = true);
                                _line = -2;
                              },
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: _LyricsControls(controller: audio.controller),
    );
  }
}

/// Compact playback controls so the listener can pause without leaving
/// Lyrics.
class _LyricsControls extends StatelessWidget {
  const _LyricsControls({required this.controller});

  final AudioController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (!controller.active) return const SizedBox.shrink();
      final state = controller.state;
      final total = state.duration.inMilliseconds;
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.surfaceContainerHigh,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 2,
                  value: total <= 0
                      ? 0
                      : (state.position.inMilliseconds / total).clamp(0.0, 1.0),
                ),
              ),
              Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      controller.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous',
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: controller.previous,
                  ),
                  IconButton(
                    tooltip: controller.playing ? 'Pause' : 'Play',
                    iconSize: 32,
                    icon: Icon(
                      controller.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: colors.primary,
                    ),
                    onPressed: controller.togglePlay,
                  ),
                  IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: controller.hasNext ? controller.next : null,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// "0.5 s later" or "1.5 s earlier" for a lyrics timing offset.
String _offsetLabel(Duration offset) {
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative ? '$seconds s earlier' : '$seconds s later';
}
