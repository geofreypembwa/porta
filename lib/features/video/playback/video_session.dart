import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../files/file_access.dart';
import '../../media/playback_session.dart';
import '../data/video_store.dart';

/// What the video controller needs from one loaded video. [EngineVideoSession]
/// implements it with libmpv; tests use a fake.
abstract interface class VideoSession implements TrackPlayer {
  /// The texture controller the `Video` widget draws, or null without one.
  VideoController? get surface;

  /// The decoder mode this session was opened with.
  DecoderMode get decoder;

  Future<void> command(List<String> arguments);
  Future<Uint8List?> captureFrame();
  Future<void> selectAudioTrack(AudioTrack track);
  Future<void> selectSubtitleTrack(SubtitleTrack track);
  Future<void> loadExternalSubtitle(
    SelectedFile selection, {
    bool second = false,
  });
}

typedef VideoSessionFactory = VideoSession Function(
  SelectedFile file,
  DecoderMode decoder,
);

/// One libmpv player plus its Flutter texture. The same texture is reused by
/// portrait, fullscreen and picture-in-picture layouts, so changing layout
/// never recreates playback.
class EngineVideoSession implements VideoSession {
  EngineVideoSession(SelectedFile file, this.decoder)
    // The video controller decides when to pause in the background, for
    // example to keep playing in picture-in-picture.
    : _session = PlaybackSession(file, video: true, backgroundAudio: true);

  final PlaybackSession _session;
  @override
  final DecoderMode decoder;
  VideoController? _surface;

  @override
  VideoController? get surface => _surface;

  @override
  Future<void> open() => _session.open(prepare: _prepare);

  Future<void> _prepare(Player player) async {
    // Diagnostic path for emulators whose OpenGL output stays black.
    final mediaCodec =
        Platform.isAndroid &&
        const bool.fromEnvironment('PORTA_ANDROID_MEDIACODEC');
    final software =
        decoder == DecoderMode.software ||
        const bool.fromEnvironment('PORTA_SOFTWARE_VIDEO');
    final controller = _surface = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        vo: mediaCodec ? 'mediacodec_embed' : null,
        enableHardwareAcceleration: mediaCodec || !software,
        hwdec: mediaCodec
            ? 'mediacodec'
            : software
            ? 'no'
            // Automatic keeps media_kit's default (`auto-safe`, or software on
            // emulators). Prefer hardware widens it to every copy-back hardware
            // decoder, which still works with PORTA's texture output.
            : decoder == DecoderMode.hardware
            ? 'auto-copy'
            : null,
      ),
    );
    // The plugin waits for the next frame before it creates the surface. A
    // still screen, such as a clip's cover, draws none unless asked.
    WidgetsBinding.instance.scheduleFrame();
    await controller.platform.future.timeout(const Duration(seconds: 10));
  }

  @override
  PlaybackStatus get status => _session.status;
  @override
  String? get error => _session.error;
  @override
  String? get title => _session.title;
  @override
  String? get artist => _session.artist;
  @override
  PlayerState get state => _session.state;
  @override
  Future<void> play() => _session.play();
  @override
  Future<void> pause() => _session.pause();
  @override
  Future<void> togglePlay() => _session.togglePlay();
  @override
  Future<void> seek(Duration position) => _session.seek(position);
  @override
  Future<void> setRate(double value) => _session.setRate(value);
  @override
  Future<void> setVolume(double value) => _session.setVolume(value);
  @override
  void setForeground(bool foreground) => _session.setForeground(foreground);
  @override
  Future<String?> property(String name) => _session.property(name);
  @override
  Future<void> setProperty(String name, String value) =>
      _session.setProperty(name, value);
  @override
  Future<void> command(List<String> arguments) => _session.command(arguments);
  @override
  Future<Uint8List?> captureFrame() => _session.captureFrame();
  @override
  Future<void> selectAudioTrack(AudioTrack track) =>
      _session.selectAudioTrack(track);
  @override
  Future<void> selectSubtitleTrack(SubtitleTrack track) =>
      _session.selectSubtitleTrack(track);
  @override
  Future<void> loadExternalSubtitle(
    SelectedFile selection, {
    bool second = false,
  }) => _session.loadExternalSubtitle(selection, second: second);
  @override
  void addListener(VoidCallback listener) => _session.addListener(listener);
  @override
  void removeListener(VoidCallback listener) =>
      _session.removeListener(listener);
  @override
  Future<void> get closed => _session.closed;
  @override
  void dispose() => _session.dispose();
}
