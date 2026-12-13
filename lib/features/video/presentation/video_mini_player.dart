import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../shared/dock_insets.dart';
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
      listenable: playback,
      builder: (context, _) {
        final item = playback.item;
        final colors = Theme.of(context).colorScheme;
        final animate = !MediaQuery.disableAnimationsOf(context);
        final dockInset = reserveDockSpace
            ? DockOverlayScope.visibleInsetOf(context)
            : 0.0;
        final surface = playback.session?.surface;
        final child = item == null
            ? const SizedBox(width: double.infinity)
            : AnimatedPadding(
                duration: animate
                    ? const Duration(milliseconds: 220)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.only(bottom: dockInset),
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
                            child: Semantics(
                              button: true,
                              label: 'Video: ${item.title}. Open player.',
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
                                        borderRadius: BorderRadius.circular(6),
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
              );
        return AnimatedSize(
          duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
          alignment: Alignment.bottomCenter,
          child: child,
        );
      },
    );
  }
}
