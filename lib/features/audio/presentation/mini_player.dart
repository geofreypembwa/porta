import 'dart:async';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../audio_services.dart';
import 'audio_common.dart';
import 'marquee_text.dart';
import 'now_playing_screen.dart';

/// A compact view of the one audio session, shown across PORTA while a
/// track is loaded. It reads the shared controller and keeps no playback
/// state of its own.
///
/// Tapping or dragging upward on the card expands [NowPlayingScreen] cleanly
/// via an overlay drag session before handing off to [NowPlayingRoute] on release.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer>
    with SingleTickerProviderStateMixin {
  final GlobalKey _cardKey = GlobalKey();
  late final AnimationController _dragController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..addStatusListener(_onDragControllerStatus);
  OverlayEntry? _dragEntry;
  Rect? _dragSourceRect;
  GlobalKey? _dragChildKey;
  double _pendingDragDy = 0;
  bool _dragging = false;

  @override
  void dispose() {
    _dragController.removeStatusListener(_onDragControllerStatus);
    _clearDragOverlay();
    _dragController.dispose();
    super.dispose();
  }

  void _onDragControllerStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_dragging) {
      _clearDragOverlay();
    }
  }

  void _clearDragOverlay() {
    final entry = _dragEntry;
    _dragEntry = null;
    _dragSourceRect = null;
    _dragChildKey = null;
    if (entry != null) {
      entry.remove();
      entry.dispose();
    }
  }

  Rect? _cardRect() {
    final renderObject = _cardKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    final topLeft = renderObject.localToGlobal(Offset.zero);
    return topLeft & renderObject.size;
  }

  void _onDragStart(DragStartDetails details) {
    _pendingDragDy = 0;
    if (_dragEntry != null) {
      _dragController.stop();
      _dragging = true;
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final screen = MediaQuery.sizeOf(context);
    final travel = NowPlayingRoute.travelDistance(
      screen,
      _dragSourceRect ?? _cardRect(),
    );
    if (_dragEntry != null) {
      _dragging = true;
      _dragController.value =
          (_dragController.value - (details.delta.dy / travel)).clamp(0.0, 1.0);
      return;
    }

    _pendingDragDy += details.delta.dy;
    if (_pendingDragDy >= 0) return;

    final overlay =
        Navigator.maybeOf(context)?.overlay ?? Overlay.maybeOf(context);
    if (overlay == null) return;

    final rect =
        _cardRect() ?? Rect.fromLTWH(0, screen.height - 76, screen.width, 76);
    final key = GlobalKey();
    final initialT = (-_pendingDragDy / travel).clamp(0.0, 1.0);
    _pendingDragDy = 0;
    _dragging = true;
    _dragSourceRect = rect;
    _dragChildKey = key;
    _dragController.value = initialT;

    final entry = OverlayEntry(
      builder: (overlayContext) => AnimatedBuilder(
        animation: _dragController,
        builder: (ctx, child) => NowPlayingRoute.buildSheetFrame(
          context: ctx,
          animation: _dragController,
          sourceRect: rect,
          linear: true,
          child: child!,
        ),
        child: IgnorePointer(
          child: NowPlayingScreen(
            key: key,
            routeAnimation: _dragController,
            sourceRect: rect,
          ),
        ),
      ),
    );
    _dragEntry = entry;
    overlay.insert(entry);
  }

  void _finishDrag({required double velocityDy, required bool canceled}) {
    _pendingDragDy = 0;
    _dragging = false;
    final entry = _dragEntry;
    if (entry == null) return;

    final progress = _dragController.value;
    final sourceRect = _dragSourceRect;
    final screenSize = MediaQuery.sizeOf(context);
    final travel = NowPlayingRoute.travelDistance(screenSize, sourceRect);
    final openTarget =
        !canceled &&
        NowPlayingRoute.shouldOpenAfterDrag(
          progress: progress,
          velocityDy: velocityDy,
          dismissGesture: false,
        );

    if (openTarget) {
      final childKey = _dragChildKey;
      _clearDragOverlay();
      unawaited(
        openNowPlaying(
          context,
          sourceRect: sourceRect,
          initialProgress: progress,
          initialVelocityDy: velocityDy,
          handoffKey: childKey,
        ),
      );
      return;
    }

    final durationMs = NowPlayingRoute.settleDurationMs(
      distance: progress,
      speedAlongDirection: velocityDy / travel,
      minSpeed: 2.6,
      minMs: 140,
      maxMs: 300,
    );
    if (progress > 0.0) {
      _dragController.animateBack(
        0.0,
        duration: Duration(milliseconds: durationMs),
        curve: Curves.easeOutCubic,
      );
    } else {
      _clearDragOverlay();
    }
  }

  void _onDragEnd(DragEndDetails details) => _finishDrag(
    velocityDy: details.velocity.pixelsPerSecond.dy,
    canceled: false,
  );

  void _onDragCancel() => _finishDrag(velocityDy: 0, canceled: true);

  @override
  Widget build(BuildContext context) {
    final hostRoute = ModalRoute.of(context);
    // Once Now Playing owns the screen, remove the source card from the
    // visual tree. The route transition carries the same surface to/from its
    // source rect, so a second card cannot remain visible underneath it.
    if (hostRoute != null && !hostRoute.isCurrent) {
      return const SizedBox.shrink();
    }
    final audio = AudioScope.maybeOf(context);
    if (audio == null) return const SizedBox.shrink();
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final track = controller.track;
        final colors = Theme.of(context).colorScheme;
        final animate = !MediaQuery.disableAnimationsOf(context);
        final dockInset = DockOverlayScope.visibleInsetOf(context);
        final child = track == null
            ? const SizedBox(width: double.infinity)
            : AnimatedPadding(
                duration: animate
                    ? const Duration(milliseconds: 220)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.only(bottom: dockInset),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  dragStartBehavior: DragStartBehavior.down,
                  onVerticalDragStart: _onDragStart,
                  onVerticalDragUpdate: _onDragUpdate,
                  onVerticalDragEnd: _onDragEnd,
                  onVerticalDragCancel: _onDragCancel,
                  child: KeyedSubtree(
                    key: _cardKey,
                    child: Material(
                      key: const ValueKey('mini-player-card'),
                      color: colors.surfaceContainerHigh,
                      child: SafeArea(
                        top: false,
                        bottom: dockInset == 0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _Progress(
                              controller.state.position,
                              controller.state.duration,
                            ),
                            SizedBox(
                              height: 64,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Semantics(
                                      button: true,
                                      label:
                                          'Now playing: ${controller.title}, ${controller.artist}. Open player.',
                                      excludeSemantics: true,
                                      child: InkWell(
                                        onTap: () {
                                          if (_dragEntry != null) {
                                            _dragController.stop();
                                            _clearDragOverlay();
                                          }
                                          unawaited(
                                            openNowPlaying(
                                              context,
                                              sourceRect: _cardRect(),
                                            ),
                                          );
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          child: Row(
                                            children: [
                                              AudioArtwork(
                                                track: track,
                                                size: 44,
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    // The same styles and 2 dp gap the
                                                    // player's compact header uses, so
                                                    // the text does not change as the
                                                    // player grows out of this card. A
                                                    // long line scrolls instead of
                                                    // ending in dots.
                                                    MarqueeText(
                                                      controller.title,
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .titleMedium
                                                          ?.copyWith(
                                                            fontWeight:
                                                                FontWeight.w700,
                                                          ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    MarqueeText(
                                                      controller.message ??
                                                          controller.artist,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        height: 16 / 12,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color:
                                                            controller
                                                                    .message ==
                                                                null
                                                            ? colors
                                                                  .onSurfaceVariant
                                                            : colors.error,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  LayoutBuilder(
                                    builder: (context, _) {
                                      final roomy =
                                          MediaQuery.sizeOf(context).width >=
                                          400;
                                      return Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          // Stop sits to the left, so previous,
                                          // play and next stay where the player
                                          // grows out of them whether or not the
                                          // music is paused.
                                          if (!controller.playing)
                                            IconButton(
                                              tooltip: 'Stop and close player',
                                              icon: const Icon(Icons.close),
                                              onPressed: () =>
                                                  unawaited(controller.stop()),
                                            ),
                                          if (roomy)
                                            IconButton(
                                              tooltip: 'Previous',
                                              icon: const Icon(
                                                Icons.skip_previous_rounded,
                                              ),
                                              onPressed: controller.previous,
                                            ),
                                          IconButton(
                                            tooltip: controller.playing
                                                ? 'Pause'
                                                : 'Play',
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
                                            icon: const Icon(
                                              Icons.skip_next_rounded,
                                            ),
                                            onPressed: controller.hasNext
                                                ? controller.next
                                                : null,
                                          ),
                                          const SizedBox(width: 4),
                                        ],
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
        return AnimatedSize(
          duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          child: child,
        );
      },
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress(this.position, this.duration);

  final Duration position;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final total = duration.inMilliseconds;
    return ExcludeSemantics(
      child: LinearProgressIndicator(
        minHeight: 2,
        value: total <= 0
            ? 0
            : (position.inMilliseconds / total).clamp(0.0, 1.0),
      ),
    );
  }
}
