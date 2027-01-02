import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/domain/audio_track.dart';
import '../audio/domain/lyrics.dart';
import '../audio/playback/audio_controller.dart';
import '../files/system_file_picker.dart' show closePlaybackNotification;
import '../library/local_library.dart';
import '../video/domain/video_item.dart';
import '../video/playback/video_playback.dart';
import 'interruptions.dart' show inCall;
import 'media_coordinator.dart';
import 'mpris.dart';
import 'play_queue.dart' show QueueRepeat;
import 'playback_session.dart';

/// Puts PORTA's players on the system's media controls: Android's single
/// foreground media service, or MPRIS on a Linux desktop. It follows
/// [controller] (and later an optional attached [VideoPlayback] via
/// [PortaMediaSession.attachVideo]). Returns null on other platforms or when
/// the service cannot start.
Future<PortaMediaSession?> startMediaSession(
  AudioController controller, {
  Future<Uint8List?> Function(AudioTrack track)? artwork,
  Future<Lyrics?> Function(AudioTrack track)? lyrics,
  int? Function()? lyricsRevision,
  VideoPlayback? video,
  Future<String?> Function(VideoItem item)? videoArtwork,
  MediaCoordinator? coordinator,
}) async {
  if (Platform.isLinux) {
    final session = PortaMediaSession(
      controller,
      artwork: artwork,
      // No lyrics: a desktop shows the artist's line as the artist.
      video: video,
      onVideoArtwork: videoArtwork,
      coordinator: coordinator,
      notificationClicks: const Stream.empty(),
      coverFolder: _privateCoverFolder(),
    );
    // Not waited for, so that a slow bus never holds the window back.
    unawaited(Mpris.publish(session));
    return session;
  }
  if (!Platform.isAndroid) return null;
  try {
    return await AudioService.init(
      builder: () => PortaMediaSession(
        controller,
        artwork: artwork,
        lyrics: lyrics,
        lyricsRevision: lyricsRevision,
        video: video,
        onVideoArtwork: videoArtwork,
        coordinator: coordinator,
        onNothingToPlay: closePlaybackNotification,
        onCall: inCall,
      ),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.brisk.porta.playback',
        androidNotificationChannelName: 'PORTA playback',
        androidNotificationIcon: 'drawable/porta_notification',
        androidStopForegroundOnPause: false,
      ),
    );
  } on Exception {
    return null;
  }
}

/// A folder for covers that only this user can read: a computer's /tmp is
/// shared with every account. Made when the first cover is written.
Future<Directory> Function() _privateCoverFolder() {
  Future<Directory>? made;
  return () => made ??= Directory(
    Platform.environment['XDG_RUNTIME_DIR'] ?? Directory.systemTemp.path,
  ).createTemp('porta-covers-');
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
    Future<Lyrics?> Function(AudioTrack track)? lyrics,
    this.lyricsRevision,
    VideoPlayback? video,
    this.onVideoArtwork,
    this.onNothingToPlay,
    this.onCall,
    Stream<bool>? notificationClicks,
    MediaCoordinator? coordinator,
    Future<Directory> Function()? coverFolder,
  }) : _coverFolder = coverFolder ?? getTemporaryDirectory,
       _audioArtwork = artwork,
       _loadLyrics = lyrics,
       _clicks = notificationClicks,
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
    _noticeTimer?.cancel();
    _audio.removeListener(_publish);
    _video?.removeListener(_publish);
    _coordinator?.removeListener(_publish);
    _library?.removeListener(_publish);
  }

  final AudioController _audio;
  final Future<Directory> Function() _coverFolder;

  /// Stops the music without forgetting the remembered queue.
  Future<void> Function(Future<void> Function() stop)? keepQueue;
  final Future<Uint8List?> Function(AudioTrack track)? _audioArtwork;
  final Future<Lyrics?> Function(AudioTrack track)? _loadLyrics;

  /// Changes when a lyrics file or the song itself was written.
  final int? Function()? lyricsRevision;
  LocalLibrary? _library;
  VideoPlayback? _video;
  Future<String?> Function(VideoItem item)? get _videoArtwork => onVideoArtwork;
  Future<String?> Function(VideoItem item)? onVideoArtwork;
  MediaCoordinator? _coordinator;

  /// Closes the notification after the last player stopped.
  final Future<void> Function()? onNothingToPlay;

  /// Whether a voice or phone call is on.
  final Future<bool> Function()? onCall;

  /// How long the notification says why a press did nothing.
  static const noticeFor = Duration(seconds: 6);

  /// Said in place of the artist for a moment.
  String? _notice;
  Timer? _noticeTimer;

  /// All a notification or the lock screen says about a file from Haven.
  static const _privateTitle = 'Private playback';

  String? _publishedKey;
  String? _publishedQueue;
  Uri? _artUri;
  int _artVersion = 0;
  final _covers = <File>[];

  Lyrics? _lyrics;

  /// What the lyrics held were read from, to see when to read them again.
  Object? _lyricsFrom;
  int _lyricsVersion = 0;

  Object _lyricsStamp(AudioTrack track) => (
    _audio.store.addedLyricsFor(track.reference),
    _audio.store.lyricsSource(track.reference),
    lyricsRevision?.call(),
  );

  static const _favoriteAction = 'porta.favorite';

  // Android 13 and newer shows two buttons besides previous, play and next.
  // Every icon named here must be kept in `res/raw/keep.xml`.
  static const _skipBack = MediaControl(
    androidIcon: 'drawable/porta_skip_back',
    label: 'Skip back',
    action: MediaAction.rewind,
  );
  static const _close = MediaControl(
    androidIcon: 'drawable/porta_close',
    label: 'Stop',
    action: MediaAction.stop,
  );
  static final _addFavorite = MediaControl.custom(
    androidIcon: 'drawable/porta_favorite',
    label: 'Add to Favorites',
    name: _favoriteAction,
  );
  static final _removeFavorite = MediaControl.custom(
    androidIcon: 'drawable/porta_favorite_filled',
    label: 'Remove from Favorites',
    name: _favoriteAction,
  );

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

  /// Connects PORTA's shared library, which holds Favorites. Until then the
  /// notification offers Stop in place of the favourite button.
  void attachLibrary(LocalLibrary library) {
    if (identical(_library, library)) return;
    _library?.removeListener(_publish);
    _library = library..addListener(_publish);
    // Lyrics are found through the audio library, created at the same time.
    if (_audio.track case final track? when !_audio.private) {
      unawaited(_findLyrics(track));
    }
    _publish();
  }

  final Stream<bool>? _clicks;

  /// Fires when the person taps the notification itself, not a button on it.
  Stream<void> get notificationTaps =>
      (_clicks ?? AudioService.notificationClicked).where((tapped) => tapped);

  /// Which player the notification stands for, or null when nothing is loaded.
  MediaKind? get activeKind => _activeKind;

  MediaKind? get _activeKind => resolveActiveMediaKind(
    // A restored queue shows no notification until it is played.
    audioActive: _audio.active && !_audio.waiting,
    audioPlaying: _audio.playing,
    videoActive: _video?.active ?? false,
    videoPlaying: _video?.playing ?? false,
    preferredKind: _coordinator?.activeKind,
  );

  void _publish() {
    if (_audio.playing || (_video?.playing ?? false)) _notice = null;
    final active = _activeKind;
    if (active == null) {
      if (_publishedKey != null || mediaItem.value != null) {
        _publishedKey = null;
        _forgetLyrics();
        _publishedQueue = null;
        _artUri = null;
        mediaItem.add(null);
        queue.add(const []);
        playbackState.add(PlaybackState());
        if (onNothingToPlay case final close?) unawaited(close());
        return;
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
      _forgetLyrics();
      if (!controller.private) {
        unawaited(_loadAudioArtwork(entry.track, key));
        unawaited(_findLyrics(entry.track));
      }
    } else if (!controller.private &&
        _lyricsFrom != _lyricsStamp(entry.track)) {
      // The listener added, chose, wrote or removed this song's lyrics.
      unawaited(_findLyrics(entry.track));
    }
    final item = MediaItem(
      id: 'audio:${entry.id}',
      title: controller.private ? _privateTitle : controller.title,
      artist:
          _notice ??
          (controller.private
              ? null
              : _lyricLine(entry.track, state.position) ?? controller.artist),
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
      lastControl: _audioLastControl(entry.track),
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
      _forgetLyrics();
      if (!video.private) unawaited(_loadVideoArtwork(entry.track, key));
    }
    final item = MediaItem(
      id: 'video:${entry.id}',
      title: video.private ? _privateTitle : video.title,
      artist: _notice ?? 'PORTA Video',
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
      lastControl: _close,
    );
  }

  /// The favourite button while a song plays (or is about to, so that it does
  /// not turn into Stop under a finger between two songs), Stop once paused.
  MediaControl _audioLastControl(AudioTrack track) {
    final library = _library;
    final going = _audio.playing || _audio.loading || _audio.continuing;
    if (library == null || !_canFavorite(track) || !going) return _close;
    return library.isFavorite(track.libraryFile)
        ? _removeFavorite
        : _addFavorite;
  }

  static bool _canFavorite(AudioTrack track) =>
      track.reference.scheme == 'file' || track.reference.scheme == 'content';

  /// The line being sung at [position], or null when the artist should show:
  /// before the first line, in a gap, or without synced lyrics.
  String? _lyricLine(AudioTrack track, Duration position) {
    final lyrics = _lyrics;
    if (lyrics == null) return null;
    final line = lyrics.lineAt(
      _audio.store.lyricsTiming(track.reference).toLyric(position),
    );
    if (line < 0) return null;
    final text = lyrics.lines[line].text.trim();
    return text.isEmpty ? null : text;
  }

  void _forgetLyrics() {
    _lyricsVersion++;
    _lyrics = null;
    _lyricsFrom = null;
  }

  Future<void> _findLyrics(AudioTrack track) async {
    final load = _loadLyrics;
    if (load == null) return;
    _lyricsFrom = _lyricsStamp(track);
    final version = ++_lyricsVersion;
    Lyrics? found;
    try {
      found = await load(track);
    } on Exception {
      // The notification keeps the artist.
    }
    if (version != _lyricsVersion) return;
    _lyrics = found;
    _publish();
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
    required MediaControl lastControl,
  }) {
    final ready = status == PlaybackStatus.ready;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          _skipBack,
          lastControl,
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
      final directory = await _coverFolder();
      // A new name for every cover: the plugin remembers pictures by name, so
      // a reused one would show an earlier song's cover.
      final file = File('${directory.path}/porta-now-playing-$version');
      await file.writeAsBytes(bytes, flush: true);
      if (_publishedKey != key || version != _artVersion) {
        await file.delete();
        return;
      }
      _artUri = file.uri;
      _publish();
      // The plugin may still be reading the last cover, so the one before it
      // is the one to remove.
      _covers.add(file);
      if (_covers.length > 2) await _covers.removeAt(0).delete();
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

  /// Nothing starts to sound from a button during a call. The press says so
  /// instead of doing nothing, or playing over the people talking.
  Future<void> _startSound(Future<void> Function() start) async {
    final playing = _audio.playing || (_video?.playing ?? false);
    if (onCall case final ask? when !playing && await ask()) {
      _notice = 'Can’t play during a call';
      _noticeTimer?.cancel();
      _noticeTimer = Timer(noticeFor, () {
        _notice = null;
        _publish();
      });
      _publish();
      return;
    }
    await start();
  }

  @override
  Future<void> play() => _startSound(
    () => _activeKind == MediaKind.video && _video != null
        ? _video!.play()
        : _audio.play(),
  );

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
  Future<void> skipToNext() => _startSound(
    () => _activeKind == MediaKind.video && _video != null
        ? _video!.next()
        : _audio.next(),
  );

  @override
  Future<void> skipToPrevious() => _startSound(
    () => _activeKind == MediaKind.video && _video != null
        ? _video!.previous()
        : _audio.previous(),
  );

  @override
  Future<void> fastForward() => _activeKind == MediaKind.video && _video != null
      ? _video!.seekBy(Duration(seconds: _video!.store.settings.seekForward))
      : _audio.seekBy(_audio.store.skipForward);

  @override
  Future<void> rewind() => _activeKind == MediaKind.video && _video != null
      ? _video!.seekBy(Duration(seconds: -_video!.store.settings.seekBack))
      : _audio.seekBy(-_audio.store.skipBack);

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    if (name != _favoriteAction) return super.customAction(name, extras);
    final library = _library;
    final track = _audio.track;
    if (_activeKind != MediaKind.audio ||
        library == null ||
        track == null ||
        !_canFavorite(track)) {
      return;
    }
    final file = track.libraryFile;
    try {
      await library.setMembership([file], include: !library.isFavorite(file));
    } on Exception {
      // Nothing was saved, so the heart stays as it was.
    }
  }

  @override
  Future<void> skipToQueueItem(int index) => _startSound(
    () => _activeKind == MediaKind.video && _video != null
        ? _video!.jumpTo(index)
        : _audio.jumpTo(index),
  );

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
    if (_audio.active) {
      await (keepQueue?.call(_audio.stop) ?? _audio.stop());
    }
    await super.stop();
  }
}
