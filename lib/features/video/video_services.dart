import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bin/bin.dart';
import '../device_library/device_library.dart';
import '../files/system_file_picker.dart';
import '../library/local_library.dart';
import '../media/media_coordinator.dart';
import 'data/video_library.dart';
import 'data/video_platform.dart';
import 'data/video_store.dart';
import 'playback/video_playback.dart';
import 'playback/video_session.dart';

/// The application-wide Video objects: one store, one playback controller
/// and, once needed, one library.
class VideoServices {
  VideoServices({
    required this.store,
    required this.playback,
    required this.platform,
    Bin? bin,
  }) : bin = bin ?? Bin() {
    store.isAway = this.bin.isAway;
    this.bin.follow(
      BinFollower(
        onLeft: playback.removeVideo,
        onForgotten: store.forgetReference,
        onRestored: (original, restored) async {
          if (restored != original) {
            await store.replaceReference(original, restored);
          }
          unawaited(_library?.reload());
        },
        onMoved: (from, to) async {
          // First, so a position saved meanwhile goes to the new place.
          playback.videoMoved(from, to);
          await store.replaceReference(from, to);
        },
      ),
    );
  }

  static Future<VideoServices> start({
    MediaCoordinator? coordinator,
    Bin? bin,
  }) async {
    final store = VideoStore.persistent();
    await store.load();
    return VideoServices._create(store, VideoPlatform(), coordinator, bin: bin);
  }

  /// Services without persistence, for tests and fallback start-up.
  factory VideoServices.inMemory({
    MediaCoordinator? coordinator,
    VideoPlatform? platform,
    VideoSessionFactory? createSession,
    Bin? bin,
  }) => VideoServices._create(
    VideoStore(),
    platform ?? VideoPlatform(android: false),
    coordinator,
    createSession: createSession,
    bin: bin,
  );

  factory VideoServices._create(
    VideoStore store,
    VideoPlatform platform,
    MediaCoordinator? coordinator, {
    VideoSessionFactory? createSession,
    Bin? bin,
  }) {
    late final VideoServices services;
    final playback = VideoPlayback(
      store: store,
      platform: platform,
      open: (item) => reopenFile(item.reference, item.details),
      createSession: createSession ?? EngineVideoSession.new,
      coordinator: coordinator,
      onDuration: (reference, duration) =>
          services._library?.learnDuration(reference, duration),
    );
    // Keep the shared coordinator in step with the viewer's preference.
    void syncCoordinator() => coordinator?.resumeAudioAfterVideo =
        store.settings.resumeAudioAfterVideo;
    syncCoordinator();
    store.addListener(syncCoordinator);
    return services = VideoServices(
      store: store,
      playback: playback,
      platform: platform,
      bin: bin,
    );
  }

  final VideoStore store;
  final VideoPlayback playback;
  final VideoPlatform platform;

  /// Where deleted files wait, shared by every workspace.
  final Bin bin;
  VideoLibrary? _library;

  VideoLibrary library({required LocalLibrary library, DeviceLibrary? device}) {
    bin.device ??= device;
    return _library ??= VideoLibrary(
      store: store,
      library: library,
      platform: platform,
      device: device,
    )..musicRoots = musicRoots;
  }

  /// Set when Audio is there: its music folders on a computer.
  List<String> Function()? musicRoots;

  VideoLibrary? get loadedLibrary => _library;
  LocalLibrary? get localLibrary => _library?.library;

  // Session memory: reset with each new PORTA process, never persisted.

  /// Every new session opens Video on Player.
  VideoWorkspace workspace = VideoWorkspace.player;
  String? exploreFolder;

  /// Tells an open Video workspace that [workspace] or [exploreFolder]
  /// changed from outside it.
  final workspaceChanges = ValueNotifier<int>(0);
  int playerTab = 0;
  final scrollOffsets = <String, double>{};
  final recentSearches = <String>[];

  void dispose() {
    workspaceChanges.dispose();
    playback.dispose();
    _library?.dispose();
    store.dispose();
    platform.dispose();
  }
}

enum VideoWorkspace { player, explore }

class VideoScope extends InheritedWidget {
  const VideoScope({super.key, required this.services, required super.child});

  final VideoServices services;

  static VideoServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VideoScope>()!.services;

  static VideoServices? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VideoScope>()?.services;

  @override
  bool updateShouldNotify(VideoScope oldWidget) =>
      services != oldWidget.services;
}
