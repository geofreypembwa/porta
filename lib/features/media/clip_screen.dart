import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../viewers/viewer_chrome.dart';
import 'clip_player.dart';

/// Plays one voice recording or MIDI file, with nothing but play and a place
/// to drag. It stops when the screen or PORTA is left.
class ClipScreen extends StatefulWidget {
  const ClipScreen({
    super.key,
    required this.file,
    required this.kind,
    this.player,
  });

  final SelectedFile file;
  final ClipKind kind;

  /// For tests; Android's player otherwise.
  final ClipPlayer? player;

  @override
  State<ClipScreen> createState() => _ClipScreenState();
}

String _time(Duration value) =>
    '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

class _ClipScreenState extends State<ClipScreen> with WidgetsBindingObserver {
  late final ClipPlayer _player = widget.player ?? AndroidClipPlayer();
  DocumentPathLease? _lease;
  Timer? _timer;
  Duration? _length;
  Duration _position = Duration.zero;
  bool _playing = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final lease = await widget.file.openDocumentPath();
      _lease = lease;
      if (!mounted) return unawaited(_release());
      final length = await _player.open(lease.path);
      if (!mounted) return unawaited(_release());
      setState(() => _length = length);
      await _play();
    } on Exception {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _play() async {
    await _player.play();
    if (!mounted) return;
    setState(() => _playing = true);
    _timer?.cancel();
    _timer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => unawaited(_follow()),
    );
  }

  Future<void> _follow() async {
    final state = await _player.state();
    if (!mounted) return;
    if (!state.playing) _timer?.cancel();
    final length = _length!;
    // At the end it returns to the start, ready to be played again.
    final ended = !state.playing && state.position >= length * 0.98;
    if (ended) await _player.seek(Duration.zero);
    if (!mounted) return;
    setState(() {
      _playing = state.playing;
      _position = ended ? Duration.zero : state.position;
    });
  }

  Future<void> _pause() async {
    _timer?.cancel();
    await _player.pause();
    if (mounted) setState(() => _playing = false);
  }

  Future<void> _release() async {
    _timer?.cancel();
    await _player.close();
    await _lease?.release?.call();
    _lease = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _playing) unawaited(_pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final length = _length;
    final end = (length?.inMilliseconds ?? 0).toDouble();
    return Scaffold(
      appBar: ViewerAppBar(
        file: widget.file.details,
        format: widget.kind.label,
      ),
      body: SafeArea(
        child: _failed
            ? const ViewerStatus.error('This sound could not be played.')
            : length == null
            ? const ViewerStatus.loading('Opening…')
            : Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.kind == ClipKind.midi
                              ? Icons.piano
                              : Icons.mic,
                          size: 72,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          widget.file.details.name,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 16),
                        Slider(
                          max: end <= 0 ? 1 : end,
                          value: _position.inMilliseconds.toDouble().clamp(
                            0,
                            end <= 0 ? 1 : end,
                          ),
                          onChanged: end <= 0
                              ? null
                              : (value) {
                                  final to = Duration(
                                    milliseconds: value.round(),
                                  );
                                  setState(() => _position = to);
                                  unawaited(_player.seek(to));
                                },
                        ),
                        Text('${_time(_position)} / ${_time(length)}'),
                        const SizedBox(height: 16),
                        IconButton.filled(
                          iconSize: 40,
                          tooltip: _playing ? 'Pause' : 'Play',
                          onPressed: () =>
                              unawaited(_playing ? _pause() : _play()),
                          icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
