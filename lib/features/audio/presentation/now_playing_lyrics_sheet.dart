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

    return FutureBuilder<Lyrics?>(
      future: lyricsFuture,
      builder: (context, snapshot) {
        final waiting = snapshot.connectionState == ConnectionState.waiting;
        final lyrics = snapshot.data;
        final hasLyrics = lyrics != null && !lyrics.isEmpty;
        final Widget body;
        if (waiting) {
          body = const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        } else if (!hasLyrics) {
          body = SingleChildScrollView(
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
        } else {
          final playingThis = audio.controller.track == track;
          body = ListenableBuilder(
            listenable: audio.store,
            builder: (context, _) => SyncedLyricsView(
              lyrics: lyrics,
              controller: audio.controller,
              playingThis: playingThis,
              offset: audio.store.lyricsOffset(track.reference),
              scale: audio.store.lyricsScale,
              centered: audio.store.lyricsCentered,
              scrollController: SheetScrollHandoff.controllerOf(context),
              physics: SheetScrollHandoff.physicsOf(context),
            ),
          );
        }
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
                // The options menu takes the place of the Done button.
                trailing: _LyricsMenuButton(
                  track: track,
                  synced: hasLyrics && lyrics.synced,
                  hasLyrics: hasLyrics,
                  onAdd: onAddOfflineLyrics,
                  onRemove: onRemoveOfflineLyrics,
                ),
              ),
            ),
            Flexible(child: body),
          ],
        );
      },
    );
  }
}

/// The lyrics' options, where the Done button used to be. The menu says where
/// the lyrics came from and whether they are synced, and holds everything
/// that can be done to them: timing, text size, alignment, and adding or
/// removing the .lrc file.
class _LyricsMenuButton extends StatelessWidget {
  const _LyricsMenuButton({
    required this.track,
    required this.synced,
    required this.hasLyrics,
    required this.onAdd,
    required this.onRemove,
  });

  final AudioTrack track;
  final bool synced;
  final bool hasLyrics;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    final palette = PortaPalette.of(context);
    final added = store.addedLyricsFor(track.reference);
    final offset = store.lyricsOffset(track.reference);
    final scale = store.lyricsScale;
    final centered = store.lyricsCentered;
    final source = added == null ? 'Lyrics' : (added.sourceName ?? 'Added');
    return PopupMenuButton<String>(
      tooltip: 'Lyrics options',
      position: PopupMenuPosition.under,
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
                () =>
                    store.setLyricsStyle(scale: (scale + 0.1).clamp(0.8, 2.0)),
              ),
            );
          case 'smaller':
            unawaited(
              run(
                () =>
                    store.setLyricsStyle(scale: (scale - 0.1).clamp(0.8, 2.0)),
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
        // Where the lyrics came from and whether they are synced.
        PopupMenuItem(
          enabled: false,
          height: 36,
          child: Text(
            hasLyrics
                ? '$source · ${synced ? 'Synced' : 'Plain text'}'
                : 'No lyrics yet',
          ),
        ),
        const PopupMenuDivider(),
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
          child: Text(added != null ? 'Replace .lrc' : 'Add offline lyrics'),
        ),
        if (added != null)
          const PopupMenuItem(value: 'remove', child: Text('Remove added')),
      ],
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: palette.raised,
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.more_vert, size: 20, color: palette.text),
      ),
    );
  }
}
