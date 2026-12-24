import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../features/audio/audio_services.dart';
import '../features/audio/presentation/now_playing_route.dart';
import '../features/media/media_coordinator.dart';
import '../features/video/presentation/video_player_screen.dart';
import '../features/video/video_services.dart';

/// Opens the player when the playback notification is tapped, over whatever
/// PORTA was showing, so that Back returns there.
class PlaybackTapOpener extends NavigatorObserver {
  PlaybackTapOpener(this._audio, this._video) {
    _taps = _audio.mediaSession?.notificationTaps.listen((_) => open());
  }

  final AudioServices _audio;
  final VideoServices _video;
  StreamSubscription<void>? _taps;
  final _pages = <PageRoute<dynamic>>[];

  /// Does nothing when nothing plays, when the player already shows (also
  /// under one of its own sheets), or for a file from Haven, which is only
  /// brought up from inside Haven.
  void open() {
    final navigator = this.navigator;
    if (navigator == null) return;
    final page = _pages.lastOrNull;
    switch (_audio.mediaSession?.activeKind) {
      case MediaKind.audio when !_audio.controller.private:
        if (page is! NowPlayingRoute) {
          unawaited(navigator.push<void>(NowPlayingRoute()));
        }
      case MediaKind.video when !_video.playback.private:
        if (!VideoPlayerScreen.isOn(page)) {
          unawaited(navigator.push<void>(videoPlayerRoute()));
        }
      case _:
        break;
    }
  }

  void dispose() => unawaited(_taps?.cancel());

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _pages.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _pages.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _pages.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = _pages.indexWhere((page) => page == oldRoute);
    if (at >= 0) _pages.removeAt(at);
    if (newRoute is PageRoute) {
      _pages.insert(at < 0 ? _pages.length : at, newRoute);
    }
  }
}
