import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/domain/audio_track.dart';
import '../audio/playback/audio_controller.dart';
import '../video/domain/video_item.dart';
import '../video/playback/video_playback.dart';
import 'media_coordinator.dart';
import 'play_queue.dart' show QueueRepeat;
import 'playback_session.dart';

/// Starts Android's single foreground media service and connects it to
/// [controller] (and later an optional attached [VideoPlayback] via
/// [PortaMediaSession.attachVideo]). Returns null on other platforms or when
/// the service cannot start.
Future<PortaMediaSession?> startAndroidMediaSession(
  AudioController controller, {
  Future<Uint8List?> Function(AudioTrack track)? artwork,
  VideoPlayback? video,
  Future<String?> Function(VideoItem item)? videoArtwork,
  MediaCoordinator? coordinator,
}) async {
  if (!Platform.isAndroid) return null;
  try {
    return await AudioService.init(
      builder: () => PortaMediaSession(
        controller,
        artwork: artwork,
        video: video,
        onVideoArtwork: videoArtwork,
        coordinator: coordinator,
      ),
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

/// Decides which active player (`audio` or `video`) currently owns the shared
/// Android media notification, lock-screen metadata, and hardware media buttons.
MediaKind? resolveActiveMediaKind({
  required bool audioActive,
  required bool audioPlaying,
  required bool videoActive,
  required bool videoPlaying,
  MediaKind? preferredKind,
}) {
  if (!audioActive && !videoActive) return null;
  if (videoActive && !audioActive) return MediaKind.video;
  if (audioActive && !videoActive) return MediaKind.audio;
  if (videoPlaying && !audioPlaying) return MediaKind.video;
  if (audioPlaying && !videoPlaying) return MediaKind.audio;
  return preferredKind == MediaKind.video ? MediaKind.video : MediaKind.audio;
}

/// Publishes whichever PORTA media player is active ([AudioController] or
/// [VideoPlayback]) to the Android notification, lock screen, headset and
/// Bluetooth controls, and routes their commands back to it.
///
/// This class holds no playback state of its own.
class PortaMediaSession extends BaseAudioHandler with SeekHandler {
  PortaMediaSession(
    this._audio, {
    Future<Uint8List?> Function(AudioTrack track)? artwork,
    VideoPlayback? video,
    this.onVideoArtwork,
    MediaCoordinator? coordinator,
  }) : _audioArtwork = artwork,
       _video = video,
       _coordinator = coordinator ?? _audio.coordinator ?? video?.coordinator {
    _audio.addListener(_publish);
    _video?.addListener(_publish);
    _coordinator?.addListener(_publish);
    _publish();
  }

  /// Detaches listeners from controllers and coordinator. Primarily used by
  /// tests when tearing down handler instances.
  void detach() {
    _audio.removeListener(_publish);
    _video?.removeListener(_publish);
    _coordinator?.removeListener(_publish);
  }

  final AudioController _audio;
  final Future<Uint8List?> Function(AudioTrack track)? _audioArtwork;
  VideoPlayback? _video;
  Future<String?> Function(VideoItem item)? get _videoArtwork => onVideoArtwork;
  Future<String?> Function(VideoItem item)? onVideoArtwork;
  MediaCoordinator? _coordinator;

  /// All a notification or the lock screen says about a file from Haven.
  static const _privateTitle = 'Private playback';

  String? _publishedKey;
  String? _publishedQueue;
  Uri? _artUri;
  int _artVersion = 0;

  /// Connects [video] (and its thumbnail loader) to this single Android media
  /// handler after Audio initialized the service.
  void attachVideo(
    VideoPlayback video, {
    Future<String?> Function(VideoItem item)? artwork,
  }) {
    if (identical(_video, video)) {
      onVideoArtwork = artwork;
      _publish();
      return;
    }
    _video?.removeListener(_publish);
    _video = video;
    onVideoArtwork = artwork;
    _coordinator ??= video.coordinator;
    _video?.addListener(_publish);
    _publish();
  }

  MediaKind? get _activeKind => resolveActiveMediaKind(
    audioActive: _audio.active,
    audioPlaying: _audio.playing,
    videoActive: _video?.active ?? false,
    videoPlaying: _video?.playing ?? false,
    preferredKind: _coordinator?.activeKind,
  );

  void _publish() {
    final active = _activeKind;
    if (active == null) {
      if (_publishedKey != null || mediaItem.value != null) {
        _publishedKey = null;
        _publishedQueue = null;
        _artUri = null;
        mediaItem.add(null);
        queue.add(const []);
      }
      playbackState.add(PlaybackState());
      return;
    }
    if (active == MediaKind.video && _video != null) {
      _publishVideo(_video!);
    } else {
      _publishAudio();
    }
  }

  void _publishAudio() {
    final controller = _audio;
    final entry = controller.queue.current;
    if (entry == null) {
      playbackState.add(PlaybackState());
      return;
    }
    final state = controller.state;
    final status = controller.status;
    final key = 'audio:${entry.id}:${entry.track.reference}';
    if (_publishedKey != key) {
      _publishedKey = key;
      _artUri = null;
      if (!controller.private) {
        unawaited(_loadAudioArtwork(entry.track, key));
      }
    }
    final item = MediaItem(
      id: 'audio:${entry.id}',
      title: controller.private ? _privateTitle : controller.title,
      artist: controller.private ? null : controller.artist,
      album: controller.private ? null : entry.track.tags.album,
      duration: state.duration > Duration.zero ? state.duration : null,
      artUri: _artUri,
    );
    if (_mediaItemChanged(mediaItem.value, item)) mediaItem.add(item);
    _publishAudioQueue();
    _emitPlaybackState(
      status: status,
      playing: state.playing,
      buffering: state.buffering,
      position: state.position,
      buffer: state.buffer,
      duration: state.duration,
      rate: controller.rate,
      queueIndex: controller.queue.index,
      repeat: controller.repeat,
      shuffled: controller.shuffle,
    );
  }

  void _publishVideo(VideoPlayback video) {
    final entry = video.queue.current;
    if (entry == null) {
      playbackState.add(PlaybackState());
      return;
    }
    final state = video.state;
    final status = video.status;
    final key = 'video:${entry.id}:${entry.track.reference}';
    if (_publishedKey != key) {
      _publishedKey = key;
      _artUri = null;
      if (!video.private) unawaited(_loadVideoArtwork(entry.track, key));
    }
    final item = MediaItem(
      id: 'video:${entry.id}',
      title: video.private ? _privateTitle : video.title,
      artist: 'PORTA Video',
      album: 'Video',
      duration: state.duration > Duration.zero ? state.duration : null,
      artUri: _artUri,
    );
    if (_mediaItemChanged(mediaItem.value, item)) mediaItem.add(item);
    _publishVideoQueue(video);
    _emitPlaybackState(
      status: status,
      playing: state.playing,
      buffering: state.buffering,
      position: state.position,
      buffer: state.buffer,
      duration: state.duration,
      rate: video.rate,
      queueIndex: video.queue.index,
      repeat: video.queue.repeat,
      shuffled: video.queue.shuffled,
    );
  }

  // audio_service's MediaItem.== compares only `id`, so async artwork and
  // duration updates require field-level comparison.
  static bool _mediaItemChanged(MediaItem? current, MediaItem next) =>
      current == null ||
      current.id != next.id ||
      current.title != next.title ||
      current.artist != next.artist ||
      current.album != next.album ||
      current.duration != next.duration ||
      current.artUri != next.artUri;

  void _emitPlaybackState({
    required PlaybackStatus? status,
    required bool playing,
    required bool buffering,
    required Duration position,
    required Duration buffer,
    required Duration duration,
    required double rate,
    required int? queueIndex,
    required QueueRepeat repeat,
    required bool shuffled,
  }) {
    final ready = status == PlaybackStatus.ready;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: {
          if (ready && duration > Duration.zero) MediaAction.seek,
          MediaAction.skipToQueueItem,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (status) {
          PlaybackStatus.ready when buffering => AudioProcessingState.buffering,
          PlaybackStatus.ready => AudioProcessingState.ready,
          PlaybackStatus.ended => AudioProcessingState.completed,
          PlaybackStatus.failed => AudioProcessingState.error,
          PlaybackStatus.loading || null => AudioProcessingState.loading,
        },
        playing: playing,
        updatePosition: position,
        bufferedPosition: buffer,
        speed: playing ? rate : 0,
        queueIndex: queueIndex,
        repeatMode: switch (repeat) {
          QueueRepeat.off => AudioServiceRepeatMode.none,
          QueueRepeat.all => AudioServiceRepeatMode.all,
          QueueRepeat.one => AudioServiceRepeatMode.one,
        },
        shuffleMode: shuffled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  void _publishAudioQueue() {
    final entries = _audio.queue.entries;
    final key = 'audio:${entries.length}:${entries.map((e) => e.id).join(',')}';
    if (key == _publishedQueue) return;
    _publishedQueue = key;
    if (_audio.private) return queue.add(const []);
    queue.add([
      for (final entry in entries.take(500))
        MediaItem(
          id: 'audio:${entry.id}',
          title: entry.track.title,
          artist: entry.track.artist,
          album: entry.track.tags.album,
          duration: entry.track.duration,
        ),
    ]);
  }

  void _publishVideoQueue(VideoPlayback video) {
    final entries = video.queue.entries;
    final key = 'video:${entries.length}:${entries.map((e) => e.id).join(',')}';
    if (key == _publishedQueue) return;
    _publishedQueue = key;
    if (video.private) return queue.add(const []);
    queue.add([
      for (final entry in entries.take(500))
        MediaItem(
          id: 'video:${entry.id}',
          title: entry.track.title,
          artist: (entry.track.folder?.isNotEmpty ?? false)
              ? entry.track.folder!
              : 'PORTA Video',
          album: 'Video',
          duration: entry.track.duration,
        ),
    ]);
  }

  Future<void> _loadAudioArtwork(AudioTrack track, String key) async {
    final load = _audioArtwork;
    if (load == null) return;
    final version = ++_artVersion;
    try {
      final bytes = await load(track);
      if (bytes == null || _publishedKey != key || version != _artVersion) {
        return;
      }
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/porta-now-playing-${version % 2}');
      await file.writeAsBytes(bytes, flush: true);
      if (_publishedKey != key || version != _artVersion) return;
      _artUri = file.uri;
      _publish();
    } on Exception {
      // The notification keeps its default icon.
    }
  }

  Future<void> _loadVideoArtwork(VideoItem item, String key) async {
    final loadPath = _videoArtwork;
    if (loadPath == null) return;
    final version = ++_artVersion;
    try {
      final path = await loadPath(item);
      if (path == null || _publishedKey != key || version != _artVersion) {
        return;
      }
      _artUri = File(path).uri;
      _publish();
    } on Exception {
      // The notification keeps its default icon.
    }
  }

  @override
  Future<void> play() => _activeKind == MediaKind.video && _video != null
      ? _video!.play()
      : _audio.play();

  @override
  Future<void> pause() => _activeKind == MediaKind.video && _video != null
      ? _video!.pause()
      : _audio.pause();

  @override
  Future<void> seek(Duration position) =>
      _activeKind == MediaKind.video && _video != null
      ? _video!.seek(position)
      : _audio.seek(position);

  @override
  Future<void> skipToNext() => _activeKind == MediaKind.video && _video != null
      ? _video!.next()
      : _audio.next();

  @override
  Future<void> skipToPrevious() =>
      _activeKind == MediaKind.video && _video != null
      ? _video!.previous()
      : _audio.previous();

  @override
  Future<void> fastForward() => _activeKind == MediaKind.video && _video != null
      ? _video!.seekBy(Duration(seconds: _video!.store.settings.seekForward))
      : _audio.seekBy(_audio.store.skipForward);

  @override
  Future<void> rewind() => _activeKind == MediaKind.video && _video != null
      ? _video!.seekBy(Duration(seconds: -_video!.store.settings.seekBack))
      : _audio.seekBy(-_audio.store.skipBack);

  @override
  Future<void> skipToQueueItem(int index) =>
      _activeKind == MediaKind.video && _video != null
      ? _video!.jumpTo(index)
      : _audio.jumpTo(index);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final mapped = switch (repeatMode) {
      AudioServiceRepeatMode.none => QueueRepeat.off,
      AudioServiceRepeatMode.one => QueueRepeat.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => QueueRepeat.all,
    };
    if (_activeKind == MediaKind.video && _video != null) {
      _video!.setRepeat(mapped);
    } else {
      _audio.setRepeat(mapped);
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) {
    final enabled = shuffleMode != AudioServiceShuffleMode.none;
    if (_activeKind == MediaKind.video && _video != null) {
      _video!.setShuffle(enabled);
      return Future.value();
    }
    return _audio.setShuffle(enabled);
  }

  @override
  Future<void> setSpeed(double speed) =>
      _activeKind == MediaKind.video && _video != null
      ? _video!.setRate(speed)
      : _audio.setRate(speed);

  @override
  Future<void> stop() async {
    if (_activeKind == MediaKind.video && _video != null) {
      await _video!.stop();
    } else {
      await _audio.stop();
    }
    if (!_audio.active && (_video?.active != true)) {
      await super.stop();
    }
  }

  /// PORTA was removed from recents. Paused sessions end with the task;
  /// active playback continues in the foreground media service.
  @override
  Future<void> onTaskRemoved() async {
    if (_audio.playing || (_video?.playing == true)) return;
    if (_video?.active == true) await _video!.stop();
    if (_audio.active) await _audio.stop();
    await super.stop();
  }
}
