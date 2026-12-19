import 'dart:async';

import 'now_playing_pull_up_bar.dart';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import 'now_playing_scroll_handoff.dart';

/// Interactive Lyrics pull-up sheet showing synchronized/plain lines with
/// tap-to-seek and direct access to adding/removing offline `.lrc` lyrics.
class LyricsSheetBody extends StatelessWidget {
  const LyricsSheetBody({
    super.key,
    required this.track,
    required this.lyricsFuture,
    required this.onDone,
    required this.onOpenFullLyrics,
    required this.onAddOfflineLyrics,
    required this.onRemoveOfflineLyrics,
  });

  final AudioTrack track;
  final Future<Lyrics?>? lyricsFuture;
  final VoidCallback onDone;
  final VoidCallback onOpenFullLyrics;
  final VoidCallback onAddOfflineLyrics;
  final VoidCallback onRemoveOfflineLyrics;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final hasAdded = audio.store.hasAddedLyrics(track.reference);
    final offset = audio.store.lyricsOffset(track.reference);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: NowPlayingSheetHeader(
            eyebrow: 'Synced Lyrics',
            title: track.title,
            onDone: onDone,
            extraAction: IconButton(
              tooltip: 'Full screen lyrics',
              icon: const Icon(Icons.open_in_full_rounded, size: 18),
              onPressed: () {
                onDone();
                onOpenFullLyrics();
              },
            ),
          ),
        ),
        Flexible(
          child: FutureBuilder<Lyrics?>(
            future: lyricsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final lyrics = snapshot.data;
              if (lyrics == null || lyrics.isEmpty) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'No lyrics found for this track yet.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.muted),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: onAddOfflineLyrics,
                      ),
                    ],
                  ),
                );
              }
              return ListenableBuilder(
                listenable: audio.controller,
                builder: (context, _) {
                  final playingThis = audio.controller.track == track;
                  final activeIdx = playingThis
                      ? lyrics.lineAt(audio.controller.state.position - offset)
                      : -1;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Flexible(
                        child: ListView.separated(
                          controller: SheetScrollHandoff.controllerOf(context),
                          physics: SheetScrollHandoff.physicsOf(context),
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                          itemCount: lyrics.lines.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final entry = lyrics.lines[index];
                            final active = index == activeIdx;
                            final time = entry.time;
                            return Material(
                              color: active
                                  ? colors.primaryContainer.withValues(
                                      alpha: 0.45,
                                    )
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: time != null && playingThis
                                    ? () => audio.controller.seek(time + offset)
                                    : null,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: active
                                      ? BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border(
                                            left: BorderSide(
                                              color: colors.primary,
                                              width: 3,
                                            ),
                                          ),
                                        )
                                      : null,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (time != null)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 2,
                                          ),
                                          child: Text(
                                            durationLabel(time),
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: palette.muted,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        entry.text.isEmpty
                                            ? '· · ·'
                                            : entry.text,
                                        style: TextStyle(
                                          fontSize: active ? 15.5 : 13.5,
                                          fontWeight: active
                                              ? FontWeight.w800
                                              : FontWeight.w500,
                                          color: active
                                              ? palette.text
                                              : palette.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      _LyricsFooter(
                        hasAdded: hasAdded,
                        onAdd: onAddOfflineLyrics,
                        onRemove: onRemoveOfflineLyrics,
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Actions at the foot of the Lyrics panel. Shown only once lines are on
/// screen: the empty state already offers "Add offline lyrics", so repeating
/// the same button underneath it is two doors into one room.
class _LyricsFooter extends StatelessWidget {
  const _LyricsFooter({
    required this.hasAdded,
    required this.onAdd,
    required this.onRemove,
  });

  final bool hasAdded;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          TextButton.icon(
            icon: const Icon(Icons.file_open_outlined, size: 17),
            label: Text(hasAdded ? 'Replace .lrc' : 'Add offline lyrics'),
            onPressed: onAdd,
          ),
          if (hasAdded)
            TextButton(onPressed: onRemove, child: const Text('Remove added')),
        ],
      ),
    );
  }
}
