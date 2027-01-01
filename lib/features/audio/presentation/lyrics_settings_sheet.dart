import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../data/lyrics_embed.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import 'lyrics_calibration_sheet.dart';
import 'lyrics_screen.dart';
import 'lyrics_sync_screen.dart';
import 'lyrics_view.dart';

/// The lyrics settings: how the lines look, how they behave while the song
/// plays, their timing against the audio, and the .lrc file they come from.
/// Every change is saved at once and shows in the lyrics behind the sheet.
Future<void> showLyricsSettings(
  BuildContext context, {
  required AudioTrack track,
  required Lyrics? lyrics,
  required bool synced,
  required bool hasLyrics,
  required VoidCallback onAdd,
  required VoidCallback onRemove,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => _LyricsSettings(
      track: track,
      lyrics: lyrics,
      synced: synced,
      hasLyrics: hasLyrics,
      onAdd: () {
        Navigator.pop(sheet);
        onAdd();
      },
      onRemove: () {
        Navigator.pop(sheet);
        onRemove();
      },
      // The sheet closes first, so the answer can be seen.
      onSave: (lyrics) {
        Navigator.pop(sheet);
        unawaited(saveLyricsFile(context, track, lyrics));
      },
      onSync: (lyrics) {
        Navigator.pop(sheet);
        unawaited(openLyricsSync(context, track, lyrics));
      },
      onEmbed: (lyrics) {
        Navigator.pop(sheet);
        unawaited(addLyricsToSong(context, track, lyrics));
      },
    ),
  );
}

class _LyricsSettings extends StatelessWidget {
  const _LyricsSettings({
    required this.track,
    required this.lyrics,
    required this.synced,
    required this.hasLyrics,
    required this.onAdd,
    required this.onRemove,
    required this.onSave,
    required this.onEmbed,
    required this.onSync,
  });

  final AudioTrack track;
  final Lyrics? lyrics;
  final bool synced;
  final bool hasLyrics;
  final VoidCallback onAdd;
  final VoidCallback onRemove;
  final ValueChanged<Lyrics> onSave;
  final ValueChanged<Lyrics> onEmbed;
  final ValueChanged<Lyrics> onSync;

  @override
  Widget build(BuildContext context) {
    final store = AudioScope.of(context).store;
    final colors = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: colors.primary, fontWeight: FontWeight.w700);

    Future<void> save({
      double? scale,
      bool? centered,
      bool? sweep,
      bool? blur,
      bool? follow,
      bool? tapToSeek,
      double? spacing,
    }) => runAudioAction(
      context,
      () => store.setLyricsStyle(
        scale: scale,
        centered: centered,
        sweep: sweep,
        blur: blur,
        follow: follow,
        tapToSeek: tapToSeek,
        spacing: spacing,
      ),
    );

    Future<void> setTiming(LyricsTiming next) => runAudioAction(
      context,
      () => store.setLyricsTiming(track.reference, next),
    );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final timing = store.lyricsTiming(track.reference);
            final offset = timing.offset;
            final added = store.addedLyricsFor(track.reference);
            final scale = store.lyricsScale;
            final spacing = store.lyricsSpacing;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Lyrics settings',
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hasLyrics
                        ? '${added?.sourceName ?? 'Lyrics for this song'} · '
                              '${synced ? 'Synced' : 'Plain text'}'
                        : 'No lyrics for this song yet',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                  const SizedBox(height: 18),

                  Text('Text', style: labelStyle),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.text_decrease, size: 20),
                      Expanded(
                        child: Slider(
                          value: scale,
                          min: 0.8,
                          max: 2.0,
                          divisions: 12,
                          label: '${(scale * 100).round()}%',
                          semanticFormatterCallback: (v) =>
                              'Text size ${(v * 100).round()} percent',
                          onChanged: (value) => unawaited(save(scale: value)),
                        ),
                      ),
                      const Icon(Icons.text_increase, size: 20),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _Choice<double>(
                    label: 'Line spacing',
                    value: spacing,
                    options: const [
                      (0.6, 'Tight'),
                      (1.0, 'Normal'),
                      (1.5, 'Airy'),
                    ],
                    onChanged: (value) => unawaited(save(spacing: value)),
                  ),
                  const SizedBox(height: 10),
                  _Choice<bool>(
                    label: 'Alignment',
                    value: store.lyricsCentered,
                    options: const [(false, 'Left'), (true, 'Center')],
                    onChanged: (value) => unawaited(save(centered: value)),
                  ),

                  if (synced) ...[
                    const SizedBox(height: 18),
                    Text('While it plays', style: labelStyle),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Follow the song'),
                      subtitle: const Text(
                        'Scroll to the line being sung. Scrolling by hand '
                        'pauses it until you return.',
                      ),
                      value: store.lyricsFollow,
                      onChanged: (value) => unawaited(save(follow: value)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Highlight sweep'),
                      subtitle: const Text(
                        'A bright fill runs across the current line.',
                      ),
                      value: store.lyricsSweep,
                      onChanged: (value) => unawaited(save(sweep: value)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Blur distant lines'),
                      subtitle: const Text(
                        'Lines blur more the further they are from the current '
                        'one.',
                      ),
                      value: store.lyricsBlur,
                      onChanged: (value) => unawaited(save(blur: value)),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Tap a line to play from it'),
                      value: store.lyricsTapToSeek,
                      onChanged: (value) => unawaited(save(tapToSeek: value)),
                    ),

                    const SizedBox(height: 14),
                    Text('Timing for this song', style: labelStyle),
                    const SizedBox(height: 4),
                    Text(
                      timing.isNone
                          ? 'Lines appear on time.'
                          : 'Lines appear ${offset == Duration.zero ? 'on time at the start' : lyricsOffsetLabel(offset)}'
                                '${timing.rate == 1 ? '' : ', stretched by ${((timing.rate - 1) * 100).toStringAsFixed(2)}% over the song'}.',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (label, ms) in const [
                          ('−0.5 s', -500),
                          ('−0.1 s', -100),
                          ('+0.1 s', 100),
                          ('+0.5 s', 500),
                        ])
                          OutlinedButton(
                            onPressed: () => unawaited(
                              setTiming(
                                timing.withOffset(
                                  offset + Duration(milliseconds: ms),
                                ),
                              ),
                            ),
                            child: Text(label),
                          ),
                        if (!timing.isNone)
                          TextButton(
                            onPressed: () =>
                                unawaited(setTiming(LyricsTiming.none)),
                            child: const Text('Reset'),
                          ),
                      ],
                    ),
                    if (lyrics case final lyrics?) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.tune, size: 18),
                        label: const Text('Calibrate with two lines'),
                        onPressed: () => unawaited(
                          showLyricsCalibration(
                            context,
                            track: track,
                            lyrics: lyrics,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      'Earlier shows each line sooner; later shows it after. '
                      'Saved for this song only.',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],

                  const SizedBox(height: 18),
                  Text('Lyrics file', style: labelStyle),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.file_open_outlined, size: 18),
                        label: Text(
                          added != null ? 'Replace .lrc' : 'Add offline lyrics',
                        ),
                        onPressed: onAdd,
                      ),
                      if (lyrics case final lyrics? when hasLyrics && !synced)
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.touch_app_outlined, size: 18),
                          label: const Text('Sync these lyrics'),
                          onPressed: () => onSync(lyrics),
                        ),
                      if (lyrics case final lyrics?
                          when hasLyrics && track.reference.scheme == 'file')
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.save_outlined, size: 18),
                          label: const Text('Save lyrics file'),
                          onPressed: () => onSave(lyrics),
                        ),
                      if (lyrics case final lyrics?
                          when hasLyrics &&
                              track.reference.scheme == 'file' &&
                              canEmbedLyrics(track.reference.path))
                        FilledButton.tonalIcon(
                          icon: const Icon(
                            Icons.library_music_outlined,
                            size: 18,
                          ),
                          label: const Text('Add lyrics to song file'),
                          onPressed: () => onEmbed(lyrics),
                        ),
                      if (added != null)
                        OutlinedButton(
                          onPressed: onRemove,
                          child: const Text('Remove added'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.restart_alt, size: 18),
                      label: const Text('Reset display settings'),
                      onPressed: () => unawaited(
                        save(
                          scale: 1,
                          centered: false,
                          sweep: true,
                          blur: true,
                          follow: true,
                          tapToSeek: true,
                          spacing: 1,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A labelled row of mutually exclusive choices.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        const SizedBox(height: 6),
        SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [
            for (final (v, text) in options)
              ButtonSegment<T>(value: v, label: Text(text)),
          ],
          selected: {value},
          onSelectionChanged: (selection) => onChanged(selection.first),
        ),
      ],
    );
  }
}
