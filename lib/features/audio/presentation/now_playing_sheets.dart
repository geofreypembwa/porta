import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';

/// A sleep-timer countdown that ticks once a second on its own timer, so it
/// does not depend on playback updates.
class SleepCountdown extends StatefulWidget {
  const SleepCountdown({super.key, required this.until});

  final DateTime until;

  @override
  State<SleepCountdown> createState() => SleepCountdownState();
}

class SleepCountdownState extends State<SleepCountdown> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(durationLabel(timeUntil(widget.until)));
}

String _speed(double rate) =>
    rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate';

Duration timeUntil(DateTime time) {
  final left = time.difference(DateTime.now());
  return left.isNegative ? Duration.zero : left;
}

// Playback speed -------------------------------------------------------------

Future<void> showSpeedSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.controller,
      builder: (sheet, _) {
        final controller = audio.controller;
        final rate = controller.rate;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Playback speed',
                  style: Theme.of(sheet).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '${_speed(rate)}× · Pitch is preserved.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
                Slider(
                  value: rate.clamp(0.5, 3.0),
                  min: 0.5,
                  max: 3,
                  divisions: 50,
                  label: '${_speed(rate)}×',
                  onChanged: controller.setRate,
                  semanticFormatterCallback: (value) =>
                      '${value.toStringAsFixed(2)} times',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final speed in playbackSpeeds)
                      ChoiceChip(
                        label: Text('${_speed(speed)}×'),
                        selected: (rate - speed).abs() < 0.001,
                        onSelected: (_) => controller.setRate(speed),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => controller.setRate(1),
                    child: const Text('Reset to normal speed'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Sleep timer ----------------------------------------------------------------

Future<void> showSleepTimerSheet(BuildContext context) async {
  final controller = AudioScope.of(context).controller;
  const custom = Duration(days: 1);
  const afterTrack = Duration(days: 2);
  final choice = await showModalBottomSheet<Duration?>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Sleep timer',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
              subtitle: const Text('Playback pauses when the timer ends.'),
            ),
            for (final minutes in [5, 10, 15, 30, 45, 60])
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('$minutes minutes'),
                onTap: () => Navigator.pop(sheet, Duration(minutes: minutes)),
              ),
            ListTile(
              leading: const Icon(Icons.music_off_outlined),
              title: const Text('End of current track'),
              onTap: () => Navigator.pop(sheet, afterTrack),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Custom duration'),
              onTap: () => Navigator.pop(sheet, custom),
            ),
            if (controller.sleepTimerActive)
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Turn off sleep timer'),
                onTap: () => Navigator.pop(sheet, Duration.zero),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == Duration.zero) {
    controller.cancelSleepTimer();
  } else if (choice == afterTrack) {
    controller.sleepAfterCurrentTrack();
  } else if (choice == custom) {
    final text = await askForText(
      context,
      title: 'Custom sleep timer',
      label: 'Minutes (1 to 720)',
      action: 'Start',
      maxLength: 3,
    );
    final minutes = int.tryParse(text?.trim() ?? '');
    if (minutes == null || minutes < 1 || minutes > 720) {
      if (text != null && context.mounted) {
        showAudioMessage(context, 'Enter a number of minutes from 1 to 720.');
      }
      return;
    }
    controller.setSleepTimer(Duration(minutes: minutes));
  } else {
    controller.setSleepTimer(choice);
  }
}

// Bookmarks ------------------------------------------------------------------

Future<void> showBookmarksSheet(
  BuildContext context,
  AudioTrack track,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.store,
      builder: (sheet, _) {
        final marks = audio.store.bookmarks(track.reference);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    'Bookmarks',
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                  subtitle: Text(track.title, maxLines: 1),
                ),
                if (canFavorite(track))
                  ListTile(
                    leading: const Icon(Icons.bookmark_add_outlined),
                    title: Text(
                      'Add bookmark at ${durationLabel(audio.controller.state.position)}',
                    ),
                    onTap: () => runAudioAction(
                      sheet,
                      () => audio.store.addBookmark(
                        track.reference,
                        Bookmark(audio.controller.state.position),
                      ),
                    ),
                  )
                else
                  const ListTile(
                    title: Text(
                      'Bookmarks are available for files in your library.',
                    ),
                  ),
                if (marks.isEmpty && canFavorite(track))
                  const ListTile(title: Text('No bookmarks yet.')),
                for (final (index, mark) in marks.indexed)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(durationLabel(mark.position)),
                    subtitle: mark.label.isEmpty ? null : Text(mark.label),
                    onTap: () {
                      Navigator.pop(sheet);
                      unawaited(audio.controller.seek(mark.position));
                    },
                    trailing: IconButton(
                      tooltip: 'Remove bookmark',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => runAudioAction(
                        sheet,
                        () =>
                            audio.store.removeBookmark(track.reference, index),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Track information ----------------------------------------------------------

/// Shows the facts PORTA knows about [track]. Missing values are omitted
/// rather than invented.
Future<void> showTrackInfo(BuildContext context, AudioTrack track) {
  final audio = AudioScope.of(context);
  final resolved = audio.loadedLibrary?.resolve(track) ?? track;
  final controller = audio.controller;
  final current = controller.track?.reference == track.reference;
  final state = controller.state;
  final params = state.audioParams;
  final tags = resolved.tags;
  final location = resolved.reference.scheme == 'file'
      ? resolved.reference.toFilePath()
      : null;
  final facts = <(String, String)>[
    ('Title', resolved.title),
    ('Filename', resolved.filename),
    if (tags.artist case final value?) ('Artist', value),
    if (tags.album case final value?) ('Album', value),
    if (tags.albumArtist case final value?) ('Album artist', value),
    if (tags.composer case final value?) ('Composer', value),
    if (tags.genre case final value?) ('Genre', value),
    if (tags.year case final value?) ('Year', '$value'),
    if (tags.track case final value?) ('Track number', '$value'),
    if (tags.disc case final value?) ('Disc number', '$value'),
    if (resolved.duration ?? (current ? state.duration : null) case final value?
        when value > Duration.zero)
      ('Duration', durationLabel(value)),
    if (resolved.format case final value?) ('Format', value),
    if (current)
      if (state.track.audio.codec case final codec? when codec.isNotEmpty)
        ('Codec', codec),
    if (current)
      if (state.audioBitrate case final bitrate?
          when bitrate.isFinite && bitrate > 0)
        ('Bitrate', '${(bitrate / 1000).round()} kb/s'),
    if (current)
      if (params.sampleRate case final rate?) ('Sample rate', '$rate Hz'),
    if (current)
      if (params.channelCount case final channels?)
        (
          'Channels',
          channels == 1
              ? 'Mono'
              : channels == 2
              ? 'Stereo'
              : '$channels',
        ),
    ('File size', resolved.details.sizeLabel),
    if (resolved.volume case final value?) ('Storage', value),
    if (location != null) ('Location', location),
    if (resolved.modified case final value?) ('Modified', dateLabel(value)),
  ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              'File information',
              style: Theme.of(sheet).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final (label, value) in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Semantics(
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 120,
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
            if (!current)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Codec, bitrate and sample rate appear while this track plays.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy information'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: [
                          for (final (label, value) in facts) '$label: $value',
                        ].join('\n'),
                      ),
                    );
                    if (sheet.mounted) showAudioMessage(sheet, 'Copied.');
                  },
                ),
                if (canFavorite(track))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Add to playlist'),
                    onPressed: () {
                      Navigator.pop(sheet);
                      addToPlaylist(context, [track]);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
