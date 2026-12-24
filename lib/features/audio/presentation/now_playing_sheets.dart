import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoTheme,
        CupertinoThemeData,
        CupertinoTextThemeData,
        CupertinoTimerPicker,
        CupertinoTimerPickerMode;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import '../../../shared/messages.dart';
import '../../../shared/file_labels.dart';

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
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.9,
        ),
        child: _SleepTimerBody(controller: controller),
      ),
    ),
  );
}

/// Hour, minute and second wheels in the app's colours.
class HmsWheel extends StatelessWidget {
  const HmsWheel({
    super.key,
    required this.onChanged,
    this.initial = Duration.zero,
  });

  final ValueChanged<Duration> onChanged;
  final Duration initial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 168,
      child: CupertinoTheme(
        data: CupertinoThemeData(
          brightness: theme.brightness,
          textTheme: CupertinoTextThemeData(
            pickerTextStyle: TextStyle(
              fontSize: 20,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
        child: CupertinoTimerPicker(
          mode: CupertinoTimerPickerMode.hms,
          initialTimerDuration: initial,
          backgroundColor: Colors.transparent,
          onTimerDurationChanged: onChanged,
        ),
      ),
    );
  }
}

/// The longest sleep timer: twelve hours.
const maxSleepTimer = Duration(hours: 12);

class _SleepTimerBody extends StatefulWidget {
  const _SleepTimerBody({required this.controller});

  final AudioController controller;

  @override
  State<_SleepTimerBody> createState() => _SleepTimerBodyState();
}

class _SleepTimerBodyState extends State<_SleepTimerBody> {
  Duration _picked = Duration.zero;

  void _start(Duration duration) {
    final clamped = duration > maxSleepTimer ? maxSleepTimer : duration;
    widget.controller.setSleepTimer(clamped);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = widget.controller.sleepTimerActive;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      children: [
        Text('Stop music after', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Playback pauses when the timer ends.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        HmsWheel(
          key: const ValueKey('sleep-picker'),
          onChanged: (value) => setState(() => _picked = value),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final minutes in const [15, 30, 45, 60])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: OutlinedButton(
                    key: ValueKey('sleep-$minutes'),
                    onPressed: () => _start(Duration(minutes: minutes)),
                    child: Text('$minutes min'),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('sleep-after-track'),
          icon: const Icon(Icons.music_note_outlined),
          label: const Text('Stop when the current song ends'),
          onPressed: () {
            widget.controller.sleepAfterCurrentTrack();
            Navigator.pop(context);
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextButton(
                key: const ValueKey('sleep-cancel'),
                onPressed: () {
                  if (active) widget.controller.cancelSleepTimer();
                  Navigator.pop(context);
                },
                child: Text(active ? 'Turn off timer' : 'Cancel'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                key: const ValueKey('sleep-start'),
                onPressed: _picked > Duration.zero
                    ? () => _start(_picked)
                    : null,
                child: const Text('Start'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// Jump to time and A–B repeat -------------------------------------------------

/// Asks for a time in the current track and seeks there.
Future<void> showJumpToTimeSheet(BuildContext context) async {
  final controller = AudioScope.of(context).controller;
  final length = controller.state.duration;
  var picked = Duration(seconds: controller.state.position.inSeconds);
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: StatefulBuilder(
        builder: (sheet, setState) {
          final theme = Theme.of(sheet);
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            children: [
              Text('Jump to time', style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                length > Duration.zero
                    ? 'This track is ${durationLabel(length)} long.'
                    : 'The length of this track is not known yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              HmsWheel(
                key: const ValueKey('jump-picker'),
                initial: picked,
                onChanged: (value) => picked = value,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('jump-go'),
                      onPressed: length > Duration.zero
                          ? () {
                              final target = picked > length ? length : picked;
                              unawaited(controller.seek(target));
                              Navigator.pop(sheet);
                            }
                          : null,
                      child: const Text('Jump'),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// Sets the start and end of a section to repeat, or clears it.
Future<void> showLoopSheet(BuildContext context) async {
  final controller = AudioScope.of(context).controller;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ListenableBuilder(
        listenable: controller,
        builder: (sheet, _) {
          final a = controller.loopA;
          final b = controller.loopB;
          final now = durationLabel(controller.state.position);
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              ListTile(
                title: Text(
                  'A–B repeat',
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
                subtitle: Text(
                  a == null
                      ? 'Play to where the section starts, then set A. Later, set B where it ends.'
                      : b == null
                      ? 'Repeating from ${durationLabel(a)}. Set B where the section ends.'
                      : 'Repeating ${durationLabel(a)} to ${durationLabel(b)}.',
                ),
              ),
              ListTile(
                key: const ValueKey('loop-a'),
                leading: const Icon(Icons.flag_outlined),
                title: Text('Set start (A) at $now'),
                trailing: a == null ? null : Text(durationLabel(a)),
                onTap: () async {
                  await controller.setLoopA();
                  if (sheet.mounted) Navigator.pop(sheet);
                },
              ),
              ListTile(
                key: const ValueKey('loop-b'),
                leading: const Icon(Icons.flag),
                enabled: a != null,
                title: Text('Set end (B) at $now'),
                trailing: b == null ? null : Text(durationLabel(b)),
                onTap: () async {
                  final ok = await controller.setLoopB();
                  if (!sheet.mounted) return;
                  if (ok) {
                    Navigator.pop(sheet);
                  } else {
                    showMessage(sheet, 'The end must be after the start.');
                  }
                },
              ),
              if (a != null || b != null)
                ListTile(
                  key: const ValueKey('loop-clear'),
                  leading: const Icon(Icons.close),
                  title: const Text('Clear A–B repeat'),
                  onTap: () async {
                    await controller.clearLoop();
                    if (sheet.mounted) Navigator.pop(sheet);
                  },
                ),
            ],
          );
        },
      ),
    ),
  );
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
                    if (sheet.mounted) showMessage(sheet, 'Copied.');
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
