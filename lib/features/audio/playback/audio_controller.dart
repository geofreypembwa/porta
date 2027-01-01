import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' show PlayerState;

import '../../files/file_access.dart';
import '../../media/playback_session.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../domain/equalizer.dart';
import '../../media/clip_player.dart' show ClipKind, clipKindOf;
import '../../media/media_coordinator.dart';
import '../../media/play_queue.dart';

typedef TrackPlayerFactory = TrackPlayer Function(SelectedFile file);

/// Opens a queued track for playback, or returns null when it is unavailable.
typedef TrackOpener = Future<SelectedFile?> Function(AudioTrack track);

/// Speeds offered in the interface. The engine accepts 0.25× to 4×.
const playbackSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
const minPlaybackSpeed = 0.25;
const maxPlaybackSpeed = 4.0;

/// Tracks at least this long are treated as long-form listening, such as
/// audiobooks, lectures and recordings. Their position is remembered.
const longFormDuration = Duration(minutes: 10);

/// The one authoritative audio session in PORTA.
///
/// It owns the [PlayQueue] and at most one [TrackPlayer] at a time. The
/// mini-player, Now Playing, the queue screen and the Android media session
/// all read this controller; none of them keeps its own playback state.
///
/// Each queued track gets its own player and file lease. Moving to another
/// track disposes the previous player first, so two tracks never play at once.
class AudioController extends ChangeNotifier {
  AudioController({
    required this.store,
    required this._open,
    required this._createPlayer,
    this.onDuration,
    this.coordinator,
    PlayQueue<AudioTrack>? queue,
  }) : queue = queue ?? PlayQueue<AudioTrack>() {
    coordinator?.register(
      MediaKind.audio,
      isPlaying: () => playing,
      pause: pause,
      resume: play,
    );
  }

  /// Set where AMR and MIDI have a player of their own, because this one cannot
  /// sound them (Android). It shows the file and completes when left.
  Future<void> Function(SelectedFile file, ClipKind kind)? openClip;

  /// Pauses Video before Audio makes sound. Optional so tests can omit it.
  final MediaCoordinator? coordinator;

  final AudioStore store;
  final PlayQueue<AudioTrack> queue;
  final TrackOpener _open;
  final TrackPlayerFactory _createPlayer;

  /// Receives durations reported by the engine, so the library can show them.
  final void Function(Uri reference, Duration duration)? onDuration;

  TrackPlayer? _player;
  SelectedFile? _selection;
  TrackPlayer? _outgoingPlayer;
  SelectedFile? _outgoingSelection;
  bool _ownsOutgoingSelection = false;
  Timer? _fadeTimer;
  Duration? _pendingFadeDuration;
  bool _crossfadeStarted = false;

  // Gapless playback: the next track's player, opened and set up before the
  // current one ends, so it can start the moment the current one finishes.
  _PreparedNext? _prepared;
  bool _preparing = false;
  int _prepareGeneration = 0;

  /// Changes whenever a setting that every player needs (sound effects, speed,
  /// volume) changes, so a prepared player knows if it is out of date.
  int _settingsStamp = 0;

  /// Whether this controller opened [_selection] and must release it.
  bool _ownsSelection = false;
  int _token = 0;
  bool _playWhenReady = false;
  Duration? _resumeAt;

  /// The entry of a restored queue that has not been opened yet, and where it
  /// continues from.
  (int, Duration)? _waiting;

  /// Resume wherever it was, however short the file.
  bool _resumeAnyLength = false;
  bool _disposed = false;
  bool _foreground = true;
  bool _ended = false;
  Duration? _reportedDuration;

  /// Changes only when the current entry or play/pause state changes. Lists
  /// listen to this instead of the controller, which also notifies on every
  /// position update.
  final current = ValueNotifier<NowPlaying>(const NowPlaying());

  /// Selections handed over from a viewer or Open with, by queue reference.
  /// Each is used for its first load only; the screen that opened it owns
  /// it. Later loads reopen the reference like any other library file.
  final _handedOver = <Uri, SelectedFile>{};

  /// Handed-over selections already used. A Haven file, and some from other
  /// apps, cannot be opened again by their reference, so playing one again
  /// falls back to what it came with.
  final _used = <Uri, SelectedFile>{};
  final _unavailable = <int>{};
  int _consecutiveFailures = 0;

  // Listening accounting for the current track.
  Duration _listened = Duration.zero;
  Duration? _lastPosition;
  bool _counted = false;
  bool _recorded = false;
  DateTime _lastPositionSave = DateTime.fromMillisecondsSinceEpoch(0);

  double _rate = 1;
  double _volume = 100;
  Timer? _sleepTimer;
  DateTime? _sleepAt;
  bool _sleepAfterTrack = false;
  int? _stopAfterEntry;
  Duration? _loopA;
  Duration? _loopB;

  /// A message for the listener about the last failed action, if any.
  String? message;

  // State --------------------------------------------------------------

  bool get active => queue.current != null;

  /// Whether the current file is from Haven.
  bool get private => track?.reference.scheme == SelectedFile.privateScheme;
  AudioTrack? get track => queue.current?.track;
  TrackPlayer? get player => _player;
  PlaybackStatus? get status => _player?.status;
  PlayerState get state {
    final player = _player;
    if (player != null) return player.state;
    if (_waiting case (final id, final position) when id == queue.current?.id) {
      return PlayerState(
        position: position,
        duration: track?.duration ?? Duration.zero,
      );
    }
    return const PlayerState();
  }

  /// True while a restored queue is waiting for Play. Nothing is loaded, so
  /// there is no notification and no audio focus.
  bool get waiting => _player == null && _waiting != null && !_opening;
  bool get playing => state.playing;

  /// True only while a track is being opened. A session left without a
  /// player, for example after removing the last queued track, is idle.
  bool get loading => _opening || _player?.status == PlaybackStatus.loading;

  /// Whether playback is about to go on by itself although nothing is playing
  /// this instant: the sound settings of a new track are being applied, or a
  /// track just ended and the next one is being chosen.
  bool get continuing =>
      _completing || (_starting != null && identical(_starting, _player));
  TrackPlayer? _starting;
  bool _completing = false;
  bool _opening = false;
  double get rate => _rate;
  double get volume => _volume;
  bool get shuffle => queue.shuffled;
  QueueRepeat get repeat => queue.repeat;
  bool get hasNext => queue.manualNext != null;
  bool get hasPrevious => queue.manualPrevious != null || active;
  DateTime? get sleepAt => _sleepAt;
  bool get sleepAfterTrack => _sleepAfterTrack;

  /// Start and end of the section repeated by A–B repeat, or null.
  Duration? get loopA => _loopA;
  Duration? get loopB => _loopB;

  /// Whether a section is repeating (both points are set).
  bool get looping => _loopA != null && _loopB != null;

  /// The queue entry playback stops after, when one was marked with
  /// [stopAfterEntry]. It is cleared once playback stops there.
  int? get stopAfterEntryId => _stopAfterEntry;
  bool get sleepTimerActive => _sleepAt != null || _sleepAfterTrack;

  /// Whether the queue entry with [id] could not be opened or decoded.
  bool unavailable(int id) => _unavailable.contains(id);

  /// The engine's title and artist when the library has no tags, for example
  /// for a file opened through Android's picker.
  String get title {
    final current = track;
    if (current == null) return '';
    if (current.tags.title == null) {
      final engineTitle = _player?.title;
      if (engineTitle != null && engineTitle.trim().isNotEmpty) {
        return engineTitle;
      }
    }
    return current.title;
  }

  String get artist {
    final current = track;
    if (current == null) return '';
    if (current.tags.artist == null) {
      final engineArtist = _player?.artist;
      if (engineArtist != null && engineArtist.trim().isNotEmpty) {
        return engineArtist;
      }
    }
    return current.artist;
  }

  // Starting playback ----------------------------------------------------

  /// Replaces the queue with [tracks] and plays the one at [start].
  ///
  /// Choosing a track in a list makes that list the queue, which is what most
  /// listeners expect. Use [playNext] or [addToQueue] to extend it instead.
  Future<void> playTracks(
    List<AudioTrack> tracks, {
    int? start,
    bool shuffle = false,
    String? sourceLabel,
  }) async {
    if (tracks.isEmpty) return;
    // A file chosen on its own, or tapped in a list; not the start of Play all.
    final tapped = tracks.length == 1 ? 0 : start;
    if (tapped != null && await _openAsClip(tracks[tapped])) return;
    queue.replace(
      tracks,
      start: start,
      shuffle: shuffle,
      sourceLabel: sourceLabel,
    );
    final references = {for (final track in tracks) track.reference};
    _handedOver.removeWhere((reference, _) => !references.contains(reference));
    _used.removeWhere((reference, _) => !references.contains(reference));
    _unavailable.clear();
    _consecutiveFailures = 0;
    await _load(autoplay: true);
  }

  /// Shows a chosen AMR or MIDI file in its own player. The queue stays as it
  /// was, paused.
  Future<bool> _openAsClip(AudioTrack chosen) async {
    final open = openClip;
    final kind = clipKindOf(chosen.details);
    if (open == null || kind == null) return false;
    SelectedFile? selection;
    try {
      selection = await _open(chosen);
    } on Exception {
      selection = null;
    }
    if (selection == null) return false;
    await coordinator?.claim(MediaKind.audio);
    await pause();
    unawaited(
      open(selection, kind).whenComplete(() => _releaseSelection(selection)),
    );
    return true;
  }

  /// Puts back a queue from an earlier session, paused and not loaded.
  void restore(
    List<AudioTrack> tracks, {
    required int index,
    required Duration position,
    List<int>? original,
    QueueRepeat repeat = QueueRepeat.off,
    String? sourceLabel,
  }) {
    if (tracks.isEmpty || active) return;
    queue.restore(
      tracks,
      index: index,
      original: original,
      repeat: repeat,
      sourceLabel: sourceLabel,
    );
    _waiting = (queue.current!.id, position);
    _notify();
  }

  /// Plays a file handed over by a viewer, the picker or Open with. The
  /// selection is used directly because it may not be reopenable later.
  ///
  /// It joins the queue after the current song and plays: opening one sound
  /// never throws a queue away. A Haven file plays alone, so that nothing of
  /// it is left in a queue once Haven locks.
  Future<void> playSelection(SelectedFile selection) async {
    final reference =
        selection.reference ??
        Uri(
          scheme: selection.private
              ? SelectedFile.privateScheme
              : 'porta-selection',
          path: '${DateTime.now().microsecondsSinceEpoch}',
        );
    final current = track;
    if (current != null && current.reference == reference && _player != null) {
      if (!playing) await play();
      return;
    }
    _handedOver[reference] = selection;
    final opened = AudioTrack(reference: reference, details: selection.details);
    if (queue.isEmpty || selection.private || private) {
      await playTracks([opened]);
      return;
    }
    var at = queue.entries.indexWhere(
      (entry) => entry.track.reference == reference,
    );
    if (at < 0) {
      queue.playNext([opened]);
      at = queue.index + 1;
    }
    _unavailable.clear();
    _consecutiveFailures = 0;
    await jumpTo(at);
  }

  /// Inserts [tracks] after the current track. Starts playback when idle.
  Future<void> playNext(List<AudioTrack> tracks) async {
    if (tracks.isEmpty) return;
    final idle = !active;
    queue.playNext(tracks);
    if (idle) {
      await _load(autoplay: true);
    } else {
      _notify();
    }
  }

  /// Adds [tracks] to the end of the queue. Starts playback when idle.
  Future<void> addToQueue(List<AudioTrack> tracks) async {
    if (tracks.isEmpty) return;
    final idle = !active;
    queue.append(tracks);
    if (idle) {
      await _load(autoplay: true);
    } else {
      _notify();
    }
  }

  // Transport ------------------------------------------------------------

  Future<void> play() async {
    final player = _player;
    if (player == null) {
      if (active) await _load(autoplay: true);
      return;
    }
    if (player.status == PlaybackStatus.loading) {
      _playWhenReady = true;
      return;
    }
    if (player.status == PlaybackStatus.failed) {
      await _load(autoplay: true);
      return;
    }
    if (player.status == PlaybackStatus.ended) {
      // Playing a finished track starts it again: a new playback that can
      // count once more and finish (and advance) again.
      _ended = false;
      _resetAccounting();
    }
    await coordinator?.claim(MediaKind.audio);
    coordinator?.resumedByUser(MediaKind.audio);
    await player.play();
  }

  Future<void> pause() async {
    _playWhenReady = false;
    await _cancelFade(restoreVolume: true);
    await _player?.pause();
    _savePosition(force: true);
  }

  Future<void> togglePlay() => playing ? pause() : play();

  Future<void> seek(Duration position) async {
    await _cancelFade(restoreVolume: true);
    if (waiting) {
      _waiting = (_waiting!.$1, position);
      _notify();
    }
    await _player?.seek(position);
    _lastPosition = null;
  }

  /// Sets the start of the repeated section at the current position. A later
  /// end that is no longer after it is cleared.
  Future<void> setLoopA() async {
    _loopA = state.position;
    if (_loopB != null && _loopB! <= _loopA!) _loopB = null;
    await _applyLoop();
  }

  /// Sets the end of the repeated section at the current position. Returns
  /// false, and changes nothing, when there is no start or the end would not be
  /// after it.
  Future<bool> setLoopB() async {
    final position = state.position;
    final a = _loopA;
    if (a == null || position <= a) return false;
    _loopB = position;
    await _applyLoop();
    // The engine only repeats a section it has not already played past, and
    // the end was just set at the playing position, so begin the repeat from
    // its start now.
    await seek(a);
    return true;
  }

  Future<void> clearLoop() async {
    if (_loopA == null && _loopB == null) return;
    _loopA = null;
    _loopB = null;
    await _applyLoop();
  }

  /// The engine repeats the section itself, so no seek is made per loop.
  Future<void> _applyLoop() async {
    final player = _player;
    if (player != null) {
      try {
        await player.setProperty('ab-loop-a', _seconds(_loopA));
        await player.setProperty('ab-loop-b', _seconds(_loopB));
      } on Object {
        // An engine without the property just plays on.
      }
    }
    _notify();
  }

  static String _seconds(Duration? value) =>
      value == null ? 'no' : (value.inMilliseconds / 1000).toStringAsFixed(3);

  /// Seeks by [offset] from the current position, within the track.
  Future<void> seekBy(Duration offset) async {
    final current = state;
    var target = current.position + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (current.duration > Duration.zero && target > current.duration) {
      target = current.duration;
    }
    await seek(target);
  }

  Future<void> next() async {
    final index = queue.manualNext;
    if (index == null) return;
    queue.jump(index);
    await _load(autoplay: true);
  }

  /// Restarts the track when more than three seconds have played, as most
  /// players do. Otherwise moves to the previous track.
  Future<void> previous() async {
    if (state.position > const Duration(seconds: 3) ||
        queue.manualPrevious == null) {
      await seek(Duration.zero);
      return;
    }
    queue.jump(queue.manualPrevious!);
    await _load(autoplay: true);
  }

  Future<void> jumpTo(int index) async {
    if (!queue.jump(index)) return;
    await _load(autoplay: true);
  }

  Future<void> setShuffle(bool enabled) async {
    queue.setShuffle(enabled);
    _notify();
  }

  void cycleRepeat() => setRepeat(queue.repeat.next);

  void setRepeat(QueueRepeat mode) {
    queue.repeat = mode;
    _notify();
  }

  Future<void> setRate(double value) async {
    _rate = value.clamp(minPlaybackSpeed, maxPlaybackSpeed);
    _settingsStamp++;
    await _player?.setRate(_rate);
    _notify();
  }

  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 100.0);
    _settingsStamp++;
    if (_fadeTimer == null) {
      await _player?.setVolume(_volume);
    }
    _notify();
  }

  /// Stops playback, clears the queue and releases the file.
  Future<void> stop() async {
    _token++;
    _opening = false;
    _waiting = null;
    cancelSleepTimer();
    await _release();
    queue.clear();
    _unavailable.clear();
    _handedOver.clear();
    _used.clear();
    message = null;
    await coordinator?.release(MediaKind.audio);
    _notify();
  }

  // Queue editing ----------------------------------------------------------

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
      // Nothing followed the removed track, so playback stops here.
      _token++;
      _opening = false;
      await _release();
      await coordinator?.release(MediaKind.audio);
      _notify();
    } else {
      await _load(autoplay: playing);
    }
  }

  /// Takes every copy of the file at [reference] out of the queue, for example
  /// after it was moved to the bin. When it is playing, the next song starts.
  Future<void> removeTrack(Uri reference) async {
    for (var i = queue.length - 1; i >= 0; i--) {
      if (queue.entries[i].track.reference == reference) await removeAt(i);
    }
  }

  /// Points queued copies of a renamed or moved file at its new place, as
  /// [listed] in the library when it is there. What is playing keeps playing.
  void trackMoved(Uri from, Uri to, {AudioTrack? listed}) {
    // A selection handed over still names the old place.
    _handedOver.remove(from);
    _used.remove(from);
    for (final entry in queue.entries) {
      if (entry.track.reference != from) continue;
      queue.replaceWhere(
        (track) => track.reference == from,
        listed ?? entry.track.movedTo(to),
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

  /// Removes only contiguous explicitly queued "Next in queue" entries.
  void clearNextQueued() {
    queue.clearNextQueued();
    _notify();
  }

  /// Updates queued copies of a track, for example after its tags load.
  void refreshTrack(AudioTrack track) {
    final current = this.track;
    queue.updateTrack(track);
    if (current != null && current == track) _notify();
  }

  // Sleep timer -----------------------------------------------------------

  /// Pauses playback after [duration]. The timer runs in the application
  /// process, which Android keeps alive while background playback is active.
  void setSleepTimer(Duration duration) {
    cancelSleepTimer();
    _sleepAt = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, _sleep);
    _notify();
  }

  /// Pauses when the current track finishes.
  void sleepAfterCurrentTrack() {
    cancelSleepTimer();
    _sleepAfterTrack = true;
    _notify();
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    final changed = sleepTimerActive || _stopAfterEntry != null;
    _sleepAt = null;
    _sleepAfterTrack = false;
    _stopAfterEntry = null;
    if (changed) _notify();
  }

  /// Marks the queue entry [id] as the one playback stops after, or clears the
  /// mark when it is already set there. Other entries play on as usual until
  /// that one finishes; skipping past it does not stop anything.
  void stopAfterEntry(int id) {
    _stopAfterEntry = _stopAfterEntry == id ? null : id;
    _notify();
  }

  void _sleep() {
    _sleepTimer = null;
    _sleepAt = null;
    unawaited(pause());
    _notify();
  }

  // Lifecycle -------------------------------------------------------------

  /// Forwards foreground changes to players that do not play in background.
  void setForeground(bool foreground) {
    _foreground = foreground;
    _player?.setForeground(foreground);
    _prepared?.player.setForeground(foreground);
  }

  Future<void> _load({required bool autoplay}) async {
    final token = ++_token;
    _pendingFadeDuration = null;
    await _release();
    _crossfadeStarted = false;
    final entry = queue.current;
    if (entry == null || token != _token) {
      _notify();
      return;
    }
    await _openEntry(entry, token: token, autoplay: autoplay);
  }

  Future<void> _openEntry(
    QueueEntry<AudioTrack> entry, {
    required int token,
    required bool autoplay,
  }) async {
    message = null;
    _loopA = null;
    _loopB = null;
    _playWhenReady = autoplay;
    _opening = true;
    _ended = false;
    _reportedDuration = null;
    _resetAccounting();
    _notify();

    var handedOver = _handedOver.remove(entry.track.reference);
    SelectedFile? selection = handedOver;
    try {
      selection ??= await _open(entry.track);
    } on Exception {
      selection = null;
    }
    if (selection == null) {
      selection = handedOver = _used[entry.track.reference];
    } else if (handedOver != null) {
      _used[entry.track.reference] = handedOver;
    }
    if (token != _token) {
      if (handedOver == null) await _releaseSelection(selection);
      return;
    }
    if (selection == null) {
      _opening = false;
      _pendingFadeDuration = null;
      await _releaseOutgoing();
      await _failed(entry.id, 'This file is no longer available.');
      return;
    }
    if (openClip != null && clipKindOf(entry.track.details) != null) {
      // Reached by the queue moving on, not by a tap: it is passed over.
      _opening = false;
      _pendingFadeDuration = null;
      await _releaseOutgoing();
      if (handedOver == null) await _releaseSelection(selection);
      await _failed(entry.id, 'Tap an AMR or MIDI file to hear it.');
      return;
    }
    _selection = selection;
    _opening = false;
    _ownsSelection = handedOver == null;
    final player = _player = _createPlayer(selection);
    player.setForeground(_foreground);
    player.addListener(_onPlayer);
    final saved = store.resumePositions
        ? store.position(entry.track.reference)
        : null;
    final restored = switch (_waiting) {
      (final id, final position) when id == entry.id => position,
      _ => null,
    };
    _waiting = null;
    _resumeAt = restored ?? saved;
    _resumeAnyLength = restored != null;
    await player.open();
  }

  void _resetAccounting() {
    _listened = Duration.zero;
    _lastPosition = null;
    _counted = false;
    _recorded = false;
  }

  Future<void> _failed(int id, String text) async {
    _unavailable.add(id);
    message = text;
    _notify();
    // Skip an unavailable track during continuous playback, but never loop
    // through a queue in which nothing can be played.
    if (_playWhenReady && ++_consecutiveFailures < queue.length) {
      final next = queue.automaticNext;
      if (next != null && next != queue.index) {
        queue.jump(next);
        await _load(autoplay: true);
      }
    }
  }

  void _onPlayer() {
    final player = _player;
    if (player == null) return;
    final entry = queue.current;
    switch (player.status) {
      case PlaybackStatus.ready:
        _consecutiveFailures = 0;
        final duration = player.state.duration;
        if (duration > Duration.zero &&
            entry != null &&
            duration != _reportedDuration) {
          _reportedDuration = duration;
          onDuration?.call(entry.track.reference, duration);
        }
        if (_playWhenReady) {
          _playWhenReady = false;
          _starting = player;
          unawaited(
            _start(player).whenComplete(() {
              if (!identical(_starting, player)) return;
              _starting = null;
              _notify();
            }),
          );
        }
        _account(player.state);
        _maybeCrossfade(player);
        _maybePrepareNext(player);
      // The player is notifying its listeners. Moving to another track
      // disposes it, so that work waits for the notification to finish.
      case PlaybackStatus.ended:
        if (!_ended) {
          _ended = true;
          _completing = true;
          unawaited(
            Future.microtask(_completed).whenComplete(() {
              _completing = false;
              _notify();
            }),
          );
        }
      case PlaybackStatus.failed:
        if (entry != null && !_unavailable.contains(entry.id)) {
          _unavailable.add(entry.id);
          final text = player.error ?? 'This file can’t be played.';
          unawaited(Future.microtask(() => _failed(entry.id, text)));
        }
      case PlaybackStatus.loading:
        break;
    }
    _notify();
  }

  Future<void> _start(TrackPlayer player) async {
    if (_rate != 1) await player.setRate(_rate);
    final pendingFade = _pendingFadeDuration;
    _pendingFadeDuration = null;
    final fadeOutgoing = pendingFade != null && _outgoingPlayer != null;
    if (fadeOutgoing) {
      await player.setVolume(0);
    } else if (_volume != 100) {
      await player.setVolume(_volume);
    }
    // Each track has its own engine session, so the sound settings are
    // applied again to every new one.
    await _applyEffects(player);
    await _applyReplayGain(player);
    final resume = _resumeAt;
    _resumeAt = null;
    final duration = player.state.duration;
    if (resume != null &&
        (_resumeAnyLength || duration >= longFormDuration) &&
        resume < duration - const Duration(seconds: 5)) {
      await player.seek(resume);
    }
    if (player != _player) return;
    await coordinator?.claim(MediaKind.audio);
    if (player == _player) {
      await player.play();
      if (fadeOutgoing && _outgoingPlayer != null) {
        _runFade(player, _outgoingPlayer!, pendingFade);
      }
    }
  }

  void _maybeCrossfade(TrackPlayer player) {
    final fadeSeconds = store.crossfadeSeconds;
    if (fadeSeconds <= 0 ||
        _crossfadeStarted ||
        _fadeTimer != null ||
        _sleepAfterTrack ||
        (_stopAfterEntry != null && _stopAfterEntry == queue.current?.id) ||
        !player.state.playing) {
      return;
    }
    final total = player.state.duration;
    final pos = player.state.position;
    if (total < Duration(seconds: fadeSeconds * 2 + 2) ||
        pos < const Duration(seconds: 1)) {
      return;
    }
    final remaining = total - pos;
    if (remaining > Duration(seconds: fadeSeconds)) return;
    final nextIndex = queue.automaticNext;
    if (nextIndex == null) return;
    final currentTrack = track;
    final nextTrack = queue.entries[nextIndex].track;
    if (currentTrack?.isVideo == true || nextTrack.isVideo) return;
    final capped = remaining < const Duration(milliseconds: 500)
        ? const Duration(milliseconds: 500)
        : remaining;
    _crossfadeStarted = true;
    unawaited(_beginCrossfade(nextIndex, capped));
  }

  Future<void> _beginCrossfade(int nextIndex, Duration fadeDuration) async {
    final outgoing = _player;
    if (outgoing == null) return;
    final currentTrack = track;
    if (currentTrack != null) {
      if (!_recorded) _recordHistory(currentTrack);
      if (!_counted && _listened > Duration.zero) {
        _counted = true;
        if (_isLibraryTrack(currentTrack)) {
          store.countPlay(currentTrack.reference);
          store.addListening(currentTrack, Duration.zero, play: true);
        }
      }
      if (_isLibraryTrack(currentTrack) &&
          store.position(currentTrack.reference) != null) {
        unawaited(
          store
              .savePosition(currentTrack.reference, null)
              .catchError((Object _) {}),
        );
      }
    }
    final token = ++_token;
    _discardPrepared();
    await _cancelFade(restoreVolume: false);
    outgoing.removeListener(_onPlayer);
    _outgoingPlayer = outgoing;
    _outgoingSelection = _ownsSelection ? _selection : null;
    _ownsOutgoingSelection = _ownsSelection && _outgoingSelection != null;
    _player = null;
    _selection = null;
    _ownsSelection = false;
    _playWhenReady = false;
    _crossfadeStarted = false;
    _pendingFadeDuration = fadeDuration;
    queue.jump(nextIndex);
    final entry = queue.current;
    if (entry == null || token != _token) {
      await _releaseOutgoing();
      _notify();
      return;
    }
    await _openEntry(entry, token: token, autoplay: true);
  }

  void _runFade(TrackPlayer incoming, TrackPlayer outgoing, Duration duration) {
    _fadeTimer?.cancel();
    const stepMs = 50;
    final totalMs = math.max(stepMs, duration.inMilliseconds);
    _fadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      if (_disposed || _player != incoming || _outgoingPlayer != outgoing) {
        timer.cancel();
        if (_fadeTimer == timer) _fadeTimer = null;
        return;
      }
      final t = ((timer.tick * stepMs) / totalMs).clamp(0.0, 1.0);
      final inGain = math.sin(t * math.pi / 2);
      final outGain = math.cos(t * math.pi / 2);
      unawaited(incoming.setVolume((_volume * inGain).clamp(0.0, 100.0)));
      if (outgoing.status == PlaybackStatus.ready) {
        unawaited(outgoing.setVolume((_volume * outGain).clamp(0.0, 100.0)));
      }
      if (t >= 1.0 || outgoing.status == PlaybackStatus.ended) {
        timer.cancel();
        if (_fadeTimer == timer) _fadeTimer = null;
        unawaited(incoming.setVolume(_volume));
        unawaited(_releaseOutgoing());
      }
    });
  }

  Future<void> _cancelFade({required bool restoreVolume}) async {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _pendingFadeDuration = null;
    if (restoreVolume && _player != null) {
      await _player!.setVolume(_volume);
    }
    await _releaseOutgoing();
  }

  Future<void> _releaseOutgoing() async {
    final outgoing = _outgoingPlayer;
    final selection = _ownsOutgoingSelection ? _outgoingSelection : null;
    _outgoingPlayer = null;
    _outgoingSelection = null;
    _ownsOutgoingSelection = false;
    if (outgoing != null) {
      outgoing.removeListener(_onPlayer);
      outgoing.dispose();
      await outgoing.closed;
    }
    await _releaseSelection(selection);
  }

  /// Counts listening time from position updates. Jumps from seeking are
  /// ignored, so seeking to the end does not count as a complete listen.
  ///
  /// The rule: a track is added to Recently played after 10 seconds of
  /// listening (or when a shorter track finishes) and counts as one play
  /// after 30 seconds, or half of it when that is shorter. Each new playback,
  /// including each repeat, counts once.
  void _account(PlayerState state) {
    final position = state.position;
    final last = _lastPosition;
    _lastPosition = position;
    if (!state.playing || last == null) return;
    final delta = position - last;
    if (delta <= Duration.zero || delta > const Duration(seconds: 3)) return;
    _listened += delta;
    final current = track;
    if (current == null) return;
    if (_isLibraryTrack(current)) store.addListening(current, delta);
    if (!_recorded && _listened >= const Duration(seconds: 10)) {
      _recordHistory(current);
    }
    if (!_counted && _listened >= playThreshold(state.duration)) {
      _counted = true;
      if (_isLibraryTrack(current)) {
        store.countPlay(current.reference);
        store.addListening(current, Duration.zero, play: true);
      }
    }
    _savePosition();
  }

  /// Listening needed before a play counts: 30 seconds, or half the track
  /// when that is shorter. Unknown durations use 30 seconds.
  static Duration playThreshold(Duration duration) {
    const limit = Duration(seconds: 30);
    if (duration <= Duration.zero) return limit;
    final half = duration ~/ 2;
    return half < limit ? half : limit;
  }

  // Sound effects ----------------------------------------------------------

  EffectsStatus _effectsStatus = EffectsStatus.idle;

  /// Whether the engine currently applies the equalizer and effects.
  EffectsStatus get effectsStatus => _effectsStatus;

  /// Saves [effects] and applies them to the playing track straight away.
  Future<void> setEffects(AudioEffects effects) async {
    _settingsStamp++;
    await store.setEffects(effects);
    final player = _player;
    if (player != null && player.status == PlaybackStatus.ready) {
      await _applyEffects(player);
    }
    _notify();
  }

  /// Saves the volume boost (100 to 200 percent) and applies it to the
  /// playing track straight away.
  /// Turns gapless playback on or off. Off drops any track made ready ahead.
  Future<void> setGapless(bool value) async {
    await store.setGapless(value);
    if (!value) _discardPrepared();
    _notify();
  }

  Future<void> setVolumeBoost(int percent) async {
    _settingsStamp++;
    await store.setVolumeBoost(percent);
    final player = _player;
    if (player != null && player.status == PlaybackStatus.ready) {
      await _applyEffects(player);
    }
    _notify();
  }

  Future<void> setReplayGain(ReplayGainMode mode, {double? preampDb}) async {
    _settingsStamp++;
    await store.setReplayGain(mode, preampDb: preampDb);
    final player = _player;
    if (player != null && player.status == PlaybackStatus.ready) {
      await _applyReplayGain(player);
    }
    _notify();
  }

  Future<void> _applyReplayGain(TrackPlayer player) async {
    try {
      await player.setProperty('replaygain', store.replayGain.mpvValue);
      await player.setProperty(
        'replaygain-preamp',
        store.replayGainPreampDb.toStringAsFixed(1),
      );
      await player.setProperty('replaygain-clip', 'no');
    } on Object {
      // Unsupported ReplayGain properties never interrupt playback.
    }
  }

  /// Sends the filter chain to the engine and reads it back. A build of the
  /// engine without these filters rejects the chain, which is reported as
  /// unsupported instead of pretending the sound changed.
  Future<void> _applyEffects(TrackPlayer player) async {
    final chain = effectsChain(store.effects, boostPercent: store.volumeBoost);
    var rejected = false;
    try {
      await player.setProperty('af', chain);
    } on Object {
      // Never let effects stop playback; the status below reports it.
      rejected = true;
    }
    if (player != _player) return;
    if (chain.isEmpty && !rejected) {
      _effectsStatus = EffectsStatus.bypassed;
    } else if (rejected) {
      _effectsStatus = EffectsStatus.unsupported;
    } else {
      final active = await player.property('af');
      _effectsStatus = active != null && active.contains('lavfi')
          ? EffectsStatus.applied
          : EffectsStatus.unsupported;
    }
    _notify();
  }

  bool _isLibraryTrack(AudioTrack track) =>
      track.reference.scheme == 'file' || track.reference.scheme == 'content';

  void _recordHistory(AudioTrack track) {
    _recorded = true;
    if (!_isLibraryTrack(track)) return;
    unawaited(store.recordHistory(track.libraryFile).catchError((Object _) {}));
  }

  void _savePosition({bool force = false}) {
    final current = track;
    final state = this.state;
    if (current == null ||
        !_isLibraryTrack(current) ||
        !store.resumePositions ||
        state.duration < longFormDuration) {
      return;
    }
    final now = DateTime.now();
    if (!force &&
        now.difference(_lastPositionSave) < const Duration(seconds: 15)) {
      return;
    }
    _lastPositionSave = now;
    unawaited(
      store
          .savePosition(current.reference, state.position)
          .catchError((Object _) {}),
    );
  }

  Future<void> _completed() async {
    final current = track;
    if (current == null) return;
    if (!_recorded) _recordHistory(current);
    if (!_counted && _listened > Duration.zero) {
      _counted = true;
      if (_isLibraryTrack(current)) {
        store.countPlay(current.reference);
        store.addListening(current, Duration.zero, play: true);
      }
    }
    if (_isLibraryTrack(current) && store.position(current.reference) != null) {
      unawaited(
        store.savePosition(current.reference, null).catchError((Object _) {}),
      );
    }
    final stopHere =
        _stopAfterEntry != null && _stopAfterEntry == queue.current?.id;
    if (_sleepAfterTrack || stopHere) {
      _discardPrepared();
      _sleepAfterTrack = false;
      if (stopHere) _stopAfterEntry = null;
      _notify();
      return;
    }
    final next = queue.automaticNext;
    if (next == null) {
      _discardPrepared();
      return;
    }
    final prepared = _prepared;
    if (prepared != null &&
        store.gapless &&
        prepared.entryId == queue.entries[next].id &&
        prepared.player.status == PlaybackStatus.ready &&
        store.position(queue.entries[next].track.reference) == null) {
      await _handOver(prepared, next);
      return;
    }
    queue.jump(next);
    await _load(autoplay: true);
  }

  /// Whether the next track should be made ready now: gapless is on, crossfade
  /// (which has its own overlap) is off, and the current track is nearly over.
  void _maybePrepareNext(TrackPlayer player) {
    if (!store.gapless ||
        store.crossfadeSeconds > 0 ||
        _prepared != null ||
        _preparing ||
        _sleepAfterTrack ||
        _outgoingPlayer != null ||
        !player.state.playing) {
      return;
    }
    final total = player.state.duration;
    final remaining = total - player.state.position;
    if (total < const Duration(seconds: 12) ||
        remaining > const Duration(seconds: 8)) {
      return;
    }
    final nextIndex = queue.automaticNext;
    if (nextIndex == null) return;
    final entry = queue.current;
    if (entry == null || _stopAfterEntry == entry.id) return;
    final next = queue.entries[nextIndex];
    if (track?.isVideo == true ||
        next.track.isVideo ||
        openClip != null && clipKindOf(next.track.details) != null ||
        _handedOver.containsKey(next.track.reference) ||
        store.position(next.track.reference) != null) {
      return;
    }
    _preparing = true;
    unawaited(_prepareNext(next));
  }

  Future<void> _prepareNext(QueueEntry<AudioTrack> next) async {
    final generation = _prepareGeneration;
    SelectedFile? selection;
    try {
      selection = await _open(next.track);
    } on Exception {
      selection = null;
    }
    if (generation != _prepareGeneration || _disposed || selection == null) {
      await _releaseSelection(selection);
      if (generation == _prepareGeneration) _preparing = false;
      return;
    }
    final player = _createPlayer(selection);
    player.setForeground(_foreground);
    final prepared = _PreparedNext(next.id, player, selection);
    prepared.stamp = _settingsStamp;
    prepared.listener = () {
      if (prepared.configured || player.status != PlaybackStatus.ready) return;
      prepared.configured = true;
      unawaited(_configureEngine(player));
    };
    player.addListener(prepared.listener);
    _prepared = prepared;
    _preparing = false;
    try {
      await player.open();
    } on Object {
      // A track that cannot open is found out when its turn comes.
    }
  }

  Future<void> _configureEngine(TrackPlayer player) async {
    if (_rate != 1) await player.setRate(_rate);
    if (_volume != 100) await player.setVolume(_volume);
    await _applyEffects(player);
    await _applyReplayGain(player);
  }

  void _discardPrepared() {
    _prepareGeneration++;
    _preparing = false;
    final prepared = _prepared;
    _prepared = null;
    if (prepared == null) return;
    prepared.player.removeListener(prepared.listener);
    prepared.player.dispose();
    unawaited(
      prepared.player.closed.then((_) => _releaseSelection(prepared.selection)),
    );
  }

  /// Moves on to [prepared], which is already open, so the next track starts
  /// at once instead of after loading.
  Future<void> _handOver(_PreparedNext prepared, int nextIndex) async {
    _prepared = null;
    _prepareGeneration++;
    _preparing = false;
    final token = ++_token;
    queue.jump(nextIndex);
    final old = _player;
    final oldSelection = _ownsSelection ? _selection : null;
    final player = prepared.player;
    player.removeListener(prepared.listener);
    _player = player;
    _selection = prepared.selection;
    _ownsSelection = true;
    _opening = false;
    _ended = false;
    _playWhenReady = false;
    _reportedDuration = null;
    _resumeAt = null;
    _loopA = null;
    _loopB = null;
    message = null;
    _resetAccounting();
    if (old != null) {
      old.removeListener(_onPlayer);
      old.dispose();
      unawaited(old.closed.then((_) => _releaseSelection(oldSelection)));
    } else {
      unawaited(_releaseSelection(oldSelection));
    }
    if (prepared.stamp != _settingsStamp) await _configureEngine(player);
    if (token != _token || player != _player) return;
    player.addListener(_onPlayer);
    await player.play();
    _onPlayer();
  }

  Future<void> _release() async {
    _discardPrepared();
    _savePosition(force: true);
    await _cancelFade(restoreVolume: false);
    final player = _player;
    final selection = _ownsSelection ? _selection : null;
    _player = null;
    _selection = null;
    _ownsSelection = false;
    _playWhenReady = false;
    if (player != null) {
      player.removeListener(_onPlayer);
      player.dispose();
      await player.closed;
    }
    await _releaseSelection(selection);
  }

  Future<void> _releaseSelection(SelectedFile? selection) async {
    if (selection == null) return;
    try {
      await selection.releaseSelection?.call();
    } on Exception {
      // The platform may already have released it.
    }
  }

  void _notify() {
    if (_disposed) return;
    final entry = queue.current;
    current.value = NowPlaying(
      id: entry?.id,
      reference: entry?.track.reference,
      playing: playing,
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _discardPrepared();
    current.dispose();
    _token++;
    _sleepTimer?.cancel();
    _fadeTimer?.cancel();
    _savePosition(force: true);
    final outgoing = _outgoingPlayer;
    final outgoingSelection = _ownsOutgoingSelection
        ? _outgoingSelection
        : null;
    final player = _player;
    final selection = _ownsSelection ? _selection : null;
    _outgoingPlayer = null;
    _outgoingSelection = null;
    _ownsOutgoingSelection = false;
    _player = null;
    _selection = null;
    _ownsSelection = false;
    _playWhenReady = false;
    if (outgoing != null) {
      outgoing.removeListener(_onPlayer);
      outgoing.dispose();
    }
    if (player != null) {
      player.removeListener(_onPlayer);
      player.dispose();
    }
    unawaited(_releaseAfterClose(outgoing, outgoingSelection));
    unawaited(_releaseAfterClose(player, selection));
    coordinator?.unregister(MediaKind.audio);
    super.dispose();
  }

  Future<void> _releaseAfterClose(
    TrackPlayer? player,
    SelectedFile? selection,
  ) async {
    if (player != null) {
      try {
        await player.closed;
      } on Exception {
        // The platform may already have closed it.
      }
    }
    await _releaseSelection(selection);
  }
}

/// The current queue entry and whether it is playing.
@immutable
class NowPlaying {
  const NowPlaying({this.id, this.reference, this.playing = false});

  final int? id;
  final Uri? reference;
  final bool playing;

  @override
  bool operator ==(Object other) =>
      other is NowPlaying &&
      other.id == id &&
      other.reference == reference &&
      other.playing == playing;

  @override
  int get hashCode => Object.hash(id, reference, playing);
}

/// The next track's player, made ready ahead of time for gapless playback.
class _PreparedNext {
  _PreparedNext(this.entryId, this.player, this.selection);

  final int entryId;
  final TrackPlayer player;
  final SelectedFile selection;
  bool configured = false;
  int stamp = 0;
  late VoidCallback listener;
}
