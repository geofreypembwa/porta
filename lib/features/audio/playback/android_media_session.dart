import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:path_provider/path_provider.dart';

import '../../media/playback_session.dart';
import '../domain/audio_track.dart';
import '../../media/play_queue.dart' show QueueRepeat;
import 'audio_controller.dart';

/// Starts Android's foreground media service and connects it to
/// [controller]. Returns null on other platforms or when the service cannot
/// start, in which case playback continues while PORTA is in the foreground.
Future<PortaMediaSession?> startAndroidMediaSession(
  AudioController controller, {
  Future<Uint8List?> Function(AudioTrack track)? artwork,
}) async {
  if (!Platform.isAndroid) return null;
  try {
    return await AudioService.init(
      builder: () => PortaMediaSession(controller, artwork: artwork),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.brisk.porta.playback',
        androidNotificationChannelName: 'PORTA playback',
        androidStopForegroundOnPause: false,
      ),
    );
  } on Exception {
    return null;
  }
}

/// Publishes the [AudioController] to the Android notification, lock screen,
/// headset and Bluetooth controls, and routes their commands back to it.
///
/// This class holds no playback state of its own.
class PortaMediaSession extends BaseAudioHandler with SeekHandler {
  PortaMediaSession(this._controller, {this._artwork}) {
    _controller.addListener(_publish);
    _publish();
  }

  final AudioController _controller;
  final Future<Uint8List?> Function(AudioTrack track)? _artwork;
  int? _publishedEntry;
  String? _publishedQueue;
  Uri? _artUri;
  int _artVersion = 0;

  void _publish() {
    final controller = _controller;
    final entry = controller.queue.current;
    final state = controller.state;
    final status = controller.status;
    if (entry == null) {
      if (_publishedEntry != null || mediaItem.value != null) {
        _publishedEntry = null;
        _publishedQueue = null;
        mediaItem.add(null);
        queue.add(const []);
      }
      playbackState.add(PlaybackState());
      return;
    }
    if (_publishedEntry != entry.id) {
      _publishedEntry = entry.id;
      _artUri = null;
      unawaited(_loadArtwork(entry.track, entry.id));
    }
    final item = MediaItem(
      id: '${entry.id}',
      title: controller.title,
      artist: controller.artist,
      album: entry.track.tags.album,
      duration: state.duration > Duration.zero ? state.duration : null,
      artUri: _artUri,
    );
    if (mediaItem.value != item) mediaItem.add(item);
    _publishQueue();
    final ready = status == PlaybackStatus.ready;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (state.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: {
          if (ready && state.duration > Duration.zero) MediaAction.seek,
          MediaAction.skipToQueueItem,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (status) {
          PlaybackStatus.ready when state.buffering =>
            AudioProcessingState.buffering,
          PlaybackStatus.ready => AudioProcessingState.ready,
          PlaybackStatus.ended => AudioProcessingState.completed,
          PlaybackStatus.failed => AudioProcessingState.error,
          PlaybackStatus.loading || null => AudioProcessingState.loading,
        },
        playing: state.playing,
        updatePosition: state.position,
        bufferedPosition: state.buffer,
        speed: state.playing ? controller.rate : 0,
        queueIndex: controller.queue.index,
        repeatMode: switch (controller.repeat) {
          QueueRepeat.off => AudioServiceRepeatMode.none,
          QueueRepeat.all => AudioServiceRepeatMode.all,
          QueueRepeat.one => AudioServiceRepeatMode.one,
        },
        shuffleMode: controller.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  /// Publishes the queue when its entries change. Large queues are limited
  /// to the entries around the current one.
  void _publishQueue() {
    final entries = _controller.queue.entries;
    final key = '${entries.length}:${entries.map((e) => e.id).join(',')}';
    if (key == _publishedQueue) return;
    _publishedQueue = key;
    queue.add([
      for (final entry in entries.take(500))
        MediaItem(
          id: '${entry.id}',
          title: entry.track.title,
          artist: entry.track.artist,
          album: entry.track.tags.album,
          duration: entry.track.duration,
        ),
    ]);
  }

  /// Writes the cover to a private cache file, because the media session
  /// loads artwork from a URI. Only the current cover is kept.
  Future<void> _loadArtwork(AudioTrack track, int entry) async {
    final load = _artwork;
    if (load == null) return;
    try {
      final bytes = await load(track);
      if (bytes == null || _publishedEntry != entry) return;
      final directory = await getTemporaryDirectory();
      final version = ++_artVersion;
      final file = File('${directory.path}/porta-now-playing-${version % 2}');
      await file.writeAsBytes(bytes, flush: true);
      if (_publishedEntry != entry || version != _artVersion) return;
      _artUri = file.uri;
      _publish();
    } on Exception {
      // The notification keeps its default icon.
    }
  }

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seek(Duration position) => _controller.seek(position);

  @override
  Future<void> skipToNext() => _controller.next();

  @override
  Future<void> skipToPrevious() => _controller.previous();

  @override
  Future<void> fastForward() =>
      _controller.seekBy(_controller.store.skipForward);

  @override
  Future<void> rewind() => _controller.seekBy(-_controller.store.skipBack);

  @override
  Future<void> skipToQueueItem(int index) => _controller.jumpTo(index);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _controller.setRepeat(switch (repeatMode) {
      AudioServiceRepeatMode.none => QueueRepeat.off,
      AudioServiceRepeatMode.one => QueueRepeat.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => QueueRepeat.all,
    });
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) =>
      _controller.setShuffle(shuffleMode != AudioServiceShuffleMode.none);

  @override
  Future<void> setSpeed(double speed) => _controller.setRate(speed);

  @override
  Future<void> stop() async {
    await _controller.stop();
    await super.stop();
  }

  /// PORTA was removed from recents. A paused session ends with the task;
  /// audio that is playing continues in the foreground media service.
  @override
  Future<void> onTaskRemoved() async {
    if (!_controller.playing) await stop();
  }
}
