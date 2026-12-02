import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' show PlayerState;
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/media/playback_session.dart';

/// A player that follows the [TrackPlayer] contract without a native engine.
class FakePlayer extends ChangeNotifier implements TrackPlayer {
  FakePlayer(
    this.file, {
    this.duration = const Duration(minutes: 3),
    this.fail = false,
  });

  final SelectedFile file;
  final Duration duration;
  final bool fail;
  bool disposed = false;
  final seeks = <Duration>[];

  @override
  PlaybackStatus status = PlaybackStatus.loading;
  @override
  String? error;
  @override
  String? title;
  @override
  String? artist;
  @override
  PlayerState state = const PlayerState();

  @override
  Future<void> open() async {
    await Future<void>.delayed(Duration.zero);
    if (fail) {
      status = PlaybackStatus.failed;
      error = 'Damaged file.';
    } else {
      status = PlaybackStatus.ready;
      state = state.copyWith(duration: duration);
    }
    notifyListeners();
  }

  @override
  Future<void> play() async {
    if (status == PlaybackStatus.ended) {
      // Like the real session, a finished track starts again.
      status = PlaybackStatus.ready;
      state = state.copyWith(position: Duration.zero);
    }
    state = state.copyWith(playing: true);
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(playing: false);
    notifyListeners();
  }

  @override
  Future<void> togglePlay() => state.playing ? pause() : play();

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    state = state.copyWith(position: position);
    notifyListeners();
  }

  @override
  Future<void> setRate(double value) async {
    state = state.copyWith(rate: value);
  }

  @override
  Future<void> setVolume(double value) async {
    state = state.copyWith(volume: value);
  }

  /// Engine properties set through [setProperty], such as `af`.
  final properties = <String, String>{};

  /// When true, the engine rejects audio filters, like a build without them.
  bool rejectFilters = false;

  /// When true, setting audio filters throws, as an engine error would.
  bool throwOnFilters = false;

  @override
  Future<String?> property(String name) async => properties[name];

  @override
  Future<void> setProperty(String name, String value) async {
    if (name == 'af' && throwOnFilters) throw StateError('filter rejected');
    if (name == 'af' && rejectFilters && value.isNotEmpty) return;
    properties[name] = value;
  }

  @override
  void setForeground(bool foreground) {}

  /// Advances playback as the engine's position stream would.
  void advance(Duration by) {
    state = state.copyWith(position: state.position + by);
    notifyListeners();
  }

  void finish() {
    status = PlaybackStatus.ended;
    state = state.copyWith(playing: false);
    notifyListeners();
  }

  @override
  Future<void> get closed async {}

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
