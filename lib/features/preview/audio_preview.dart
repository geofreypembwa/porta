import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/audio_services.dart';
import '../audio/domain/audio_track.dart';
import '../audio/presentation/audio_common.dart';
import '../files/system_file_picker.dart';
import '../media/media_coordinator.dart';
import '../media/media_format.dart';
import '../media/playback_session.dart';
import 'preview.dart';

/// Opens a file's content and makes a player for it; replaced in tests.
typedef PreviewPlayer = Future<TrackPlayer> Function(AudioTrack track);

Future<TrackPlayer> _playbackSession(AudioTrack track) async {
  final file = await reopenFile(track.reference, track.details);
  if (file == null) throw const PreviewUnavailable('This song is not there.');
  return PlaybackSession(file);
}

/// A song as the card shows it: cover, title and artist, silent until play.
PreviewEntry audioPreviewEntry(
  AudioTrack track, {
  required AudioServices audio,
  required VoidCallback open,
  VoidCallback? select,
  VoidCallback? menu,
  PreviewPlayer player = _playbackSession,
}) => PreviewEntry(
  name: track.title,
  icon: Icons.music_note_outlined,
  bytes: track.details.byteLength,
  modified: track.modified,
  source: () => AudioPreview(track, audio.controller.coordinator, player),
  open: open,
  select: select,
  menu: menu,
);

/// Plays on a player of its own, so the queue, the place in it and the play
/// counts stay as they were. What was playing pauses, and carries on when the
/// card lets go.
class AudioPreview extends PreviewSource {
  AudioPreview(this.track, this.coordinator, this._make);

  final AudioTrack track;
  final MediaCoordinator? coordinator;
  final PreviewPlayer _make;
  Future<TrackPlayer?>? _opening;
  TrackPlayer? _player;
  bool _disposed = false;

  /// Told when the player is ready, so the card's part can listen to it.
  final ready = ValueNotifier<TrackPlayer?>(null);

  /// Set when the song cannot be played.
  final failed = ValueNotifier(false);

  Future<TrackPlayer?> _open() async {
    final TrackPlayer player;
    try {
      player = await _make(track);
    } on Object {
      return _fail();
    }
    try {
      await player.open();
      await _loaded(player);
    } on Object {
      player.dispose();
      return _fail();
    }
    if (_disposed) {
      player.dispose();
      return null;
    }
    if (player.status != PlaybackStatus.ready) {
      player.dispose();
      return _fail();
    }
    // Registered, so that music or a video started from anywhere, the
    // notification included, pauses it.
    coordinator?.register(
      MediaKind.preview,
      isPlaying: () => _player?.state.playing ?? false,
      pause: () async => _player?.pause(),
      resume: () async {},
    );
    return ready.value = _player = player;
  }

  TrackPlayer? _fail() {
    if (!_disposed) failed.value = true;
    return null;
  }

  /// A player refuses to play until its file has loaded.
  static Future<void> _loaded(TrackPlayer player) async {
    if (player.status != PlaybackStatus.loading) return;
    final done = Completer<void>();
    void look() {
      if (player.status != PlaybackStatus.loading && !done.isCompleted) {
        done.complete();
      }
    }

    player.addListener(look);
    try {
      await done.future.timeout(const Duration(seconds: 20));
    } finally {
      player.removeListener(look);
    }
  }

  /// Silence when PORTA leaves the screen.
  void hide() {
    _hides++;
    unawaited(_player?.pause());
  }

  /// How often PORTA has left the screen: a play asked for before is dropped.
  int _hides = 0;

  Future<void> toggle() async {
    final hides = _hides;
    final player = await (_opening ??= _open());
    if (player == null || _disposed || hides != _hides) return;
    if (player.state.playing) {
      await player.pause();
      return;
    }
    await coordinator?.claim(MediaKind.preview);
    if (!_disposed && hides == _hides) await player.play();
  }

  Future<void> seek(Duration place) async {
    final player = await (_opening ??= _open());
    if (!_disposed) await player?.seek(place);
  }

  @override
  void nudge(int by) {
    final at = _player?.state.position ?? Duration.zero;
    unawaited(seek(at + Duration(seconds: 10 * by)));
  }

  @override
  Widget build(BuildContext context, int step) => _Song(this);

  @override
  void dispose() {
    _disposed = true;
    final player = _player;
    _player = null;
    player?.dispose();
  }

  /// What was paused carries on when the card closes, not between its songs.
  @override
  void closed() {
    // Releasing first gives back what was paused; then it is forgotten.
    unawaited(coordinator?.release(MediaKind.preview));
    coordinator?.unregister(MediaKind.preview);
  }
}

class _Song extends StatefulWidget {
  const _Song(this.source);

  final AudioPreview source;

  @override
  State<_Song> createState() => _SongState();
}

class _SongState extends State<_Song> {
  late final _lifecycle = AppLifecycleListener(
    onHide: () => widget.source.hide(),
  );

  AudioPreview get source => widget.source;

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = source.track;
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: bounds.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(height: 12),
              AudioArtwork(
                track: track,
                size: (bounds.maxHeight - 190).clamp(64, 260),
                radius: 16,
                decodeScale: 2,
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  '${track.title}\n${track.artist}',
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              ValueListenableBuilder(
                valueListenable: source.ready,
                builder: (context, player, _) => player == null
                    ? _line(context, null)
                    : ListenableBuilder(
                        listenable: player,
                        builder: (context, _) => _line(context, player),
                      ),
              ),
              ValueListenableBuilder(
                valueListenable: source.failed,
                builder: (context, failed, _) => failed
                    ? const Text('This song could not be played.')
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(BuildContext context, TrackPlayer? player) {
    final length = player?.state.duration ?? Duration.zero;
    final total = length > Duration.zero
        ? length
        : source.track.duration ?? Duration.zero;
    final at = player?.state.position ?? Duration.zero;
    final playing = player?.state.playing ?? false;
    final most = total.inMilliseconds.toDouble();
    return Column(
      children: [
        Slider(
          max: most > 0 ? most : 1,
          value: at.inMilliseconds.toDouble().clamp(0, most > 0 ? most : 1),
          semanticFormatterCallback: (value) =>
              playbackTime(Duration(milliseconds: value.round())),
          onChanged: most > 0
              ? (value) => unawaited(
                  source.seek(Duration(milliseconds: value.round())),
                )
              : null,
        ),
        Text(
          '${playbackTime(at)} / ${playbackTime(total)}',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        IconButton.filledTonal(
          tooltip: playing ? 'Pause' : 'Play',
          iconSize: 32,
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          onPressed: () => unawaited(source.toggle()),
        ),
      ],
    );
  }
}
