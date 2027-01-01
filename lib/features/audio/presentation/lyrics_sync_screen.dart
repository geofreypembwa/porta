import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/keep_awake.dart';
import '../../../shared/messages.dart';
import '../../../shared/porta_page_route.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';

/// Opens the screen that times [lyrics] by tapping. Gives the timed lyrics
/// once they are saved in PORTA, or null.
Future<Lyrics?> openLyricsSync(
  BuildContext context,
  AudioTrack track,
  Lyrics lyrics,
) => Navigator.of(context).push<Lyrics>(
  PortaPageRoute(
    builder: (_) => LyricsSyncScreen(track: track, lyrics: lyrics),
  ),
);

/// Plays the song while the listener taps as each line begins, then lets them
/// check and correct the times before saving. Nothing is kept until Save, and
/// the audio file is not touched.
class LyricsSyncScreen extends StatefulWidget {
  const LyricsSyncScreen({
    super.key,
    required this.track,
    required this.lyrics,
  });

  final AudioTrack track;
  final Lyrics lyrics;

  @override
  State<LyricsSyncScreen> createState() => _LyricsSyncScreenState();
}

class _LyricsSyncScreenState extends State<LyricsSyncScreen> {
  late final _lines = [
    for (final line in widget.lyrics.lines)
      if (line.text.trim().isNotEmpty) line.text.trim(),
  ];

  /// When each line so far begins.
  final _times = <Duration>[];
  var _started = false;
  var _saved = false;

  bool get _review => _times.length == _lines.length;

  static String _label(Duration time) {
    final tenths = time.inMilliseconds ~/ 100;
    return '${tenths ~/ 600}:${'${tenths ~/ 10 % 60}'.padLeft(2, '0')}.'
        '${tenths % 10}';
  }

  Future<void> _playSong() async {
    final controller = AudioScope.of(context).controller;
    if (controller.track == widget.track) {
      await controller.seek(Duration.zero);
      await controller.play();
    } else {
      await controller.playTracks([widget.track]);
    }
  }

  void _start() {
    setState(() {
      _started = true;
      _times.clear();
    });
    unawaited(_playSong());
  }

  void _tap() {
    final controller = AudioScope.of(context).controller;
    if (controller.track != widget.track || _review) return;
    final position = controller.state.position;
    if (_times.isNotEmpty && position <= _times.last) {
      showMessage(context, 'That is before the last line. Use Undo first.');
      return;
    }
    setState(() => _times.add(position));
  }

  /// Goes back, forgetting the times that are now ahead of the song.
  Future<void> _back() async {
    final controller = AudioScope.of(context).controller;
    var target = controller.state.position - const Duration(seconds: 5);
    if (target < Duration.zero) target = Duration.zero;
    setState(() => _times.removeWhere((time) => time > target));
    await controller.seek(target);
  }

  Future<void> _playFrom(Duration time) async {
    final controller = AudioScope.of(context).controller;
    if (controller.track != widget.track) {
      await controller.playTracks([widget.track]);
    }
    await controller.seek(time);
    await controller.play();
  }

  void _nudge(int index, int milliseconds) {
    // Never past the line before or after: the order is the words'.
    const step = Duration(milliseconds: 1);
    var time = _times[index] + Duration(milliseconds: milliseconds);
    final least = index == 0 ? Duration.zero : _times[index - 1] + step;
    if (time < least) time = least;
    if (index + 1 < _times.length && time > _times[index + 1] - step) {
      time = _times[index + 1] - step;
    }
    setState(() => _times[index] = time);
    unawaited(_playFrom(time));
  }

  void _redoFrom(int index) {
    var from = _times[index] - const Duration(seconds: 3);
    if (from < Duration.zero) from = Duration.zero;
    setState(() => _times.removeRange(index, _times.length));
    unawaited(_playFrom(from));
  }

  Future<void> _save() async {
    final store = AudioScope.of(context).store;
    final text = formatLrc(
      Lyrics([
        for (var i = 0; i < _lines.length; i++) LyricLine(_lines[i], _times[i]),
      ], synced: true),
    );
    final saved = await runAudioAction(context, () async {
      await store.setAddedLyrics(
        widget.track.reference,
        text,
        sourceName: 'Synced in PORTA',
      );
      // The times are the song's own, so nothing is to be shifted.
      await store.setLyricsTiming(widget.track.reference, LyricsTiming.none);
    }, success: 'Saved the timed lyrics in PORTA.');
    if (!saved || !mounted) return;
    setState(() => _saved = true);
    Navigator.of(context).pop(parseLyrics(text));
  }

  Future<void> _confirmLeave() async {
    final leave = await confirmAudioAction(
      context,
      title: 'Discard the times?',
      message: 'They have not been saved.',
      confirm: 'Discard',
    );
    if (!leave || !mounted) return;
    setState(() => _times.clear());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = AudioScope.of(context).controller;
    return PopScope(
      canPop: _times.isEmpty || _saved,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_confirmLeave());
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Sync these lyrics')),
        body: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => KeepAwake(
              enabled: _started && controller.playing,
              child: !_started
                  ? _intro()
                  : _review
                  ? _check(context)
                  : _tapping(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Text(
            '${widget.track.title} will play from the start. Tap when each of '
            'the ${_lines.length} lines begins. You can correct the times '
            'before saving.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start'),
            onPressed: _start,
          ),
        ],
      ),
    ),
  );

  Widget _tapping(BuildContext context) {
    final controller = AudioScope.of(context).controller;
    final theme = Theme.of(context);
    final here = controller.track == widget.track;
    final next = _times.length;
    final faint = theme.textTheme.titleMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  if (next > 0) Text(_lines[next - 1], style: faint),
                  const SizedBox(height: 16),
                  Text(
                    _lines[next],
                    key: const Key('sync-next-line'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  if (next + 1 < _lines.length)
                    Text(_lines[next + 1], style: faint),
                ],
              ),
            ),
          ),
        ),
        Text(
          'Line ${next + 1} of ${_lines.length}'
          '${here ? ' · ${_label(controller.state.position)}' : ''}',
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            height: 88,
            child: here
                ? FilledButton(
                    key: const Key('sync-tap'),
                    onPressed: _tap,
                    child: const Text('Tap as this line begins'),
                  )
                : FilledButton.tonal(
                    onPressed: () => unawaited(_playSong()),
                    child: const Text('Play this song again'),
                  ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              tooltip: 'Undo the last tap',
              icon: const Icon(Icons.undo),
              onPressed: _times.isEmpty
                  ? null
                  : () => setState(_times.removeLast),
            ),
            IconButton(
              tooltip: 'Back 5 seconds',
              icon: const Icon(Icons.replay_5),
              onPressed: here ? () => unawaited(_back()) : null,
            ),
            IconButton(
              tooltip: controller.playing ? 'Pause' : 'Play',
              icon: Icon(controller.playing ? Icons.pause : Icons.play_arrow),
              onPressed: here ? () => unawaited(controller.togglePlay()) : null,
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _check(BuildContext context) {
    final controller = AudioScope.of(context).controller;
    final theme = Theme.of(context);
    final position = controller.track == widget.track
        ? controller.state.position
        : null;
    final current = position == null
        ? -1
        : _times.lastIndexWhere((time) => time <= position);
    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text('Check the times. Tap a line to hear it.'),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _lines.length,
            itemBuilder: (context, index) => ListTile(
              selected: index == current,
              contentPadding: const EdgeInsets.only(left: 16, right: 4),
              title: Text(_lines[index]),
              subtitle: Text(
                _label(_times[index]),
                style: theme.textTheme.bodySmall,
              ),
              onTap: () => unawaited(_playFrom(_times[index])),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Earlier by 0.2 seconds',
                    icon: const Icon(Icons.remove),
                    onPressed: () => _nudge(index, -200),
                  ),
                  IconButton(
                    tooltip: 'Later by 0.2 seconds',
                    icon: const Icon(Icons.add),
                    onPressed: () => _nudge(index, 200),
                  ),
                  IconButton(
                    tooltip: 'Tap again from this line',
                    icon: const Icon(Icons.restart_alt),
                    onPressed: () => _redoFrom(index),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => unawaited(_save()),
              child: const Text('Save'),
            ),
          ),
        ),
      ],
    );
  }
}
