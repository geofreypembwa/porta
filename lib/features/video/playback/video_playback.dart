import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:media_kit/media_kit.dart'
    show AudioTrack, PlayerState, SubtitleTrack;

import '../../../shared/equalizer.dart';
import '../../files/file_access.dart';
import '../../files/file_details.dart';
import '../../media/media_coordinator.dart';
import '../../media/play_queue.dart';
import '../../media/playback_session.dart';
import '../data/video_platform.dart';
import '../data/video_store.dart';
import '../domain/subtitle_files.dart';
import '../domain/shows.dart';
import '../domain/video_item.dart';
import 'video_session.dart';

typedef VideoOpener = Future<SelectedFile?> Function(VideoItem item);

/// Subtitle files beside a video, as (name, path) pairs.
typedef SiblingLister = Future<List<(String, String)>> Function(String folder);

class Chapter {
  const Chapter(this.index, this.title, this.start);

  final int index;
  final String title;
  final Duration start;
}

/// The one authoritative video session in PORTA.
///
/// It owns the video queue and at most one [VideoSession]. The portrait
/// player, fullscreen and picture-in-picture all draw the same session's
/// texture, so changing layout never restarts playback.
///
/// Queue policy:
/// - Tapping a video in a list makes that list the queue. Playback continues
///   to the next video only for playlists, Play all and Shuffle, or when the
///   viewer turned on Autoplay. Otherwise it stops at the end.
/// - Files opened from Browse or Android Open with play on their own.
/// - Re-sorting a library list never changes an existing queue.
class VideoPlayback extends ChangeNotifier {
  VideoPlayback({
    required this.store,
    required this.platform,
    required this._open,
    required this._createSession,
    this.coordinator,
    this.onDuration,
    SiblingLister? listSiblings,
  }) : _listSiblings = listSiblings ?? _listSubtitleSiblings {
    coordinator?.register(
      MediaKind.video,
      isPlaying: () => playing,
      pause: pause,
      resume: play,
    );
    _pipChanges = platform.pipChanges.listen(_pipChanged);
  }

  final VideoStore store;
  final VideoPlatform platform;
  final MediaCoordinator? coordinator;
  final VideoOpener _open;
  final VideoSessionFactory _createSession;
  final SiblingLister _listSiblings;
  final void Function(Uri reference, Duration duration)? onDuration;
  final queue = PlayQueue<VideoItem>();
  StreamSubscription<bool>? _pipChanges;

  VideoSession? _session;

  /// The item the current [_session] was opened for. It can differ from
  /// [queue].current briefly while a switch releases the old session, so
  /// position saves must use it instead of the newly selected item.
  VideoItem? _sessionItem;
  SelectedFile? _selection;
  bool _ownsSelection = false;
  final _handedOver = <Uri, SelectedFile>{};
  final _unavailable = <int>{};
  int _token = 0;
  bool _disposed = false;

  bool _continuous = false;

  // What the last call asked for, and what the open session was opened with.
  bool _casual = false;
  bool _loop = false;
  bool _sessionCasual = false;
  bool _playWhenReady = false;
  bool _ended = false;
  bool _softwareRetried = false;
  bool _prepared = false;
  Duration? _startAt;
  Duration? _reportedDuration;

  /// A saved position the viewer has not yet chosen to resume or ignore.
  Duration? pendingResume;

  Uri? _resumeRequest;

  /// Where the video just loaded continued from because a Continue card asked
  /// for it, so the viewer can be offered to start over.
  Duration? resumedAt;

  /// A Continue card asks the next video loaded to go straight to its saved
  /// position, whatever the Resume setting says. One load ends the request.
  void resumeNext(Uri reference) => _resumeRequest = reference;

  // Watch accounting for the current video.
  Duration _watched = Duration.zero;
  Duration? _lastPosition;
  bool _counted = false;
  bool _recorded = false;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  double _rate = 1;
  bool _rateChosen = false;
  double _volume = 100;
  double? _mutedVolume;
  Duration _subtitleDelay = Duration.zero;
  Duration _audioDelay = Duration.zero;
  Duration? _loopA;
  Duration? _loopB;
  List<Chapter> _chapters = const [];
  String? _subtitleSource;
  bool _pipPending = false;
  Timer? _backgroundPause;
  bool _pausedForBackground = false;
  bool _pipPlaying = false;
  Timer? _sleepTimer;

  /// Full players on screen, which can show the countdown to the next video.
  /// With none, playback moves on at once.
  int get countdownViewers => _viewers;
  int _viewers = 0;
  set countdownViewers(int value) {
    _viewers = value;
    // Told after this frame: a player opens and closes while the tree builds.
    scheduleMicrotask(_notify);
  }

  static const countdownSeconds = 5;
  Timer? _countdownTimer;
  int? _countdown;
  VideoItem? _upNext;
  bool _hidden = false;
  DateTime? _sleepAt;
  bool _sleepAfterVideo = false;

  /// A message about the last failure or a decoder change.
  String? message;

  /// How long a passing notice, unlike a failure, stays over the picture.
  static const noticeShownFor = Duration(seconds: 6);
  Timer? _noticeEnd;

  /// Says [text] for a while; it covers buttons.
  void _notice(String text) {
    message = text;
    _noticeEnd?.cancel();
    _noticeEnd = Timer(noticeShownFor, () {
      if (message != text) return;
      message = null;
      _notify();
    });
  }

  // State ------------------------------------------------------------------

  VideoSession? get session => _session;
  VideoItem? get item => queue.current?.track;
  String get title => item?.title ?? '';
  bool get active => queue.current != null;

  /// Whether the current file is from Haven.
  bool get private => item?.reference.scheme == SelectedFile.privateScheme;
  PlaybackStatus? get status => _session?.status;
  PlayerState get state => _session?.state ?? const PlayerState();
  bool get playing => state.playing;
  bool get loading =>
      active &&
      (_session == null || _session!.status == PlaybackStatus.loading);
  bool get ended => _session?.status == PlaybackStatus.ended;
  bool get continuous => _continuous;
  double get rate => _rate;
  double get volume => _mutedVolume == null ? _volume : 0;
  bool get muted => _mutedVolume != null;
  Duration get subtitleDelay => _subtitleDelay;
  Duration get audioDelay => _audioDelay;
  Duration? get loopA => _loopA;
  Duration? get loopB => _loopB;
  List<Chapter> get chapters => _chapters;
  String? get subtitleSource => _subtitleSource;
  bool get hasNext => queue.manualNext != null;
  bool get hasPrevious => queue.manualPrevious != null;
  bool get inPip => platform.inPip;

  /// Whether what plays is a clip being swiped through.
  bool get casual => _sessionCasual;
  DateTime? get sleepAt => _sleepAt;
  bool get sleepAfterVideo => _sleepAfterVideo;

  /// Seconds left before [upNext] starts, or null.
  int? get countdown => _countdown;
  VideoItem? get upNext => _upNext;

  bool get sleepTimerActive => _sleepAt != null || _sleepAfterVideo;
  bool unavailable(int id) => _unavailable.contains(id);

  Chapter? get currentChapter {
    Chapter? found;
    for (final chapter in _chapters) {
      if (chapter.start <= state.position) found = chapter;
    }
    return found;
  }

  // Opening ----------------------------------------------------------------

  /// Plays [items] from [start]. [continuous] plays the following videos too.
  /// [casual] is for swiping through clips: nothing goes into Continue
  /// watching, history or view counts. [loop] repeats the video.
  /// A clip opened ahead and left paused, so going on to it is immediate.
  ({Uri reference, VideoSession session, SelectedFile selection})? _standby;
  Uri? _preparing;

  /// Opens [item] ahead of time for the Clips feed. A failure here is silent:
  /// the clip then opens in the usual way when it is reached.
  Future<void> prepare(VideoItem item) async {
    final reference = item.reference;
    if (!_casual ||
        _disposed ||
        _preparing == reference ||
        _standby?.reference == reference ||
        _sessionItem?.reference == reference) {
      return;
    }
    _preparing = reference;
    await _dropStandby();
    SelectedFile? selection;
    try {
      selection = await _open(item);
    } on Exception {
      selection = null;
    }
    // Another clip was asked for, or the feed was left, meanwhile.
    if (selection == null || _preparing != reference || !_casual || _disposed) {
      await _releaseSelection(selection);
      if (_preparing == reference) _preparing = null;
      return;
    }
    final session = _createSession(selection, store.settings.decoder);
    _standby = (reference: reference, session: session, selection: selection);
    _preparing = null;
    await session.open();
  }

  Future<void> _dropStandby() async {
    final standby = _standby;
    _standby = null;
    if (standby == null) return;
    standby.session.dispose();
    await standby.session.closed;
    await _releaseSelection(standby.selection);
  }

  Future<void> playItems(
    List<VideoItem> items, {
    int? start,
    bool continuous = false,
    bool shuffle = false,
    Duration? startAt,
    bool casual = false,
    bool loop = false,
  }) async {
    if (items.isEmpty) return;
    _casual = casual;
    _loop = loop;
    queue.replace(items, start: start, shuffle: shuffle);
    final references = {for (final item in items) item.reference};
    _handedOver.removeWhere((reference, _) => !references.contains(reference));
    _unavailable.clear();
    _continuous = continuous || shuffle || store.settings.autoplay;
    await _load(autoplay: true, startAt: startAt);
  }

  /// The sound and speed in use before the Clips feed set its own.
  (double, bool, bool)? _beforeClips;

  /// Gives Clips their own remembered sound and speed. [leaveClips] puts the
  /// player back as it was.
  Future<void> useClipSound({
    required bool muted,
    required double speed,
  }) async {
    _beforeClips ??= (_rate, _rateChosen, this.muted);
    if (muted != this.muted) await toggleMute();
    await setRate(speed, remember: false);
  }

  Future<void> leaveClips() async {
    _preparing = null;
    await _dropStandby();
    final before = _beforeClips;
    if (before == null) return;
    _beforeClips = null;
    final (rate, chosen, wasMuted) = before;
    await setRate(rate, remember: false);
    _rateChosen = chosen;
    if (wasMuted != muted) await toggleMute();
  }

  /// Whether the video in view starts again by itself when it ends.
  Future<void> setLooping(bool value) async {
    if (_loop == value) return;
    _loop = value;
    await _session?.setProperty('loop-file', value ? 'inf' : 'no');
  }

  /// Treats the clip that is playing like any other video from here on, for
  /// when it is opened in the player.
  Future<void> watchFully() async {
    _casual = false;
    _sessionCasual = false;
    await setLooping(false);
  }

  /// Plays a file handed over from Browse, Recent or Open with, on its own.
  Future<void> playSelection(SelectedFile selection) async {
    final reference =
        selection.reference ??
        Uri(
          scheme: selection.private
              ? SelectedFile.privateScheme
              : 'porta-selection',
          path: '${DateTime.now().microsecondsSinceEpoch}',
        );
    if (item?.reference == reference && _session != null) {
      // Already open: only a video still waiting for an answer has to move.
      final asked = _resumeRequest == reference;
      _resumeRequest = null;
      if (asked && pendingResume != null) await resumeSaved();
      // Finished: opened again, it plays again.
      if (ended && upNext == null) await play();
      return;
    }
    _handedOver[reference] = selection;
    await playItems([
      VideoItem(reference: reference, details: selection.details),
    ]);
  }

  Future<void> playNext(List<VideoItem> items) async {
    if (items.isEmpty) return;
    await watchFully();
    final idle = !active;
    queue.playNext(items);
    if (idle) {
      await _load(autoplay: true);
    } else {
      _notify();
    }
  }

  Future<void> addToQueue(List<VideoItem> items) async {
    if (items.isEmpty) return;
    await watchFully();
    final idle = !active;
    queue.append(items);
    // Queued videos are meant to play one after another.
    _continuous = true;
    if (idle) {
      await _load(autoplay: true);
    } else {
      _notify();
    }
  }

  // Transport ----------------------------------------------------------------

  Future<void> play() async {
    cancelCountdown();
    final session = _session;
    if (session == null) {
      if (active) await _load(autoplay: true);
      return;
    }
    if (session.status == PlaybackStatus.loading) {
      _playWhenReady = true;
      return;
    }
    if (session.status == PlaybackStatus.failed) {
      await _load(autoplay: true);
      return;
    }
    pendingResume = null;
    await coordinator?.claim(MediaKind.video);
    coordinator?.resumedByUser(MediaKind.video);
    if (session.status == PlaybackStatus.ended) _restartAccounting();
    await session.play();
  }

  Future<void> pause() async {
    cancelCountdown();
    _playWhenReady = false;
    await _session?.pause();
    _savePosition(force: true);
  }

  Future<void> togglePlay() => playing ? pause() : play();

  Future<void> seek(Duration position) async {
    cancelCountdown();
    final duration = state.duration;
    var target = position < Duration.zero ? Duration.zero : position;
    if (duration > Duration.zero && target > duration) target = duration;
    _lastPosition = null;
    await _session?.seek(target);
  }

  Future<void> seekBy(Duration offset) => seek(state.position + offset);

  Future<void> next() async {
    final index = queue.manualNext;
    if (index == null) return;
    queue.jump(index);
    await _load(autoplay: true);
  }

  /// Restarts after three seconds of playback, otherwise goes back.
  Future<void> previous() async {
    final index = queue.manualPrevious;
    if (state.position > const Duration(seconds: 3) || index == null) {
      await seek(Duration.zero);
      return;
    }
    queue.jump(index);
    await _load(autoplay: true);
  }

  Future<void> jumpTo(int index) async {
    if (!queue.jump(index)) return;
    await _load(autoplay: true);
  }

  /// Continues from the saved position the viewer was offered.
  Future<void> resumeSaved() async {
    final position = pendingResume;
    pendingResume = null;
    if (position != null) await seek(position);
    await play();
  }

  Future<void> startOver() async {
    pendingResume = null;
    final current = item;
    if (current != null) await store.clearPosition(current.reference);
    await seek(Duration.zero);
    await play();
  }

  /// Continue's Start over for a video the player still holds, as in the mini
  /// player, where opening it again would only carry on.
  Future<void> rewind(Uri reference) async {
    if (item?.reference == reference && _session != null) await startOver();
  }

  /// Lets go of [reference] if it is the video held, which would otherwise
  /// save its place again after Continue has forgotten it.
  Future<void> letGo(Uri reference) async {
    if (item?.reference == reference) await stop();
  }

  void setRepeat(QueueRepeat mode) {
    queue.repeat = mode;
    _notify();
  }

  void cycleRepeat() => setRepeat(queue.repeat.next);

  void setShuffle(bool enabled) {
    queue.setShuffle(enabled);
    _notify();
  }

  void setContinuous(bool value) {
    _continuous = value;
    _notify();
  }

  /// Sets the speed. With Remember speed on, it is also kept for later
  /// videos; [remember] false is for a brief change such as hold-to-speed-up.
  Future<void> setRate(double value, {bool remember = true}) async {
    _rate = value.clamp(minVideoSpeed, maxVideoSpeed);
    _rateChosen = true;
    await _session?.setRate(_rate);
    if (remember && store.settings.rememberSpeed) {
      unawaited(store.updateSettings({'speed': _rate}));
    }
    _notify();
  }

  /// Player volume from 0 to 100. This is PORTA's output level, which the
  /// system volume then scales; it never raises the system volume.
  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 100.0);
    _mutedVolume = null;
    await _session?.setVolume(_volume);
    _notify();
  }

  Future<void> toggleMute() async {
    if (_mutedVolume == null) {
      _mutedVolume = _volume;
      await _session?.setVolume(0);
    } else {
      _mutedVolume = null;
      await _session?.setVolume(_volume);
    }
    _notify();
  }

  /// Stops playback, clears the queue and releases the file.
  Future<void> stop() async {
    _token++;
    cancelSleepTimer();
    await _release();
    _preparing = null;
    await _dropStandby();
    queue.clear();
    _unavailable.clear();
    _handedOver.clear();
    pendingResume = null;
    message = null;
    unawaited(
      platform.updatePip(
        width: 16,
        height: 9,
        playing: false,
        autoEnter: false,
      ),
    );
    await coordinator?.release(MediaKind.video);
    _notify();
  }

  Future<void> removeAt(int index) async {
    final wasLast = index == queue.length - 1;
    final wasCurrent = queue.removeAt(index);
    if (!wasCurrent) {
      _notify();
      return;
    }
    if (queue.isEmpty) {
      await stop();
    } else if (wasLast && queue.repeat != QueueRepeat.all) {
      _token++;
      await _release();
      await coordinator?.release(MediaKind.video);
      _notify();
    } else {
      await _load(autoplay: playing);
    }
  }

  /// Takes every copy of the file at [reference] out of the queue, after it
  /// was deleted. When it is playing, the next video starts.
  Future<void> removeVideo(Uri reference) async {
    for (var i = queue.length - 1; i >= 0; i--) {
      if (queue.entries[i].track.reference == reference) await removeAt(i);
    }
  }

  /// Points queued copies of a renamed or moved file at its new place. What
  /// is playing keeps playing, and saves its position there.
  void videoMoved(Uri from, Uri to) {
    // A selection handed over still names the old place.
    _handedOver.remove(from);
    if (_sessionItem case final playing? when playing.reference == from) {
      _sessionItem = playing.movedTo(to);
    }
    for (final entry in queue.entries) {
      if (entry.track.reference != from) continue;
      queue.replaceWhere(
        (item) => item.reference == from,
        entry.track.movedTo(to),
      );
      _notify();
      return;
    }
  }

  void move(int from, int to) {
    queue.move(from, to);
    _notify();
  }

  void clearUpcoming() {
    queue.clearUpcoming();
    _notify();
  }

  // Tracks, subtitles and synchronization -------------------------------------

  Future<void> selectAudioTrack(AudioTrack track) async {
    await _session?.selectAudioTrack(track);
    _notify();
  }

  Future<void> selectSubtitleTrack(SubtitleTrack track) async {
    await _session?.selectSubtitleTrack(track);
    if (track.id == 'no') _subtitleSource = null;
    _notify();
  }

  /// The id of the subtitle track on screen. With "auto" the engine chose
  /// one, and only it knows which.
  Future<String> shownSubtitleId() async {
    final chosen = state.track.subtitle.id;
    if (chosen != 'auto') return chosen;
    return await _session?.property('sid') ?? chosen;
  }

  /// Saves the equalizer and applies it to the video now playing.
  Future<void> setSound(Map<String, Object?> changes) async {
    await store.updateSettings(changes);
    await _session?.setProperty(
      'af',
      effectsChain(store.settings.soundEffects),
    );
  }

  /// The name of the second subtitle shown, or null.
  String? get secondSubtitle => _secondSource;
  String? _secondSource;

  /// Shows [file] as well as the main subtitles.
  Future<void> loadSecondSubtitle(SelectedFile file) async {
    final session = _session;
    if (session == null) return;
    await session.loadExternalSubtitle(file, second: true);
    if (session.error == null) _secondSource = file.details.name;
    _notify();
  }

  /// Shows one of the video's own subtitle tracks as well, or (null) none.
  Future<void> selectSecondSubtitle(SubtitleTrack? track) async {
    await _session?.setProperty('secondary-sid', track?.id ?? 'no');
    _secondSource = track == null ? null : track.title ?? track.language;
    _notify();
  }

  /// Loads a local subtitle file the viewer chose.
  Future<void> loadSubtitle(SelectedFile file) async {
    final session = _session;
    if (session == null) return;
    await session.loadExternalSubtitle(file);
    if (session.error == null) _subtitleSource = file.details.name;
    _notify();
  }

  /// Positive values show subtitles later, negative values earlier.
  Future<void> setSubtitleDelay(Duration delay) async {
    _subtitleDelay = _clampDelay(delay);
    await _session?.setProperty('sub-delay', _seconds(_subtitleDelay));
    final current = item;
    if (current != null) {
      store.setDelays(current.reference, subtitle: _subtitleDelay);
    }
    _notify();
  }

  /// Positive values play sound later, negative values earlier.
  Future<void> setAudioDelay(Duration delay) async {
    _audioDelay = _clampDelay(delay);
    await _session?.setProperty('audio-delay', _seconds(_audioDelay));
    final current = item;
    if (current != null) store.setDelays(current.reference, audio: _audioDelay);
    _notify();
  }

  static Duration _clampDelay(Duration delay) {
    const limit = Duration(minutes: 10);
    if (delay > limit) return limit;
    if (delay < -limit) return -limit;
    return delay;
  }

  static String _seconds(Duration value) =>
      (value.inMilliseconds / 1000).toStringAsFixed(3);

  // Skip intro -----------------------------------------------------------------

  static final _introName = RegExp(
    r'\b(intro|opening)\b',
    caseSensitive: false,
  );

  /// The season of the episode playing, when Skip intro applies to it.
  String? get introSeason {
    final item = this.item;
    if (item == null || !store.settings.skipIntro || _sessionCasual) {
      return null;
    }
    if (store.record(item.reference)?.series == false) return null;
    final episode = episodeOf(item);
    return episode == null
        ? null
        : '${showKeyOf(episode.show)}|${episode.season}';
  }

  /// Where Skip intro would go from here, or null outside an intro. A chapter
  /// named for it wins over what was marked for the season.
  Duration? get introEnd {
    final season = introSeason;
    if (season == null) return null;
    final at = state.position;
    for (var i = 0; i + 1 < _chapters.length; i++) {
      if (_introName.hasMatch(_chapters[i].title)) {
        final end = _chapters[i + 1].start;
        return at >= _chapters[i].start && at < end ? end : null;
      }
    }
    return switch (store.intro(season)) {
      (final start, final end?) when at >= start && at < end => end,
      _ => null,
    };
  }

  // A–B repeat, chapters and frames ------------------------------------------

  /// Sets loop point A at the current position. Clears B if it is not after A.
  Future<void> setLoopA() async {
    _loopA = state.position;
    if (_loopB != null && _loopB! <= _loopA!) _loopB = null;
    await _applyLoop();
  }

  /// Sets loop point B. Returns false when B would not be after A.
  Future<bool> setLoopB() async {
    final position = state.position;
    if (_loopA == null || position <= _loopA!) return false;
    _loopB = position;
    await _applyLoop();
    return true;
  }

  Future<void> clearLoop() async {
    _loopA = null;
    _loopB = null;
    await _applyLoop();
  }

  /// The engine loops natively, so no seek is issued from Dart per loop.
  Future<void> _applyLoop() async {
    final session = _session;
    if (session != null) {
      await session.setProperty(
        'ab-loop-a',
        _loopA == null ? 'no' : _seconds(_loopA!),
      );
      await session.setProperty(
        'ab-loop-b',
        _loopB == null ? 'no' : _seconds(_loopB!),
      );
    }
    _notify();
  }

  Future<void> seekChapter(Chapter chapter) => seek(chapter.start);

  Future<void> nextChapter() async {
    final current = currentChapter;
    final index = current == null ? 0 : current.index + 1;
    if (index < _chapters.length) await seek(_chapters[index].start);
  }

  Future<void> previousChapter() async {
    final current = currentChapter;
    if (current == null) return;
    final restart = state.position - current.start > const Duration(seconds: 3);
    final index = restart ? current.index : current.index - 1;
    if (index >= 0) await seek(_chapters[index].start);
  }

  /// Shows the next decoded frame and pauses. This is true frame stepping by
  /// the engine, not a fixed time jump.
  Future<void> stepFrame({bool back = false}) async {
    await _session?.command([back ? 'frame-back-step' : 'frame-step']);
    _notify();
  }

  /// The current decoded frame as PNG, without subtitles or controls.
  Future<Uint8List?> captureFrame() async => _session?.captureFrame();

  /// Picture adjustments from -100 to 100, applied by the engine's renderer.
  Future<void> setAdjustment(String property, int value) async {
    if (!adjustments.contains(property)) return;
    await _session?.setProperty(property, '${value.clamp(-100, 100)}');
  }

  static const adjustments = [
    'brightness',
    'contrast',
    'saturation',
    'gamma',
    'hue',
  ];

  Future<void> setDeinterlace(bool enabled) async =>
      _session?.setProperty('deinterlace', enabled ? 'yes' : 'no');

  Future<void> setRotation(int degrees) async =>
      _session?.setProperty('video-rotate', '${degrees % 360}');

  /// Values the engine reports now. Missing values are left out.
  Future<Map<String, String>> diagnostics() async {
    final session = _session;
    if (session == null) return const {};
    const names = {
      'Decoder in use': 'hwdec-current',
      'Video codec': 'video-codec',
      'Audio codec': 'audio-codec-name',
      'Container': 'file-format',
      'Source size': 'video-params/w',
      'Pixel format': 'video-params/pixelformat',
      'Color matrix': 'video-params/colormatrix',
      'Color primaries': 'video-params/primaries',
      'Transfer': 'video-params/gamma',
      'Container frame rate': 'container-fps',
      'Measured frame rate': 'estimated-vf-fps',
      'Frames dropped by output': 'frame-drop-count',
      'Frames dropped by decoder': 'decoder-frame-drop-count',
      'Audio/video difference (s)': 'avsync',
      'Audio output': 'current-ao',
    };
    final values = <String, String>{};
    for (final MapEntry(key: label, value: name) in names.entries) {
      final value = await session.property(name);
      if (value == null) continue;
      if (name == 'video-params/w') {
        final height = await session.property('video-params/h');
        values[label] = height == null ? value : '$value × $height';
      } else if (name == 'hwdec-current') {
        values[label] = value == 'no' ? 'Software' : 'Hardware ($value)';
      } else {
        values[label] = value;
      }
    }
    return values;
  }

  // Sleep timer --------------------------------------------------------------

  void setSleepTimer(Duration duration) {
    cancelSleepTimer();
    _sleepAt = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, () {
      _sleepTimer = null;
      _sleepAt = null;
      unawaited(pause());
      _notify();
    });
    _notify();
  }

  void sleepAfterCurrentVideo() {
    cancelSleepTimer();
    _sleepAfterVideo = true;
    _notify();
  }

  void cancelSleepTimer() {
    final changed = sleepTimerActive;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepAt = null;
    _sleepAfterVideo = false;
    if (changed) _notify();
  }

  // Picture-in-picture and lifecycle -----------------------------------------

  (int, int) get _aspect {
    final width = state.width;
    final height = state.height;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return (16, 9);
    }
    return (width, height);
  }

  Future<bool> enterPip() async {
    // A floating window would show the video over other apps.
    if (private) return false;
    final (width, height) = _aspect;
    _pipPending = true;
    final entered = await platform.enterPip(
      width: width,
      height: height,
      playing: playing,
      autoEnter: store.settings.autoPip,
    );
    if (!entered) _pipPending = false;
    return entered;
  }

  void _syncPip() {
    final value = playing;
    if (value == _pipPlaying) return;
    _pipPlaying = value;
    final (width, height) = _aspect;
    unawaited(
      platform.updatePip(
        width: width,
        height: height,
        playing: value,
        autoEnter: store.settings.autoPip && active && !private,
      ),
    );
  }

  void _pipChanged(bool active) {
    _pipPending = false;
    if (active) {
      _backgroundPause?.cancel();
    } else if (_pausedForBackground && !store.settings.backgroundPlay) {
      // The floating window was closed while PORTA stays in the background.
      unawaited(pause());
    }
    _notify();
  }

  /// Video pauses when PORTA leaves the screen, except in picture-in-picture
  /// or when the listener explicitly enabled background video audio. A short
  /// grace period lets Android report picture-in-picture first.
  void handleLifecycle(AppLifecycleState lifecycle) {
    switch (lifecycle) {
      case AppLifecycleState.resumed:
        _hidden = false;
        _pausedForBackground = false;
        _backgroundPause?.cancel();
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        _hidden = true;
        // Nothing new starts after the person has left.
        if (!platform.inPip) cancelCountdown();
        _savePosition(force: true);
        if (private) {
          unawaited(pause());
          return;
        }
        if (platform.inPip || store.settings.backgroundPlay) return;
        _pausedForBackground = true;
        _backgroundPause?.cancel();
        _backgroundPause = Timer(const Duration(milliseconds: 600), () {
          if (!platform.inPip &&
              !_pipPending &&
              !store.settings.backgroundPlay &&
              playing) {
            unawaited(pause());
          }
        });
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  // Loading --------------------------------------------------------------------

  Future<void> _load({required bool autoplay, Duration? startAt}) async {
    final token = ++_token;
    await _release();
    if (!_casual) {
      _preparing = null;
      await _dropStandby();
    }
    final entry = queue.current;
    if (entry == null || token != _token) {
      _notify();
      return;
    }
    message = null;
    pendingResume = null;
    _softwareRetried = false;
    _prepared = false;
    _restartAccounting();
    _playWhenReady = autoplay;
    _startAt = startAt;
    _loopA = null;
    _loopB = null;
    _chapters = const [];
    _subtitleSource = null;
    _secondSource = null;
    final record = store.record(entry.track.reference);
    _subtitleDelay = record?.subtitleDelay ?? Duration.zero;
    _audioDelay = record?.audioDelay ?? Duration.zero;
    final saved = store.settings.savePositions
        ? store.position(entry.track.reference)
        : null;
    final asked = _resumeRequest == entry.track.reference;
    _resumeRequest = null;
    resumedAt = null;
    if (asked && saved != null) {
      _startAt = resumedAt = saved.position;
    } else if (startAt == null && saved != null) {
      switch (store.settings.resume) {
        case ResumeMode.automatic:
          _startAt = saved.position;
        case ResumeMode.ask:
          // Wait for the viewer to choose instead of starting from zero.
          pendingResume = saved.position;
          _playWhenReady = false;
        case ResumeMode.never:
          break;
      }
    }
    _notify();
    await _openSession(entry, token, store.settings.decoder);
  }

  Future<void> _openSession(
    QueueEntry<VideoItem> entry,
    int token,
    DecoderMode decoder,
  ) async {
    final handedOver = _handedOver.remove(entry.track.reference);
    final standby = _standby;
    if (standby != null &&
        handedOver == null &&
        standby.reference == entry.track.reference &&
        standby.session.decoder == decoder &&
        standby.session.status != PlaybackStatus.failed) {
      _standby = null;
      _selection = standby.selection;
      _sessionItem = entry.track;
      _sessionCasual = _casual;
      _ownsSelection = true;
      final session = _session = standby.session;
      session.addListener(_onSession);
      // It may have become ready before anyone was listening.
      _onSession();
      return;
    }
    SelectedFile? selection = handedOver;
    try {
      selection ??= await _open(entry.track);
    } on Exception {
      selection = null;
    }
    if (token != _token) {
      if (handedOver == null) await _releaseSelection(selection);
      return;
    }
    if (selection == null) {
      _failed(entry.id, 'This video is no longer available.');
      return;
    }
    _selection = selection;
    _sessionItem = entry.track;
    _sessionCasual = _casual;
    _ownsSelection = handedOver == null;
    final session = _session = _createSession(selection, decoder);
    session.addListener(_onSession);
    _notify();
    await session.open();
  }

  void _failed(int id, String text) {
    _unavailable.add(id);
    message = text;
    _notify();
  }

  void _onSession() {
    final session = _session;
    if (session == null) return;
    final entry = queue.current;
    switch (session.status) {
      case PlaybackStatus.ready:
        if (!_prepared) {
          _prepared = true;
          unawaited(Future.microtask(() => _ready(session)));
        }
        final duration = session.state.duration;
        if (duration > Duration.zero &&
            entry != null &&
            duration != _reportedDuration) {
          _reportedDuration = duration;
          onDuration?.call(entry.track.reference, duration);
        }
        _account(session.state);
        _syncPip();
      case PlaybackStatus.ended:
        if (!_ended) {
          _ended = true;
          // The session is notifying listeners; finish after it returns.
          unawaited(Future.microtask(_completed));
        }
      case PlaybackStatus.failed:
        if (entry != null && !_unavailable.contains(entry.id)) {
          unawaited(Future.microtask(() => _decodeFailed(entry, session)));
        }
      case PlaybackStatus.loading:
        break;
    }
    _notify();
  }

  /// Runs once per opened video. The engine accepts seeks only after it
  /// reports a duration, so this waits briefly for one.
  Future<void> _ready(VideoSession session) async {
    for (var wait = 0; wait < 60; wait++) {
      if (session != _session) return;
      if (session.state.duration > Duration.zero) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (session != _session) return;
    final current = item;
    if (!_rateChosen && store.settings.rememberSpeed) {
      _rate = store.settings.defaultSpeed;
    }
    if (_rate != 1) await session.setRate(_rate);
    if (muted) {
      await session.setVolume(0);
    } else if (_volume != 100) {
      await session.setVolume(_volume);
    }
    if (_subtitleDelay != Duration.zero) {
      await session.setProperty('sub-delay', _seconds(_subtitleDelay));
    }
    if (_audioDelay != Duration.zero) {
      await session.setProperty('audio-delay', _seconds(_audioDelay));
    }
    final sound = effectsChain(store.settings.soundEffects);
    if (sound.isNotEmpty) await session.setProperty('af', sound);
    // The engine starts over without a gap; [_completed] is the fallback.
    if (_loop) await session.setProperty('loop-file', 'inf');
    await _readChapters(session);
    await _preferTracks(session);
    if (current != null) await _loadSidecar(session, current);
    final duration = session.state.duration;
    final known = duration > Duration.zero;
    var start = _startAt;
    _startAt = null;
    // A saved position beyond a replaced file's new length is ignored.
    final end = duration - const Duration(seconds: 5);
    if (start != null && (!known || start >= end)) start = null;
    if (pendingResume != null && (!known || pendingResume! >= end)) {
      pendingResume = null;
      _playWhenReady = true;
    }
    if (start != null && start > Duration.zero) await session.seek(start);
    if (_playWhenReady && session == _session) {
      _playWhenReady = false;
      await coordinator?.claim(MediaKind.video);
      if (session == _session) await session.play();
    }
    _notify();
  }

  Future<void> _readChapters(VideoSession session) async {
    final count =
        int.tryParse(await session.property('chapter-list/count') ?? '') ?? 0;
    final chapters = <Chapter>[];
    for (var index = 0; index < count && index < 500; index++) {
      final time = double.tryParse(
        await session.property('chapter-list/$index/time') ?? '',
      );
      if (time == null) continue;
      final title = await session.property('chapter-list/$index/title');
      chapters.add(
        Chapter(
          chapters.length,
          title == null || title.trim().isEmpty
              ? 'Chapter ${chapters.length + 1}'
              : title.trim(),
          Duration(milliseconds: (time * 1000).round()),
        ),
      );
    }
    if (session == _session) _chapters = List.unmodifiable(chapters);
  }

  /// Selects tracks in the viewer's preferred languages, when present.
  Future<void> _preferTracks(VideoSession session) async {
    final settings = store.settings;
    final tracks = session.state.tracks;
    bool matches(String? language, String preferred) =>
        preferred.isNotEmpty &&
        language != null &&
        language.toLowerCase().startsWith(preferred.toLowerCase());
    final audio = tracks.audio
        .where((track) => matches(track.language, settings.audioLanguage))
        .firstOrNull;
    if (audio != null) await session.selectAudioTrack(audio);
    final subtitle = tracks.subtitle
        .where((track) => matches(track.language, settings.subtitleLanguage))
        .firstOrNull;
    if (subtitle != null) await session.selectSubtitleTrack(subtitle);
  }

  /// Loads a subtitle file named like the video from the same folder.
  Future<void> _loadSidecar(VideoSession session, VideoItem current) async {
    if (!store.settings.autoSubtitles ||
        current.reference.scheme != 'file' ||
        current.folder == null && current.reference.pathSegments.length < 2) {
      return;
    }
    final path = current.reference.toFilePath();
    final folder = current.folder ?? File(path).parent.path;
    final List<(String, String)> siblings;
    try {
      siblings = await _listSiblings(folder);
    } on FileSystemException {
      return;
    }
    final matches = matchSubtitles(
      current.filename,
      siblings.map((sibling) => sibling.$1),
    );
    if (matches.isEmpty) return;
    final preferred = store.settings.subtitleLanguage.toLowerCase();
    final best =
        matches
            .where(
              (match) =>
                  preferred.isNotEmpty &&
                  (match.language?.startsWith(preferred) ?? false),
            )
            .firstOrNull ??
        matches.first;
    final file = siblings.firstWhere((sibling) => sibling.$1 == best.name);
    if (session != _session) return;
    await session.loadExternalSubtitle(
      SelectedFile(
        details: FileDetails(name: file.$1),
        access: LocalFileAccess(file.$2),
      ),
    );
    if (session == _session && session.error == null) {
      _subtitleSource = file.$1;
    }
  }

  Future<void> _decodeFailed(
    QueueEntry<VideoItem> entry,
    VideoSession failed,
  ) async {
    if (failed != _session) return;
    // One software retry when hardware decoding could not start.
    if (!_softwareRetried && failed.decoder != DecoderMode.software) {
      _softwareRetried = true;
      final token = ++_token;
      final position = _lastPosition;
      final wasPlaying = _playWhenReady || failed.state.playing;
      final handed = _ownsSelection ? null : _selection;
      await _release(keepAccounting: true);
      if (token != _token) return;
      // A file from another app or from Haven cannot be opened again by
      // its reference, so the retry gets the same one.
      if (handed != null) _handedOver[entry.track.reference] = handed;
      _notice(
        'Hardware decoding failed, so PORTA is using software decoding. This can use more battery.',
      );
      _startAt = position;
      _playWhenReady = wasPlaying;
      _reportedDuration = null;
      _prepared = false;
      _ended = false;
      _notify();
      await _openSession(entry, token, DecoderMode.software);
      return;
    }
    _failed(
      entry.id,
      failed.error ?? 'This video format is not supported on this device.',
    );
  }

  // Watch accounting -----------------------------------------------------------

  void _restartAccounting() {
    _watched = Duration.zero;
    _lastPosition = null;
    _counted = false;
    _recorded = false;
    _ended = false;
    _reportedDuration = null;
    // Replaying an ended video reloads the engine's media, so the one-time
    // preparation (tracks, delays, chapters and sidecar subtitles) must run
    // again for the new playback.
    _prepared = false;
  }

  /// Counts watching time from position changes during playback. Seeks are
  /// jumps and are ignored, as are pauses, orientation changes and opening
  /// sheets, because they add no playing time.
  ///
  /// Rule: a view counts after 30 seconds of watching or half the video,
  /// whichever comes first. Recently watched records the same moment.
  void _account(PlayerState state) {
    final position = state.position;
    final last = _lastPosition;
    _lastPosition = position;
    if (!state.playing || last == null) return;
    final delta = position - last;
    if (delta <= Duration.zero || delta > const Duration(seconds: 3)) return;
    _watched += delta;
    final current = _sessionItem;
    if (current == null || _sessionCasual || !_isLibraryItem(current)) return;
    store.addWatched(current.title, delta);
    final duration = state.duration;
    final half = duration > Duration.zero ? duration ~/ 2 : null;
    final needed = half != null && half < const Duration(seconds: 30)
        ? half
        : const Duration(seconds: 30);
    if (!_counted && _watched >= needed) {
      _counted = true;
      store.countView(current.reference);
    }
    if (!_recorded && _watched >= needed) {
      _recorded = true;
      unawaited(
        store.recordWatch(current.libraryFile).catchError((Object _) {}),
      );
    }
    _savePosition();
  }

  bool _isLibraryItem(VideoItem item) =>
      item.reference.scheme == 'file' || item.reference.scheme == 'content';

  void _savePosition({bool force = false}) {
    // Use the item this session was opened for, never the queue's current
    // entry. During a switch the queue already points at the next video while
    // the old session still reports the previous position.
    final current = _sessionItem;
    final state = this.state;
    if (current == null ||
        _sessionCasual ||
        !_isLibraryItem(current) ||
        ended ||
        state.duration <= Duration.zero) {
      return;
    }
    final now = DateTime.now();
    if (!force && now.difference(_lastSave) < const Duration(seconds: 10)) {
      return;
    }
    _lastSave = now;
    unawaited(
      store
          .savePosition(current.reference, state.position, state.duration)
          .catchError((Object _) {}),
    );
  }

  /// Playback reached the end by itself. Seeking near the end does not count.
  Future<void> _completed() async {
    final current = _sessionItem;
    if (current == null) return;
    if (_loop && !_sleepAfterVideo) {
      await play();
      return;
    }
    if (_isLibraryItem(current) && !_sessionCasual) {
      if (!_counted && _watched > Duration.zero) {
        _counted = true;
        store.countView(current.reference);
      }
      if (!_recorded && _watched > Duration.zero) {
        _recorded = true;
        unawaited(
          store.recordWatch(current.libraryFile).catchError((Object _) {}),
        );
      }
      unawaited(
        store.setWatched([current.reference], true).catchError((Object _) {}),
      );
    }
    if (_sleepAfterVideo) {
      _sleepAfterVideo = false;
      _notify();
      return;
    }
    if (!_continuous && queue.repeat != QueueRepeat.one) {
      _notify();
      return;
    }
    final next = queue.automaticNext;
    if (next == null) {
      _notify();
      return;
    }
    // Repeating the same video needs no warning, and nor does a player that
    // nobody is looking at.
    if (store.settings.countdown &&
        countdownViewers > 0 &&
        !_sessionCasual &&
        !_hidden &&
        !platform.inPip &&
        queue.entries[next].id != queue.current?.id) {
      _startCountdown(queue.entries[next].track);
      return;
    }
    queue.jump(next);
    await _load(autoplay: true);
  }

  void _startCountdown(VideoItem next) {
    cancelCountdown();
    _upNext = next;
    _countdown = countdownSeconds;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_countdown! > 1) {
        _countdown = _countdown! - 1;
        _notify();
      } else {
        unawaited(playUpNext());
      }
    });
    _notify();
  }

  /// Skips what is left of the countdown.
  Future<void> playUpNext() async {
    if (_countdown == null) return;
    cancelCountdown();
    // Read again: the queue may have been reordered meanwhile.
    final next = queue.automaticNext;
    if (next == null) return;
    queue.jump(next);
    await _load(autoplay: true);
  }

  void cancelCountdown() {
    if (_countdown == null) return;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _countdown = null;
    _upNext = null;
    _notify();
  }

  // Releasing ------------------------------------------------------------------

  Future<void> _release({bool keepAccounting = false}) async {
    cancelCountdown();
    if (!keepAccounting) _savePosition(force: true);
    final session = _session;
    final selection = _ownsSelection ? _selection : null;
    _session = null;
    _sessionItem = null;
    _selection = null;
    _ownsSelection = false;
    if (session != null) {
      session.removeListener(_onSession);
      session.dispose();
      await session.closed;
    }
    await _releaseSelection(selection);
  }

  Future<void> _releaseSelection(SelectedFile? selection) async {
    try {
      await selection?.releaseSelection?.call();
    } on Exception {
      // Already released by the platform.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _token++;
    _sleepTimer?.cancel();
    _countdownTimer?.cancel();
    _noticeEnd?.cancel();
    _backgroundPause?.cancel();
    unawaited(_pipChanges?.cancel());
    unawaited(_release());
    unawaited(_dropStandby());
    coordinator?.unregister(MediaKind.video);
    super.dispose();
  }
}

/// Lists subtitle files in [folder], without following links.
Future<List<(String, String)>> _listSubtitleSiblings(String folder) async {
  final results = <(String, String)>[];
  await for (final entity in Directory(folder).list(followLinks: false)) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.lastOrNull ?? '';
    final extension = name.contains('.')
        ? name.substring(name.lastIndexOf('.') + 1).toLowerCase()
        : '';
    if (subtitleExtensions.contains(extension)) {
      results.add((name, entity.path));
    }
    if (results.length >= 200) break;
  }
  return results;
}
