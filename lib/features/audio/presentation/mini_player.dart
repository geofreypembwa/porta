import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../audio_services.dart';
import 'audio_common.dart';
import 'now_playing_screen.dart';

/// A compact view of the one audio session, shown across PORTA while a
/// track is loaded. It reads the shared controller and keeps no playback
/// state of its own.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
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
                child: Material(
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
                                  onTap: () => openNowPlaying(context),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: Row(
                                      children: [
                                        AudioArtwork(track: track, size: 44),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                controller.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              Text(
                                                controller.message ??
                                                    controller.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color:
                                                      controller.message == null
                                                      ? colors.onSurfaceVariant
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
                                    MediaQuery.sizeOf(context).width >= 400;
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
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
                                      icon: const Icon(Icons.skip_next_rounded),
                                      onPressed: controller.hasNext
                                          ? controller.next
                                          : null,
                                    ),
                                    if (!controller.playing)
                                      IconButton(
                                        tooltip: 'Stop and close player',
                                        icon: const Icon(Icons.close),
                                        onPressed: () =>
                                            unawaited(controller.stop()),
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
