import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/media/playback_session.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/playback/video_session.dart';

/// A video session that follows the [VideoSession] contract without libmpv.
class FakeVideoSession extends ChangeNotifier implements VideoSession {
  FakeVideoSession(
    this.file,
    this.decoder, {
    this.duration = const Duration(minutes: 20),
    this.failToDecode = false,
    Map<String, String>? properties,
  }) : properties = properties ?? {};

  final SelectedFile file;
  @override
  final DecoderMode decoder;
  final Duration duration;
  final bool failToDecode;
  final Map<String, String> properties;
  final commands = <List<String>>[];
  final seeks = <Duration>[];
  final secondSubtitles = <String>[];
  final subtitles = <String>[];
  bool disposed = false;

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
  VideoController? get surface => null;

  @override
  Future<void> open() async {
    await Future<void>.delayed(Duration.zero);
    if (failToDecode) {
      status = PlaybackStatus.failed;
      error = 'Porta could not decode this file.';
    } else {
      status = PlaybackStatus.ready;
      state = state.copyWith(duration: duration, width: 1920, height: 1080);
    }
    notifyListeners();
  }

  @override
  Future<void> play() async {
    // Playing an ended video replays it, as the engine reloads the file.
    if (status == PlaybackStatus.ended) status = PlaybackStatus.ready;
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

  /// Moves playback forward as the engine's position stream would.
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
  Future<void> setRate(double value) async =>
      state = state.copyWith(rate: value);

  @override
  Future<void> setVolume(double value) async =>
      state = state.copyWith(volume: value);

  @override
  void setForeground(bool foreground) {}

  @override
  Future<String?> property(String name) async => properties[name];

  @override
  Future<void> setProperty(String name, String value) async =>
      properties[name] = value;

  @override
  Future<void> command(List<String> arguments) async => commands.add(arguments);

  @override
  Future<Uint8List?> captureFrame() async => Uint8List(4);

  @override
  Future<void> selectAudioTrack(AudioTrack track) async =>
      state = state.copyWith(track: state.track.copyWith(audio: track));

  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) async =>
      state = state.copyWith(track: state.track.copyWith(subtitle: track));

  @override
  Future<void> loadExternalSubtitle(
    SelectedFile selection, {
    bool second = false,
  }) async =>
      (second ? secondSubtitles : subtitles).add(selection.details.name);

  @override
  Future<void> get closed async {}

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
