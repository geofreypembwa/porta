import 'dart:async';

import 'now_playing_pull_up_bar.dart';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import 'lyrics_view.dart';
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: NowPlayingSheetHeader(
            eyebrow: 'Lyrics',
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
              final playingThis = audio.controller.track == track;
              return ListenableBuilder(
                listenable: audio.store,
                builder: (context, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SyncedLyricsView(
                        lyrics: lyrics,
                        controller: audio.controller,
                        playingThis: playingThis,
                        offset: audio.store.lyricsOffset(track.reference),
                        scale: audio.store.lyricsScale,
                        centered: audio.store.lyricsCentered,
                        scrollController: SheetScrollHandoff.controllerOf(
                          context,
                        ),
                        physics: SheetScrollHandoff.physicsOf(context),
                      ),
                    ),
                    _LyricsStatusPill(
                      track: track,
                      synced: lyrics.synced,
                      onAdd: onAddOfflineLyrics,
                      onRemove: onRemoveOfflineLyrics,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// A small pill at the foot of the lyrics that says where they came from and
/// whether they are synced, and opens everything that can be done to them:
/// timing, text size, alignment, and adding or removing the .lrc file.
class _LyricsStatusPill extends StatelessWidget {
  const _LyricsStatusPill({
    required this.track,
    required this.synced,
    required this.onAdd,
    required this.onRemove,
  });

  final AudioTrack track;
  final bool synced;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    final colors = Theme.of(context).colorScheme;
    final added = store.addedLyricsFor(track.reference);
    final offset = store.lyricsOffset(track.reference);
    final scale = store.lyricsScale;
    final centered = store.lyricsCentered;
    final source = added == null ? 'Lyrics' : (added.sourceName ?? 'Added');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Center(
        child: PopupMenuButton<String>(
          tooltip: 'Lyrics options',
          position: PopupMenuPosition.over,
          onSelected: (value) {
            Future<void> run(Future<void> Function() action, [String? ok]) =>
                runAudioAction(context, action, success: ok);
            switch (value) {
              case 'add':
                onAdd();
              case 'remove':
                onRemove();
              case 'align':
                unawaited(run(() => store.setLyricsStyle(centered: !centered)));
              case 'bigger':
                unawaited(
                  run(
                    () => store.setLyricsStyle(
                      scale: (scale + 0.1).clamp(0.8, 2.0),
                    ),
                  ),
                );
              case 'smaller':
                unawaited(
                  run(
                    () => store.setLyricsStyle(
                      scale: (scale - 0.1).clamp(0.8, 2.0),
                    ),
                  ),
                );
              case 'earlier' || 'later' || 'reset':
                final next = switch (value) {
                  'earlier' => offset - const Duration(milliseconds: 500),
                  'later' => offset + const Duration(milliseconds: 500),
                  _ => Duration.zero,
                };
                unawaited(
                  run(
                    () => store.setLyricsOffset(track.reference, next),
                    next == Duration.zero
                        ? 'Lyrics timing reset.'
                        : 'Lyrics timing ${lyricsOffsetLabel(next)}.',
                  ),
                );
            }
          },
          itemBuilder: (_) => [
            if (synced) ...[
              const PopupMenuItem(
                value: 'earlier',
                child: Text('Show lines 0.5 s earlier'),
              ),
              const PopupMenuItem(
                value: 'later',
                child: Text('Show lines 0.5 s later'),
              ),
              if (offset != Duration.zero)
                PopupMenuItem(
                  value: 'reset',
                  child: Text('Reset timing (${lyricsOffsetLabel(offset)})'),
                ),
            ],
            PopupMenuItem(
              value: 'bigger',
              enabled: scale < 2.0,
              child: const Text('Larger text'),
            ),
            PopupMenuItem(
              value: 'smaller',
              enabled: scale > 0.8,
              child: const Text('Smaller text'),
            ),
            PopupMenuItem(
              value: 'align',
              child: Text(centered ? 'Align left' : 'Centre lines'),
            ),
            PopupMenuItem(
              value: 'add',
              child: Text(
                added != null ? 'Replace .lrc' : 'Add offline lyrics',
              ),
            ),
            if (added != null)
              const PopupMenuItem(value: 'remove', child: Text('Remove added')),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Text(
                    synced ? 'SYNC' : 'TEXT',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (offset != Duration.zero) ...[
                  const SizedBox(width: 8),
                  Text(
                    lyricsOffsetLabel(offset),
                    style: TextStyle(
                      fontSize: 11,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                const Icon(Icons.expand_less_rounded, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
