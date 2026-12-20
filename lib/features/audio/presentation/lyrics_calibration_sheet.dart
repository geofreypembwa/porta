import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import 'lyrics_view.dart';

/// Lines up a song's lyrics with its audio from two moments the listener
/// hears: tap the line being sung near the start, then skip ahead and tap the
/// line being sung later. The two points give a shift and, when the file was
/// timed against a slightly faster or slower recording, the stretch that fixes
/// the drift too. Nothing is saved until the result is applied.
Future<void> showLyricsCalibration(
  BuildContext context, {
  required AudioTrack track,
  required Lyrics lyrics,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => _Calibration(track: track, lyrics: lyrics),
  );
}

/// A line heard at a moment: its time in the file, and where the audio was.
typedef _Point = ({Duration lyric, Duration audio, String text});

class _Calibration extends StatefulWidget {
  const _Calibration({required this.track, required this.lyrics});

  final AudioTrack track;
  final Lyrics lyrics;

  @override
  State<_Calibration> createState() => _CalibrationState();
}

class _CalibrationState extends State<_Calibration> {
  _Point? _first;
  LyricsTiming? _result;
  String? _problem;

  void _tapped(AudioServices audio, LyricLine line) {
    final controller = audio.controller;
    final time = line.time;
    if (time == null || controller.track != widget.track) return;
    final point = (
      lyric: time,
      audio: controller.state.position,
      text: line.text,
    );
    setState(() {
      _problem = null;
      if (_first == null) {
        _first = point;
        return;
      }
      final timing = LyricsTiming.fromPoints(
        lyricA: _first!.lyric,
        audioA: _first!.audio,
        lyricB: point.lyric,
        audioB: point.audio,
      );
      if (timing == null) {
        _problem =
            'Those two moments are too close together, in the wrong order, or '
            'do not fit one recording. Tap a line at least 20 seconds after '
            'the first, while it is being sung.';
        return;
      }
      _result = timing;
    });
  }

  void _startOver() => setState(() {
    _first = null;
    _result = null;
    _problem = null;
  });

  Future<void> _apply(AudioServices audio) async {
    final timing = _result;
    if (timing == null) return;
    final saved = await runAudioAction(
      context,
      () => audio.store.setLyricsTiming(widget.track.reference, timing),
      success: 'Lyrics timing calibrated.',
    );
    if (saved && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    final colors = Theme.of(context).colorScheme;
    final lines = [
      for (final line in widget.lyrics.lines)
        if (line.time != null && line.text.trim().isNotEmpty) line,
    ];
    final result = _result;

    final String step;
    if (result != null) {
      step = 'Done. Check the result, then apply it.';
    } else if (_first == null) {
      step =
          '1 of 2. Listen, and tap the line being sung, a little after the '
          'song starts.';
    } else {
      step =
          '2 of 2. Skip ahead to the second half of the song, and tap the '
          'line being sung.';
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final playingThis = controller.track == widget.track;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Calibrate timing',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        playingThis
                            ? step
                            : 'Play this song first, then come back.',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                      if (_problem case final problem?) ...[
                        const SizedBox(height: 6),
                        Text(problem, style: TextStyle(color: colors.error)),
                      ],
                    ],
                  ),
                ),
                if (result != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                    child: _Result(result: result),
                  )
                else ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: controller.playing ? 'Pause' : 'Play',
                          onPressed: controller.togglePlay,
                          icon: Icon(
                            controller.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Back 10 seconds',
                          onPressed: () =>
                              controller.seekBy(const Duration(seconds: -10)),
                          icon: const Icon(Icons.replay_10_rounded),
                        ),
                        IconButton(
                          tooltip: 'Forward 30 seconds',
                          onPressed: () =>
                              controller.seekBy(const Duration(seconds: 30)),
                          icon: const Icon(Icons.forward_30_rounded),
                        ),
                        const Spacer(),
                        Text(
                          durationLabel(controller.state.position),
                          style: const TextStyle(
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
                  if (_first case final first?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                      child: Text(
                        'First: “${first.text}” at '
                        '${durationLabel(first.audio)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.primary),
                      ),
                    ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      itemCount: lines.length,
                      itemBuilder: (context, i) => ListTile(
                        dense: true,
                        enabled: playingThis,
                        title: Text(lines[i].text),
                        onTap: () => _tapped(audio, lines[i]),
                      ),
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (result != null)
                        FilledButton(
                          onPressed: () => unawaited(_apply(audio)),
                          child: const Text('Apply'),
                        ),
                      if (_first != null)
                        OutlinedButton(
                          onPressed: _startOver,
                          child: const Text('Start over'),
                        ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.result});

  final LyricsTiming result;

  @override
  Widget build(BuildContext context) {
    final shift = result.offset;
    final stretch = (result.rate - 1) * 100;
    final shiftText = shift.inMilliseconds == 0
        ? 'on time at the start'
        : lyricsOffsetLabel(shift);
    final stretchText = stretch.abs() < 0.05
        ? 'no drift'
        : '${stretch > 0 ? 'stretched' : 'shrunk'} by '
              '${stretch.abs().toStringAsFixed(2)}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Lines appear $shiftText.'),
        const SizedBox(height: 4),
        Text('Over the song: $stretchText.'),
      ],
    );
  }
}
