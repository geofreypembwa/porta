import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../files/file_access.dart';
import '../../media/playback_session.dart';
import '../../media/video_surface.dart';

/// Audio playback with an inline video surface for a music video.
class MusicVideoSession implements TrackPlayer, VideoSurfaceSource {
  MusicVideoSession(SelectedFile file, {bool Function()? goOnAfterOthers})
    : _session = PlaybackSession(
        file,
        video: true,
        backgroundAudio: true,
        goOnAfterOthers: goOnAfterOthers,
      );

  final PlaybackSession _session;
  VideoController? _surface;

  @override
  VideoController? get surface => _surface;

  @override
  Future<void> open() => _session.open(prepare: _prepare);

  Future<void> _prepare(Player player) async {
    final surface = _surface = VideoController(player);
    await surface.platform.future.timeout(const Duration(seconds: 10));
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
  void addListener(VoidCallback listener) => _session.addListener(listener);
  @override
  void removeListener(VoidCallback listener) =>
      _session.removeListener(listener);
  @override
  Future<void> get closed => _session.closed;
  @override
  void dispose() => _session.dispose();
}
