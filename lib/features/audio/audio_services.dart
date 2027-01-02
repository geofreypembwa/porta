import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:material_ui/material_ui.dart';

import '../bin/bin.dart';
import '../device_library/device_library.dart';
import '../files/file_details.dart';
import '../files/system_file_picker.dart';
import '../library/local_library.dart';
import '../media/media_coordinator.dart';
import '../media/playback_session.dart';
import 'data/audio_library.dart';
import 'data/audio_store.dart';
import 'data/json_file.dart';
import 'data/queue_memory.dart';
import 'domain/audio_track.dart';
import 'playback/android_media_session.dart';
import 'playback/audio_controller.dart';
import 'playback/music_video_session.dart';

/// The application-wide audio objects: one store, one controller and, once
/// the Audio workspace or mini-player needs it, one library.
class AudioServices {
  AudioServices({
    required this.store,
    required this.controller,
    this.mediaSession,
    this.queueMemory,
    Bin? bin,
  }) : bin = bin ?? Bin() {
    this.bin.follow(
      BinFollower(
        onLeft: (reference) async {
          _library?.removeNow(reference);
          await controller.removeTrack(reference);
        },
        onForgotten: store.forgetTrack,
        onRestored: (original, restored) async {
          if (restored != original) {
            await store.moveTrack(
              original,
              restored,
              restored.pathSegments.last,
            );
          }
          unawaited(_library?.reload());
        },
        onMoved: (from, to) async {
          try {
            await store.moveTrack(from, to, to.pathSegments.last);
          } finally {
            controller.trackMoved(
              from,
              to,
              listed: _library?.moveNow(from, to),
            );
          }
        },
      ),
    );
  }

  /// Loads saved audio data and starts the system's media controls.
  static Future<AudioServices> start({
    MediaCoordinator? coordinator,
    Bin? bin,
  }) async {
    final store = AudioStore.persistent();
    await store.load();
    if (bin != null) await adoptOlderBin(store, bin);
    // Desktop applications keep playing when minimized. Android plays in the
    // background only through its foreground media service.
    var background = !Platform.isAndroid && !Platform.isIOS;
    late final AudioServices services;
    final controller = AudioController(
      store: store,
      open: (track) => reopenFile(track.reference, track.details),
      createPlayer: (file) => file.details.category == FileCategory.videos
          ? MusicVideoSession(
              file,
              goOnAfterOthers: () => store.goOnAfterOtherSounds,
            )
          : PlaybackSession(
              file,
              backgroundAudio: background,
              shareAudioFocus: () => store.mixWithOthers,
              goOnAfterOthers: () => store.goOnAfterOtherSounds,
              initialProperties: () => {
                'replaygain': store.replayGain.mpvValue,
                'replaygain-preamp': store.replayGainPreampDb.toStringAsFixed(
                  1,
                ),
                'replaygain-clip': 'no',
              },
            ),
      onDuration: (reference, duration) =>
          services._library?.learnDuration(reference, duration),
      coordinator: coordinator,
    );
    await controller.setRate(store.defaultSpeed);
    final session = await startMediaSession(
      controller,
      artwork: (track) => services.artworkFor(track),
      lyrics: (track) async => services._library?.lyrics(track),
      lyricsRevision: () => services._library?.lyricsRevision,
      coordinator: coordinator,
    );
    background |= session != null;
    final memory = QueueMemory(
      controller,
      JsonFile(() async {
        final support = await getApplicationSupportDirectory();
        return File.fromUri(support.uri.resolve('porta-audio-queue-v1.json'));
      }, maxBytes: 1 << 20),
      isAway: (reference) => bin?.isAway(reference) ?? false,
    );
    await memory.restore();
    session?.keepQueue = memory.keepThrough;
    services = AudioServices(
      store: store,
      controller: controller,
      mediaSession: session,
      queueMemory: memory,
      bin: bin,
    );
    return services;
  }

  /// Hands songs binned by an older version to the shared [bin]. They leave
  /// the audio data only once the bin has saved them.
  static Future<void> adoptOlderBin(AudioStore store, Bin bin) async {
    if (store.olderBin.isEmpty) return;
    try {
      await bin.adopt(store.olderBin);
      await store.clearOlderBin();
    } on Exception {
      // Nothing is lost: the next start tries again.
    }
  }

  /// Services without persistence or background playback, used by tests and
  /// when PORTA starts without [start].
  factory AudioServices.inMemory({MediaCoordinator? coordinator, Bin? bin}) {
    final store = AudioStore();
    return AudioServices(
      store: store,
      bin: bin,
      controller: AudioController(
        store: store,
        open: (track) => reopenFile(track.reference, track.details),
        createPlayer: PlaybackSession.new,
        coordinator: coordinator,
      ),
    );
  }

  final AudioStore store;
  final AudioController controller;
  final PortaMediaSession? mediaSession;

  /// Saves the queue between sessions; null where nothing is persisted.
  final QueueMemory? queueMemory;

  /// Where deleted files wait, shared by every workspace.
  final Bin bin;
  AudioLibrary? _library;

  /// Loads a video thumbnail for a music video, set once Video is available.
  Future<String?> Function(AudioTrack track)? videoThumbnail;

  /// Embedded artwork, then a video thumbnail for music videos.
  Future<Uint8List?> artworkFor(AudioTrack track) async {
    final embedded = await _library?.artwork(track);
    if (embedded != null || !track.isVideo) return embedded;
    final load = videoThumbnail;
    if (load == null) return null;
    final path = await load(track);
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  /// The audio library, created on first use from PORTA's existing sources.
  AudioLibrary library({required LocalLibrary library, DeviceLibrary? device}) {
    bin.device ??= device;
    if (_library case final existing?) return existing;
    final created = _library = AudioLibrary(
      store: store,
      library: library,
      device: device,
    );
    mediaSession?.attachLibrary(library);
    return created;
  }

  AudioLibrary? get loadedLibrary => _library;

  /// Installs a prepared library, so tests can supply tagged tracks without
  /// scanning real folders.
  @visibleForTesting
  void useLibrary(AudioLibrary library) {
    bin.device ??= library.device;
    _library = library;
  }

  /// PORTA's shared library, which holds Favorites and collections.
  LocalLibrary? get localLibrary => _library?.library;

  // Session memory. These reset when PORTA starts a new process and are
  // deliberately not persisted.

  /// Every new session opens Audio on Player.
  AudioWorkspace workspace = AudioWorkspace.player;

  /// The Explore folder that was open, by path.
  String? exploreFolder;

  /// The Player tab that was open.
  int playerTab = 0;

  /// Scroll offsets of audio lists, by list key.
  final scrollOffsets = <String, double>{};

  /// Recent audio searches for this session.
  final recentSearches = <String>[];

  /// Tells an open Audio workspace that [workspace] or [exploreFolder]
  /// changed from elsewhere, for example by Locate in storage.
  final workspaceChanges = ValueNotifier<int>(0);
}

enum AudioWorkspace { player, explore }

/// Makes [AudioServices] available to the widget tree.
class AudioScope extends InheritedWidget {
  const AudioScope({super.key, required this.services, required super.child});

  final AudioServices services;

  static AudioServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AudioScope>()!.services;

  static AudioServices? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AudioScope>()?.services;

  @override
  bool updateShouldNotify(AudioScope oldWidget) =>
      services != oldWidget.services;
}
