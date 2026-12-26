import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show AudioTrack, SubtitleTrack;

import '../../files/file_access.dart';
import '../../../shared/equalizer.dart';
import '../data/video_store.dart';
import '../domain/video_item.dart';
import '../playback/video_playback.dart';
import '../video_services.dart';
import 'video_common.dart';
import '../../../shared/messages.dart';
import '../../../shared/file_labels.dart';

/// How the picture fills the player. Fill never stretches; Stretch does and
/// says so.
enum VideoFit {
  fit('Fit', 'Shows the whole picture.', BoxFit.contain),
  crop('Fill', 'Fills the screen and cuts off the edges.', BoxFit.cover),
  original(
    'Original',
    'The video’s own size, made smaller only when it does not fit.',
    BoxFit.scaleDown,
  ),
  stretch('Stretch', 'Distorts the picture to fill the screen.', BoxFit.fill);

  const VideoFit(this.label, this.description, this.boxFit);
  final String label;
  final String description;
  final BoxFit boxFit;
}

/// Aspect-ratio overrides for TV and phone shapes.
const standardRatios = <String, double>{
  '16:9': 16 / 9,
  '4:3': 4 / 3,
  '18:9': 18 / 9,
  '19.5:9': 19.5 / 9,
  '20:9': 20 / 9,
  '21:9': 21 / 9,
  '1:1': 1,
};

/// Aspect-ratio overrides for cinema releases.
const cinemaRatios = <String, double>{
  '1.85:1': 1.85,
  '2.21:1': 2.21,
  '2.35:1': 2.35,
  '2.39:1': 2.39,
};

String trackLabel(String id, String? title, String? language, {String? codec}) {
  if (id == 'auto') return 'Automatic';
  if (id == 'no') return 'Off';
  return [
    if (title case final title? when title.isNotEmpty) title else 'Track $id',
    if (language case final language?
        when language.isNotEmpty && language != 'und')
      language
    else
      'Unknown language',
    if (codec case final codec? when codec.isNotEmpty) codec,
  ].join(' · ');
}

String delayLabel(
  Duration delay, {
  required String later,
  required String earlier,
}) {
  if (delay == Duration.zero) return 'In sync (0 ms)';
  final ms = delay.inMilliseconds.abs();
  final amount = ms >= 1000 ? '${(ms / 1000).toStringAsFixed(1)} s' : '$ms ms';
  return delay.isNegative ? '$amount $earlier' : '$amount $later';
}

// Audio tracks --------------------------------------------------------------------

Future<void> showAudioTracks(BuildContext context) {
  final playback = VideoScope.of(context).playback;
  return showVideoSheet<void>(
    context,
    title: 'Audio',
    listenable: playback,
    children: (sheet) {
      final state = playback.state;
      final tracks = [
        for (final track in state.tracks.audio)
          if (track.id != 'auto') track,
      ];
      return [
        RadioGroup<String>(
          groupValue: state.track.audio.id,
          onChanged: (id) {
            final track = tracks.where((track) => track.id == id).firstOrNull;
            if (track != null) unawaited(playback.selectAudioTrack(track));
          },
          child: Column(
            children: [
              for (final AudioTrack track in tracks)
                RadioListTile<String>(
                  value: track.id,
                  title: Text(
                    trackLabel(
                      track.id,
                      track.title,
                      track.language,
                      codec: track.codec,
                    ),
                  ),
                  subtitle: track.channelscount == null
                      ? null
                      : Text('${track.channelscount} channels'),
                ),
            ],
          ),
        ),
        if (tracks.length <= 2)
          const ListTile(
            dense: true,
            title: Text('This video has one audio track.'),
          ),
        SwitchListTile(
          title: const Text('Mute'),
          value: playback.muted,
          onChanged: (_) => playback.toggleMute(),
        ),
        ListTile(
          leading: const Icon(Icons.av_timer),
          title: const Text('Audio timing'),
          subtitle: Text(
            delayLabel(playback.audioDelay, later: 'later', earlier: 'earlier'),
          ),
          onTap: () {
            Navigator.pop(sheet);
            showDelaySheet(context, audio: true);
          },
        ),
      ];
    },
  );
}

// Subtitles -----------------------------------------------------------------------

Future<void> showSubtitleTracks(
  BuildContext context, {
  required Future<SelectedFile?> Function() pickSubtitle,
}) {
  final playback = VideoScope.of(context).playback;
  return showVideoSheet<void>(
    context,
    title: 'Subtitles',
    listenable: playback,
    children: (sheet) {
      final state = playback.state;
      final tracks = [
        for (final track in state.tracks.subtitle)
          if (track.id != 'auto') track,
      ];
      return [
        RadioGroup<String>(
          groupValue: state.track.subtitle.id,
          onChanged: (id) {
            final track = tracks.where((track) => track.id == id).firstOrNull;
            if (track != null) unawaited(playback.selectSubtitleTrack(track));
          },
          child: Column(
            children: [
              for (final SubtitleTrack track in tracks)
                RadioListTile<String>(
                  value: track.id,
                  title: Text(
                    track.id == 'no'
                        ? 'Off'
                        : trackLabel(
                            track.id,
                            track.title,
                            track.language,
                            codec: track.codec,
                          ),
                  ),
                ),
            ],
          ),
        ),
        if (playback.subtitleSource case final source?)
          ListTile(
            dense: true,
            leading: const Icon(Icons.description_outlined),
            title: Text('Loaded from $source'),
          ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('Load subtitle file'),
          subtitle: const Text('SRT, WebVTT, ASS or SSA, up to 1 MB'),
          onTap: () async {
            Navigator.pop(sheet);
            final file = await pickSubtitle();
            if (file == null) return;
            try {
              await playback.loadSubtitle(file);
              final error = playback.session?.error;
              if (error != null && context.mounted) {
                showMessage(context, error);
              }
            } finally {
              await file.releaseSelection?.call();
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.library_add_outlined),
          title: const Text('Second subtitle'),
          subtitle: Text(playback.secondSubtitle ?? 'Off'),
          onTap: () {
            Navigator.pop(sheet);
            showSecondSubtitle(context, pickSubtitle: pickSubtitle);
          },
        ),
        ListTile(
          leading: const Icon(Icons.subtitles_outlined),
          title: const Text('Subtitle timing'),
          subtitle: Text(
            delayLabel(
              playback.subtitleDelay,
              later: 'later',
              earlier: 'earlier',
            ),
          ),
          onTap: () {
            Navigator.pop(sheet);
            showDelaySheet(context, audio: false);
          },
        ),
        ListTile(
          leading: const Icon(Icons.format_size),
          title: const Text('Subtitle appearance'),
          onTap: () {
            Navigator.pop(sheet);
            showSubtitleStyleSheet(context);
          },
        ),
      ];
    },
  );
}

/// Subtitle or audio delay. Steps of 100 ms and 500 ms, applied immediately
/// by the engine, and remembered for this video.
Future<void> showDelaySheet(BuildContext context, {required bool audio}) {
  final playback = VideoScope.of(context).playback;
  return showVideoSheet<void>(
    context,
    title: audio ? 'Audio timing' : 'Subtitle timing',
    listenable: playback,
    children: (sheet) {
      final delay = audio ? playback.audioDelay : playback.subtitleDelay;
      Future<void> set(Duration value) => audio
          ? playback.setAudioDelay(value)
          : playback.setSubtitleDelay(value);
      final earlier = audio ? 'Sound earlier' : 'Subtitles earlier';
      final later = audio ? 'Sound later' : 'Subtitles later';
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Semantics(
            liveRegion: true,
            child: Text(
              delayLabel(delay, later: 'later', earlier: 'earlier'),
              style: Theme.of(sheet).textTheme.headlineSmall,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              for (final (label, step) in [
                ('$earlier 0.5 s', -500),
                ('$earlier 0.1 s', -100),
                ('$later 0.1 s', 100),
                ('$later 0.5 s', 500),
              ])
                OutlinedButton(
                  onPressed: () => set(delay + Duration(milliseconds: step)),
                  child: Text(label),
                ),
            ],
          ),
        ),
        Align(
          child: TextButton(
            onPressed: delay == Duration.zero ? null : () => set(Duration.zero),
            child: const Text('Reset to 0'),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text(
            'A constant offset fixes timing that is off by the same amount throughout. Timing that drifts over the video can’t be corrected here.',
          ),
        ),
      ];
    },
  );
}

/// A second subtitle shown with the main one, for two languages at once.
Future<void> showSecondSubtitle(
  BuildContext context, {
  required Future<SelectedFile?> Function() pickSubtitle,
}) async {
  final playback = VideoScope.of(context).playback;
  // The one already on screen is not offered as a second.
  final main = await playback.shownSubtitleId();
  if (!context.mounted) return;
  return showVideoSheet<void>(
    context,
    title: 'Second subtitle',
    listenable: playback,
    children: (sheet) {
      final state = playback.state;
      final shown = playback.secondSubtitle;
      return [
        ListTile(
          leading: const Icon(Icons.subtitles_off_outlined),
          title: const Text('Off'),
          selected: shown == null,
          onTap: () {
            Navigator.pop(sheet);
            unawaited(playback.selectSecondSubtitle(null));
          },
        ),
        for (final track in state.tracks.subtitle)
          if (track.id != 'auto' && track.id != 'no' && track.id != main)
            ListTile(
              leading: const Icon(Icons.subtitles_outlined),
              title: Text(
                trackLabel(
                  track.id,
                  track.title,
                  track.language,
                  codec: track.codec,
                ),
              ),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(playback.selectSecondSubtitle(track));
              },
            ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('Open file'),
          subtitle: Text(shown ?? 'SRT, WebVTT, ASS or SSA, up to 1 MB'),
          onTap: () async {
            Navigator.pop(sheet);
            final file = await pickSubtitle();
            if (file == null) return;
            try {
              await playback.loadSecondSubtitle(file);
              final error = playback.session?.error;
              if (error != null && context.mounted) {
                showMessage(context, error);
              }
            } finally {
              await file.releaseSelection?.call();
            }
          },
        ),
      ];
    },
  );
}

/// Asks what to call the style in use and keeps it under that name.
Future<void> _saveStyle(BuildContext context, VideoStore store) async {
  var name = '';
  final chosen = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Save this style'),
      content: TextField(
        autofocus: true,
        maxLength: 30,
        decoration: const InputDecoration(labelText: 'Name'),
        onChanged: (value) => name = value,
        onSubmitted: (value) => Navigator.pop(dialog, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, name),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  final trimmed = chosen?.trim() ?? '';
  if (trimmed.isEmpty || !context.mounted) return;
  await runVideoAction(
    context,
    () => store.saveSubtitleStyle(trimmed, store.settings.subtitleStyle),
  );
}

/// Sound presets and bands for videos, the same filters Audio uses.
Future<void> showVideoEqualizer(BuildContext context) {
  final video = VideoScope.of(context);
  final store = video.store;
  return showVideoSheet<void>(
    context,
    title: 'Equalizer',
    listenable: store,
    children: (sheet) {
      final settings = store.settings;
      void set(Map<String, Object?> changes) => unawaited(
        runVideoAction(sheet, () => video.playback.setSound(changes)),
      );
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            children: [
              for (final MapEntry(:key, :value) in equalizerPresets.entries)
                ChoiceChip(
                  label: Text(key),
                  selected: settings.soundPreset == key,
                  onSelected: (_) =>
                      set({'soundPreset': key, 'soundGains': value}),
                ),
            ],
          ),
        ),
        for (final (i, hertz) in equalizerBands.indexed)
          ListTile(
            dense: true,
            leading: SizedBox(width: 56, child: Text(bandLabel(hertz))),
            title: Slider(
              value: settings.soundGains[i],
              min: -maxBandGain,
              max: maxBandGain,
              divisions: 24,
              label: '${settings.soundGains[i].round()} dB',
              onChanged: (gain) => set({
                'soundPreset': 'Custom',
                'soundGains': [...settings.soundGains]..[i] = gain,
              }),
            ),
          ),
        SwitchListTile(
          title: const Text('Even out loud and quiet'),
          value: settings.soundNight,
          onChanged: (on) => set({'soundNight': on}),
        ),
      ];
    },
  );
}

Future<void> showSubtitleStyleSheet(BuildContext context) {
  final store = VideoScope.of(context).store;
  return showVideoSheet<void>(
    context,
    title: 'Subtitle appearance',
    listenable: store,
    children: (sheet) {
      final style = store.settings.subtitleStyle;
      Future<void> set(SubtitleStyle value) =>
          runVideoAction(sheet, () => store.setSubtitleStyle(value));
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            children: [
              for (final MapEntry(:key, :value)
                  in SubtitleStyle.presets.entries)
                ChoiceChip(
                  label: Text(key),
                  selected: style == value,
                  onSelected: (_) => set(value),
                ),
            ],
          ),
        ),
        if (store.settings.ownSubtitleStyles.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Wrap(
              spacing: 8,
              children: [
                for (final MapEntry(:key, :value)
                    in store.settings.ownSubtitleStyles.entries)
                  InputChip(
                    label: Text(key),
                    selected: style == value,
                    onSelected: (_) => set(value),
                    deleteButtonTooltipMessage: 'Forget $key',
                    onDeleted: () => runVideoAction(
                      sheet,
                      () => store.saveSubtitleStyle(key, null),
                    ),
                  ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('Save this style'),
            onPressed: () => unawaited(_saveStyle(sheet, store)),
          ),
        ),
        ListTile(
          title: const Text('Font'),
          subtitle: Wrap(
            spacing: 8,
            children: [
              for (final MapEntry(:key, :value) in SubtitleStyle.fonts.entries)
                ChoiceChip(
                  label: Text(
                    value,
                    style: TextStyle(fontFamily: key.isEmpty ? null : key),
                  ),
                  selected: style.font == key,
                  onSelected: (_) => set(style.copyWith(font: key)),
                ),
            ],
          ),
        ),
        SwitchListTile(
          title: const Text('Bold'),
          value: style.bold,
          onChanged: (value) => set(style.copyWith(bold: value)),
        ),
        ListTile(
          title: const Text('Text size'),
          subtitle: Slider(
            value: style.size,
            min: 16,
            max: 72,
            divisions: 28,
            label: style.size.round().toString(),
            onChanged: (value) => set(style.copyWith(size: value)),
          ),
        ),
        ListTile(
          title: const Text('Distance from bottom'),
          subtitle: Slider(
            value: style.bottom,
            max: 600,
            divisions: 60,
            label: style.bottom.round().toString(),
            onChanged: (value) => set(style.copyWith(bottom: value)),
          ),
        ),
        ListTile(
          title: const Text('Text color'),
          subtitle: Wrap(
            spacing: 8,
            children: [
              for (final (name, color) in [
                ('White', 0xFFFFFFFF),
                ('Yellow', 0xFFFFEB3B),
                ('Cyan', 0xFF80DEEA),
                ('Green', 0xFFA5D6A7),
              ])
                ChoiceChip(
                  label: Text(name),
                  selected: style.color == color,
                  onSelected: (_) => set(style.copyWith(color: color)),
                ),
            ],
          ),
        ),
        ListTile(
          title: const Text('Background'),
          subtitle: Wrap(
            spacing: 8,
            children: [
              for (final (name, color) in [
                ('None', 0x00000000),
                ('Translucent', 0x99000000),
                ('Solid', 0xFF000000),
              ])
                ChoiceChip(
                  label: Text(name),
                  selected: style.background == color,
                  onSelected: (_) => set(style.copyWith(background: color)),
                ),
            ],
          ),
        ),
        ListTile(
          title: const Text('Background strength'),
          subtitle: Slider(
            value: (style.background >>> 24) / 255,
            divisions: 10,
            label: '${((style.background >>> 24) / 2.55).round()}%',
            onChanged: (value) => set(
              style.copyWith(
                background:
                    (style.background & 0x00FFFFFF) |
                    ((value * 255).round() << 24),
              ),
            ),
          ),
        ),
        SwitchListTile(
          title: const Text('Outline'),
          value: style.outline,
          onChanged: (value) => set(style.copyWith(outline: value)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text(
            'Applies to text subtitles. Styled ASS/SSA subtitles are shown as plain text, and image-based subtitles (PGS, VobSub) are not displayed by this player.',
          ),
        ),
      ];
    },
  );
}

// Speed -----------------------------------------------------------------------------

const videoSpeeds = [0.25, 0.5, 1.0, 1.25, 1.5, 2.0, 4.0, 8.0];

/// Speeds offered for touch-and-hold.
const holdSpeeds = [0.5, 1.5, 2.0, 3.0, 4.0];

/// A speed as the player's buttons show it: "1x", "1.25x", "0.5x".
String speedShort(double rate) {
  final rounded = (rate * 100).round() / 100;
  final text = rounded == rounded.roundToDouble()
      ? rounded.toStringAsFixed(0)
      : '$rounded';
  return '${text}x';
}

String speedLabel(double rate) {
  final rounded = (rate * 100).round() / 100;
  return '${rounded == rounded.roundToDouble() ? rounded.toStringAsFixed(1) : rounded}×';
}

// Chapters, bookmarks and A–B -------------------------------------------------------

Future<void> showChapters(BuildContext context) {
  final playback = VideoScope.of(context).playback;
  return showVideoSheet<void>(
    context,
    title: 'Chapters',
    listenable: playback,
    children: (sheet) {
      final current = playback.currentChapter;
      if (playback.chapters.isEmpty) {
        return const [
          ListTile(
            title: Text(
              'This video has no chapters. Use bookmarks to mark places instead.',
            ),
          ),
        ];
      }
      return [
        for (final chapter in playback.chapters)
          ListTile(
            selected: chapter.index == current?.index,
            leading: Text(videoTime(chapter.start)),
            title: Text(chapter.title),
            trailing: chapter.index == current?.index
                ? const Icon(Icons.play_arrow, semanticLabel: 'Current chapter')
                : null,
            onTap: () {
              Navigator.pop(sheet);
              unawaited(playback.seekChapter(chapter));
            },
          ),
      ];
    },
  );
}

Future<void> showBookmarks(BuildContext context, VideoItem item) {
  final video = VideoScope.of(context);
  return showVideoSheet<void>(
    context,
    title: 'Bookmarks',
    listenable: Listenable.merge([video.store, video.playback]),
    children: (sheet) {
      final marks = video.store.bookmarks(item.reference);
      return [
        if (isLibraryVideo(item))
          ListTile(
            leading: const Icon(Icons.bookmark_add_outlined),
            title: Text(
              'Add bookmark at ${videoTime(video.playback.state.position)}',
            ),
            onTap: () async {
              final position = video.playback.state.position;
              final name = await askVideoText(
                sheet,
                title: 'New bookmark',
                label: 'Name (optional)',
                action: 'Save',
              );
              if (name == null || !sheet.mounted) return;
              await runVideoAction(
                sheet,
                () => video.store.addBookmark(
                  item.reference,
                  VideoBookmark(position, name: name.trim()),
                ),
              );
            },
          )
        else
          const ListTile(
            title: Text('Bookmarks are available for videos in your library.'),
          ),
        if (marks.isEmpty && isLibraryVideo(item))
          const ListTile(dense: true, title: Text('No bookmarks yet.')),
        for (final (index, mark) in marks.indexed)
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: Text(
              mark.name.isEmpty
                  ? videoTime(mark.position)
                  : '${mark.name} · ${videoTime(mark.position)}',
            ),
            subtitle: mark.note.isEmpty ? null : Text(mark.note),
            onTap: () {
              Navigator.pop(sheet);
              unawaited(video.playback.seek(mark.position));
            },
            trailing: PopupMenuButton<String>(
              tooltip: 'Bookmark options',
              onSelected: (value) async {
                if (value == 'delete') {
                  await runVideoAction(
                    sheet,
                    () => video.store.removeBookmark(item.reference, index),
                  );
                  return;
                }
                final text = await askVideoText(
                  sheet,
                  title: value == 'rename'
                      ? 'Rename bookmark'
                      : 'Bookmark note',
                  label: value == 'rename' ? 'Name' : 'Note',
                  action: 'Save',
                  initial: value == 'rename' ? mark.name : mark.note,
                  maxLength: value == 'rename' ? 80 : 300,
                  maxLines: value == 'rename' ? 1 : 3,
                );
                if (text == null || !sheet.mounted) return;
                await runVideoAction(
                  sheet,
                  () => video.store.updateBookmark(
                    item.reference,
                    index,
                    VideoBookmark(
                      mark.position,
                      name: value == 'rename' ? text.trim() : mark.name,
                      note: value == 'note' ? text.trim() : mark.note,
                    ),
                  ),
                );
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(value: 'note', child: Text('Edit note')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ),
      ];
    },
  );
}

Future<void> showLoopSheet(BuildContext context) {
  final playback = VideoScope.of(context).playback;
  return showVideoSheet<void>(
    context,
    title: 'A–B repeat',
    listenable: playback,
    children: (sheet) => [
      ListTile(
        leading: const Icon(Icons.flag_outlined),
        title: Text(
          playback.loopA == null
              ? 'Set point A here'
              : 'Point A: ${videoTime(playback.loopA)} (set again here)',
        ),
        onTap: playback.setLoopA,
      ),
      ListTile(
        enabled: playback.loopA != null,
        leading: const Icon(Icons.flag),
        title: Text(
          playback.loopB == null
              ? 'Set point B here'
              : 'Point B: ${videoTime(playback.loopB)} (set again here)',
        ),
        onTap: () async {
          if (!await playback.setLoopB() && sheet.mounted) {
            showMessage(sheet, 'Point B must come after point A.');
          }
        },
      ),
      ListTile(
        enabled: playback.loopA != null || playback.loopB != null,
        leading: const Icon(Icons.close),
        title: const Text('Clear loop'),
        onTap: playback.clearLoop,
      ),
      if (playback.loopA != null && playback.loopB != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text(
            'Looping ${videoTime(playback.loopA)} to ${videoTime(playback.loopB)}.',
          ),
        ),
    ],
  );
}

Future<void> showSleepSheet(BuildContext context) async {
  final playback = VideoScope.of(context).playback;
  const custom = Duration(days: 1);
  const end = Duration(days: 2);
  final choice = await showVideoSheet<Duration>(
    context,
    title: 'Sleep timer',
    children: (sheet) => [
      const Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text(
          'The video pauses when the timer ends. Music in Audio is not affected.',
        ),
      ),
      for (final minutes in [5, 10, 15, 30, 45, 60])
        ListTile(
          leading: const Icon(Icons.timer_outlined),
          title: Text('$minutes minutes'),
          onTap: () => Navigator.pop(sheet, Duration(minutes: minutes)),
        ),
      ListTile(
        leading: const Icon(Icons.stop_circle_outlined),
        title: const Text('End of this video'),
        onTap: () => Navigator.pop(sheet, end),
      ),
      ListTile(
        leading: const Icon(Icons.edit_outlined),
        title: const Text('Custom duration'),
        onTap: () => Navigator.pop(sheet, custom),
      ),
      if (playback.sleepTimerActive)
        ListTile(
          leading: const Icon(Icons.close),
          title: const Text('Turn off sleep timer'),
          onTap: () => Navigator.pop(sheet, Duration.zero),
        ),
    ],
  );
  if (choice == null || !context.mounted) return;
  if (choice == Duration.zero) {
    playback.cancelSleepTimer();
  } else if (choice == end) {
    playback.sleepAfterCurrentVideo();
  } else if (choice == custom) {
    final text = await askVideoText(
      context,
      title: 'Custom sleep timer',
      label: 'Minutes (1 to 720)',
      action: 'Start',
      maxLength: 3,
    );
    final minutes = int.tryParse(text?.trim() ?? '');
    if (minutes == null || minutes < 1 || minutes > 720) {
      if (text != null && context.mounted) {
        showMessage(context, 'Enter a number of minutes from 1 to 720.');
      }
      return;
    }
    playback.setSleepTimer(Duration(minutes: minutes));
  } else {
    playback.setSleepTimer(choice);
  }
}

// Picture ----------------------------------------------------------------------------

/// Picture adjustments are applied by the engine's renderer for this session
/// and reset when another video opens. The file is never changed.
Future<void> showAdjustments(BuildContext context) async {
  final playback = VideoScope.of(context).playback;
  final values = {for (final name in VideoPlayback.adjustments) name: 0.0};
  var deinterlace = false;
  var rotation = 0;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setSheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  'Picture',
                  style: Theme.of(sheet).textTheme.titleMedium,
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'These change how this video is shown, not the file. Screen brightness is a separate gesture.',
                ),
              ),
              for (final name in VideoPlayback.adjustments)
                ListTile(
                  title: Text('${name[0].toUpperCase()}${name.substring(1)}'),
                  subtitle: Slider(
                    value: values[name]!,
                    min: -100,
                    max: 100,
                    divisions: 40,
                    label: values[name]!.round().toString(),
                    onChanged: (value) {
                      setSheet(() => values[name] = value);
                      unawaited(playback.setAdjustment(name, value.round()));
                    },
                  ),
                ),
              SwitchListTile(
                title: const Text('Deinterlace'),
                subtitle: const Text(
                  'For interlaced recordings such as some TV captures.',
                ),
                value: deinterlace,
                onChanged: (value) {
                  setSheet(() => deinterlace = value);
                  unawaited(playback.setDeinterlace(value));
                },
              ),
              ListTile(
                title: const Text('Rotate picture'),
                subtitle: Wrap(
                  spacing: 8,
                  children: [
                    for (final degrees in [0, 90, 180, 270])
                      ChoiceChip(
                        label: Text('$degrees°'),
                        selected: rotation == degrees,
                        onSelected: (_) {
                          setSheet(() => rotation = degrees);
                          unawaited(playback.setRotation(degrees));
                        },
                      ),
                  ],
                ),
              ),
              Align(
                child: TextButton(
                  onPressed: () {
                    setSheet(() {
                      values.updateAll((_, _) => 0);
                      deinterlace = false;
                      rotation = 0;
                    });
                    for (final name in VideoPlayback.adjustments) {
                      unawaited(playback.setAdjustment(name, 0));
                    }
                    unawaited(playback.setDeinterlace(false));
                    unawaited(playback.setRotation(0));
                  },
                  child: const Text('Reset to original'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Saves the current decoded frame as PNG where the viewer chooses. Desktop
/// only, because Android has no save dialog in PORTA yet.
Future<void> saveCurrentFrame(BuildContext context) async {
  final playback = VideoScope.of(context).playback;
  final item = playback.item;
  final bytes = await playback.captureFrame();
  if (!context.mounted) return;
  if (bytes == null || item == null) {
    showMessage(context, 'PORTA couldn’t capture this frame.');
    return;
  }
  final position = videoTime(playback.state.position).replaceAll(':', '-');
  final base = item.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final location = await getSaveLocation(
    suggestedName: '$base $position.png',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'PNG image', extensions: ['png']),
    ],
  );
  if (location == null || !context.mounted) return;
  try {
    // The system save dialog asks before replacing an existing file.
    await File(location.path).writeAsBytes(bytes, flush: true);
    if (context.mounted) showMessage(context, 'Frame saved.');
  } on FileSystemException {
    if (context.mounted) {
      showMessage(context, 'PORTA couldn’t save the frame there.');
    }
  }
}

// Information --------------------------------------------------------------------------

Future<void> showVideoInfo(BuildContext context, VideoItem item) async {
  final video = VideoScope.of(context);
  final playback = video.playback;
  final resolved = video.loadedLibrary?.resolve(item) ?? item;
  final current = playback.item?.reference == item.reference;
  final state = playback.state;
  final info = resolved.info;
  final location = resolved.reference.scheme == 'file'
      ? resolved.reference.toFilePath()
      : null;
  final width = current ? state.width : info.displayWidth;
  final height = current ? state.height : info.displayHeight;
  final groups = <String, List<(String, String)>>{
    'General': [
      ('Title', resolved.title),
      ('Filename', resolved.filename),
      if (resolved.format case final format?) ('Format', format),
      ('File size', resolved.details.sizeLabel),
      if (resolved.duration ?? (current ? state.duration : null)
          case final value? when value > Duration.zero)
        ('Duration', videoTime(value)),
      if (resolved.volume case final value?) ('Storage', value),
      if (location != null) ('Location', location),
      if (resolved.modified case final value?) ('Modified', dateLabel(value)),
    ],
    'Video': [
      if (width != null && height != null) ('Resolution', '$width × $height'),
      if (resolutionName(width, height) case final label?) ('Quality', label),
      if (info.rotation case final value? when value != 0)
        ('Rotation', '$value°'),
      if (info.averageFrameRate case final fps?)
        ('Average frame rate', '${fps.toStringAsFixed(2)} fps'),
      if (info.bitrate case final value?)
        ('Bitrate', '${(value / 1000).round()} kb/s'),
      if (info.hdrMetadata)
        (
          'HDR',
          'The file reports HDR. Whether it looks HDR depends on the screen.',
        ),
      if (current)
        if (state.track.video.codec case final codec? when codec.isNotEmpty)
          ('Codec', codec),
    ],
    'Audio': [
      for (final track in current ? state.tracks.audio : const <AudioTrack>[])
        if (track.id != 'auto' && track.id != 'no')
          (
            'Track ${track.id}${track.id == state.track.audio.id ? ' (active)' : ''}',
            trackLabel(
              track.id,
              track.title,
              track.language,
              codec: track.codec,
            ),
          ),
      if (!current && info.hasAudio != null)
        ('Sound', info.hasAudio! ? 'Has sound' : 'No sound'),
    ],
    'Subtitles': [
      for (final track
          in current ? state.tracks.subtitle : const <SubtitleTrack>[])
        if (track.id != 'auto' && track.id != 'no')
          (
            'Track ${track.id}${track.id == state.track.subtitle.id ? ' (active)' : ''}',
            trackLabel(
              track.id,
              track.title,
              track.language,
              codec: track.codec,
            ),
          ),
      if (current && playback.subtitleSource != null)
        ('External file', playback.subtitleSource!),
    ],
    'Chapters': [if (current) ('Chapters', '${playback.chapters.length}')],
  }..removeWhere((_, facts) => facts.isEmpty);
  await showVideoSheet<void>(
    context,
    title: 'File information',
    children: (sheet) => [
      for (final MapEntry(key: group, value: facts) in groups.entries) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text(group, style: Theme.of(sheet).textTheme.titleSmall),
        ),
        for (final (label, value) in facts)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Semantics(
              label: '$label: $value',
              excludeSemantics: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 132,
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
      ],
      if (!current)
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text('Codecs and tracks appear while the video plays.'),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('Copy information'),
              onPressed: () async {
                await Clipboard.setData(
                  ClipboardData(
                    text: [
                      for (final MapEntry(key: group, value: facts)
                          in groups.entries)
                        '$group\n${facts.map((fact) => '  ${fact.$1}: ${fact.$2}').join('\n')}',
                    ].join('\n'),
                  ),
                );
                if (sheet.mounted) showMessage(sheet, 'Copied.');
              },
            ),
            if (isLibraryVideo(item))
              OutlinedButton.icon(
                icon: const Icon(Icons.playlist_add),
                label: const Text('Add to playlist'),
                onPressed: () {
                  Navigator.pop(sheet);
                  addVideosToPlaylist(context, [item]);
                },
              ),
          ],
        ),
      ),
    ],
  );
}

/// Values reported by the engine right now. Nothing is estimated. The copied
/// summary leaves out filenames and paths.
Future<void> showDiagnostics(BuildContext context) async {
  final playback = VideoScope.of(context).playback;
  final values = await playback.diagnostics();
  if (!context.mounted) return;
  await showVideoSheet<void>(
    context,
    title: 'Playback diagnostics',
    children: (sheet) => [
      if (values.isEmpty)
        const ListTile(
          title: Text('The engine is not reporting values right now.'),
        ),
      for (final MapEntry(:key, :value) in values.entries)
        ListTile(dense: true, title: Text(key), trailing: Text(value)),
      ListTile(
        dense: true,
        title: const Text('Speed'),
        trailing: Text(speedLabel(playback.rate)),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.copy),
          label: const Text('Copy summary'),
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(
                text: [
                  'PORTA video diagnostics',
                  for (final MapEntry(:key, :value) in values.entries)
                    '$key: $value',
                  'Speed: ${speedLabel(playback.rate)}',
                ].join('\n'),
              ),
            );
            if (sheet.mounted) showMessage(sheet, 'Copied.');
          },
        ),
      ),
    ],
  );
}
