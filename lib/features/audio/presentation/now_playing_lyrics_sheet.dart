import 'dart:async';

import 'now_playing_pull_up_bar.dart';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'find_lyrics_online.dart';
import 'lyrics_settings_sheet.dart';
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
                const SizedBox(height: 8),
                FindLyricsOnlineButton(track: track),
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
              timing: audio.store.lyricsTiming(track.reference),
              scale: audio.store.lyricsScale,
              centered: audio.store.lyricsCentered,
              sweep: audio.store.lyricsSweep,
              blur: audio.store.lyricsBlur,
              autoFollow: audio.store.lyricsFollow,
              tapToSeek: audio.store.lyricsTapToSeek,
              spacing: audio.store.lyricsSpacing,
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
                trailing: _LyricsSettingsButton(
                  track: track,
                  lyrics: hasLyrics ? lyrics : null,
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

/// The lyrics settings, where the Done button used to be. It carries the "Aa"
/// of text settings rather than the three dots of the song's own menu.
class _LyricsSettingsButton extends StatelessWidget {
  const _LyricsSettingsButton({
    required this.track,
    required this.lyrics,
    required this.synced,
    required this.hasLyrics,
    required this.onAdd,
    required this.onRemove,
  });

  final AudioTrack track;
  final Lyrics? lyrics;
  final bool synced;
  final bool hasLyrics;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return Tooltip(
      message: 'Lyrics settings',
      child: Semantics(
        button: true,
        label: 'Lyrics settings',
        excludeSemantics: true,
        child: InkResponse(
          radius: 22,
          onTap: () => unawaited(
            showLyricsSettings(
              context,
              track: track,
              lyrics: lyrics,
              synced: synced,
              hasLyrics: hasLyrics,
              onAdd: onAdd,
              onRemove: onRemove,
            ),
          ),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: palette.raised,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.text_fields_rounded,
              size: 20,
              color: palette.text,
            ),
          ),
        ),
      ),
    );
  }
}
