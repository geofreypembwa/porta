import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../shared/dock_insets.dart';
import '../../../shared/porta_motion.dart';
import '../video_services.dart';
import 'video_player_screen.dart';

/// PORTA's in-app floating video player. It shows the same session's picture
/// at a small size while the viewer moves around PORTA. It never creates a
/// second decoder or a second session.
class VideoMiniPlayer extends StatelessWidget {
  const VideoMiniPlayer({super.key, this.reserveDockSpace = true});

  final bool reserveDockSpace;

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.maybeOf(context);
    if (video == null) return const SizedBox.shrink();
    final playback = video.playback;
    return ListenableBuilder(
      listenable: Listenable.merge([playback, video.store]),
      builder: (context, _) {
        // The floating window stands in for the bar.
        final item = video.store.settings.miniFloating ? null : playback.item;
        final colors = Theme.of(context).colorScheme;
        final dockInset = reserveDockSpace
            ? DockOverlayScope.visibleInsetOf(context)
            : 0.0;
        final surface = playback.session?.surface;
        final child = item == null
            ? const SizedBox(width: double.infinity)
            : AnimatedPadding(
                duration: PortaMotion.of(context),
                curve: PortaMotion.enter,
                padding: EdgeInsets.only(bottom: dockInset),
                child: _PullUp(
                  onPulled: () => unawaited(openVideoPlayer(context)),
                  child: Material(
                    color: colors.surfaceContainerHigh,
                    child: SafeArea(
                      top: false,
                      bottom: reserveDockSpace && dockInset == 0,
                      child: SizedBox(
                        height: 68,
                        child: Row(
                          children: [
                            Expanded(
                              // Its own node: merged upwards, it would name
                              // the whole screen.
                              child: Semantics(
                                container: true,
                                button: true,
                                label: 'Video: ${item.title}. Open player.',
                                onTap: () => openVideoPlayer(context),
                                excludeSemantics: true,
                                child: InkWell(
                                  onTap: () => openVideoPlayer(context),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      6,
                                      8,
                                      6,
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          child: SizedBox(
                                            width: 100,
                                            height: 56,
                                            child: ColoredBox(
                                              color: Colors.black,
                                              child: surface == null
                                                  ? const Icon(
                                                      Icons.movie_outlined,
                                                      color: Colors.white54,
                                                    )
                                                  : Video(
                                                      key: ObjectKey(surface),
                                                      controller: surface,
                                                      controls: NoVideoControls,
                                                      wakelock: false,
                                                      pauseUponEnteringBackgroundMode:
                                                          false,
                                                      resumeUponEnteringForegroundMode:
                                                          false,
                                                      subtitleViewConfiguration:
                                                          const SubtitleViewConfiguration(
                                                            visible: false,
                                                          ),
                                                    ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Text(
                                            playback.message ?? item.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: playback.message == null
                                                  ? null
                                                  : colors.error,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: playback.playing
                                  ? 'Pause video'
                                  : 'Play video',
                              iconSize: 32,
                              icon: Icon(
                                playback.playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: colors.primary,
                              ),
                              onPressed: playback.togglePlay,
                            ),
                            IconButton(
                              tooltip: 'Close video',
                              icon: const Icon(Icons.close),
                              onPressed: () => unawaited(playback.stop()),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
        return AnimatedSize(
          duration: PortaMotion.of(context),
          alignment: Alignment.bottomCenter,
          child: child,
        );
      },
    );
  }
}

/// Calls [onPulled] once when [child] is dragged upwards, as Audio's card
/// opens Now Playing.
class _PullUp extends StatefulWidget {
  const _PullUp({required this.onPulled, required this.child});

  final VoidCallback onPulled;
  final Widget child;

  @override
  State<_PullUp> createState() => _PullUpState();
}

class _PullUpState extends State<_PullUp> {
  /// How far up the finger has gone; null once the player was asked for.
  double? _up = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    // For a screen reader the bar itself opens the player; a drag would only
    // offer to scroll it.
    excludeFromSemantics: true,
    onVerticalDragStart: (_) => _up = 0,
    onVerticalDragUpdate: (details) {
      final up = _up;
      if (up == null) return;
      _up = up - details.delta.dy;
      if (_up! < 24) return;
      _up = null;
      widget.onPulled();
    },
    child: widget.child,
  );
}

/// The small player as a window over PORTA: drag it anywhere, pinch it to
/// resize, tap it for the full player. It shows while a video plays and no
/// full player is on screen.
class FloatingVideo extends StatefulWidget {
  const FloatingVideo({super.key, required this.navigator});

  final GlobalKey<NavigatorState> navigator;

  @override
  State<FloatingVideo> createState() => _FloatingVideoState();
}

class _FloatingVideoState extends State<FloatingVideo> {
  /// The place and size while fingers are on it: left, top, width.
  (double, double, double)? _held;
  double _startWidth = 0;

  /// Counts gestures, so a slow save cannot let go of a later one.
  int _gesture = 0;

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final playback = video.playback;
    return ListenableBuilder(
      listenable: Listenable.merge([playback, video.store]),
      builder: (context, _) {
        final settings = video.store.settings;
        final item = playback.item;
        if (!settings.miniFloating ||
            item == null ||
            playback.casual ||
            playback.inPip ||
            playback.countdownViewers > 0) {
          return const SizedBox.shrink();
        }
        final screen = MediaQuery.sizeOf(context);
        final edge = MediaQuery.paddingOf(context);
        final room = Rect.fromLTRB(
          edge.left + 8,
          edge.top + 8,
          screen.width - edge.right - 8,
          // Clear of the dock and the music bar.
          screen.height - edge.bottom - 96,
        );
        double widthFor(double wanted) => wanted.clamp(
          math.min(180, room.width),
          math.min(room.width, math.max(180, room.height * 16 / 9)),
        );
        final width = widthFor(_held?.$3 ?? screen.width * settings.miniWidth);
        final height = width * 9 / 16;
        final freeX = math.max(0.0, room.width - width);
        final freeY = math.max(0.0, room.height - height);
        final left = (_held?.$1 ?? room.left + freeX * settings.miniX).clamp(
          room.left,
          room.left + freeX,
        );
        final top = (_held?.$2 ?? room.top + freeY * settings.miniY).clamp(
          room.top,
          room.top + freeY,
        );
        final surface = playback.session?.surface;
        Widget button(String label, IconData icon, VoidCallback onPressed) =>
            Semantics(
              label: label,
              child: IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0x99000000),
                  foregroundColor: Colors.white,
                ),
                icon: Icon(icon),
                onPressed: onPressed,
              ),
            );
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: GestureDetector(
                onTap: () {
                  final context = widget.navigator.currentContext;
                  if (context != null) unawaited(openVideoPlayer(context));
                },
                onScaleStart: (_) {
                  _gesture++;
                  _startWidth = width;
                  _held = (left, top, width);
                },
                onScaleUpdate: (details) => setState(() {
                  final held = _held ?? (left, top, width);
                  final next = widthFor(_startWidth * details.scale);
                  // Growing keeps the middle where it was.
                  final grown = next - held.$3;
                  _held = (
                    held.$1 + details.focalPointDelta.dx - grown / 2,
                    held.$2 + details.focalPointDelta.dy - grown * 9 / 32,
                    next,
                  );
                }),
                onScaleEnd: (_) {
                  final gesture = _gesture;
                  final x = freeX <= 0 ? 1.0 : (left - room.left) / freeX;
                  final y = freeY <= 0 ? 1.0 : (top - room.top) / freeY;
                  unawaited(
                    video.store
                        .updateSettings({
                          'miniX': x,
                          'miniY': y,
                          'miniWidth': width / screen.width,
                        })
                        .catchError((Object _) {})
                        .whenComplete(() {
                          if (mounted && gesture == _gesture) {
                            setState(() => _held = null);
                          }
                        }),
                  );
                },
                child: Material(
                  color: Colors.black,
                  elevation: 8,
                  borderRadius: BorderRadius.circular(10),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (surface != null)
                        Video(
                          key: ObjectKey(surface),
                          controller: surface,
                          controls: NoVideoControls,
                          wakelock: false,
                          pauseUponEnteringBackgroundMode: false,
                          resumeUponEnteringForegroundMode: false,
                          subtitleViewConfiguration:
                              const SubtitleViewConfiguration(visible: false),
                        ),
                      Align(
                        alignment: Alignment.topRight,
                        child: button(
                          'Close video',
                          Icons.close,
                          () => unawaited(playback.stop()),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: button(
                          playback.playing ? 'Pause video' : 'Play video',
                          playback.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          () => unawaited(playback.togglePlay()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
