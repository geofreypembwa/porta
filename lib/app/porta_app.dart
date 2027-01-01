import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/audio/audio_services.dart';
import '../features/bin/bin.dart';
import '../features/documents/document_services.dart';
import '../features/files/file_access.dart';
import '../features/files/system_file_picker.dart';
import '../features/gallery/gallery_services.dart';
import '../features/haven/haven.dart';
import '../features/haven/haven_list.dart';
import '../features/haven/haven_scope.dart';
import '../features/images/image_services.dart';
import '../features/home/home_screen.dart';
import '../features/library/local_library.dart';
import '../features/media/clip_screen.dart';
import '../features/media/media_coordinator.dart';
import '../features/online/online_services.dart';
import '../features/video/presentation/video_mini_player.dart';
import '../features/video/video_services.dart';
import 'playback_tap.dart';
import '../shared/strings.dart';
import 'porta_theme.dart';
import 'welcome_screen.dart';

class PortaApp extends StatefulWidget {
  const PortaApp({
    super.key,
    this.pickFile = pickSystemFile,
    this.pickFiles = pickSystemFiles,
    this.takeExternalFile,
    this.library,
    this.audio,
    this.video,
    this.documents,
    this.images,
    this.gallery,
    this.online,
    this.haven,
  });

  final Future<SelectedFile?> Function() pickFile;
  final Future<List<LibraryFile>> Function() pickFiles;
  final Future<SelectedFile?> Function()? takeExternalFile;
  final LocalLibrary? library;
  final AudioServices? audio;
  final VideoServices? video;
  final DocumentServices? documents;
  final ImageServices? images;
  final GalleryServices? gallery;
  final OnlineServices? online;

  /// The locked folder, where the platform has one.
  final Haven? haven;

  @override
  State<PortaApp> createState() => _PortaAppState();
}

class _PortaAppState extends State<PortaApp> with WidgetsBindingObserver {
  late final LocalLibrary _library = widget.library ?? LocalLibrary();
  // Services created here share one coordinator, so Audio and Video never
  // play at the same time. main.dart passes services that share one too.
  late final _coordinator = MediaCoordinator();
  // One bin for every workspace. main.dart passes services that share one.
  late final Bin _bin =
      widget.audio?.bin ?? widget.video?.bin ?? widget.documents?.bin ?? Bin();
  late final AudioServices _audio =
      widget.audio ??
      AudioServices.inMemory(coordinator: _coordinator, bin: _bin);
  late final VideoServices _video =
      widget.video ??
      VideoServices.inMemory(coordinator: _coordinator, bin: _bin);
  late final DocumentServices _documents =
      widget.documents ?? DocumentServices.inMemory(bin: _bin);
  late final ImageServices _images =
      widget.images ?? ImageServices.inMemory(bin: _bin);
  late final GalleryServices _gallery = widget.gallery ?? GalleryServices();
  late final OnlineServices _online =
      widget.online ?? OnlineServices.inMemory();

  late final PlaybackTapOpener _playbackTap;

  @override
  void initState() {
    super.initState();
    _playbackTap = PlaybackTapOpener(_audio, _video);
    WidgetsBinding.instance.addObserver(this);
    widget.haven?.lock.addListener(_havenChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only when the user allowed it, at most once a day.
      unawaited(_online.checkForUpdateIfDue());
      if (!Platform.isAndroid) return;
      unawaited(
        requestNotificationPermission().onError((error, stackTrace) {
          debugPrint(
            'PORTA notification permission request failed: '
            '${error.runtimeType}',
          );
          return false;
        }),
      );
    });
    _video.musicRoots ??= () => _audio.store.musicFolders;
    if (defaultTargetPlatform == TargetPlatform.android) {
      _audio.controller.openClip = (file, kind) async {
        await _navigator.currentState?.push(
          MaterialPageRoute<void>(
            builder: (_) => ClipScreen(file: file, kind: kind),
          ),
        );
      };
    }
    _audio.videoThumbnail ??= (track) => _video.store.settings.thumbnails
        ? _video.platform.thumbnail(track.reference, width: 320)
        : Future.value(null);
  }

  /// Nothing from Haven plays on once it is locked.
  void _havenChanged() {
    if (widget.haven?.lock.isOpen ?? true) return;
    unawaited(stopPrivatePlayback(_audio, _video));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Video pauses in the background unless it is in picture-in-picture.
    _video.playback.handleLifecycle(state);
    final leaving =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (leaving) unawaited(_audio.queueMemory?.save());
    if (leaving && _audio.controller.private) {
      unawaited(_audio.controller.pause());
    }
    widget.haven?.lock.handleLifecycle(state);
    // Players without background playback pause when PORTA is hidden.
    _audio.controller.setForeground(
      state == AppLifecycleState.resumed ||
          (state == AppLifecycleState.inactive &&
              !Platform.isAndroid &&
              !Platform.isIOS),
    );
  }

  @override
  void dispose() {
    _playbackTap.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.haven?.lock.removeListener(_havenChanged);
    if (widget.library == null) _library.dispose();
    if (widget.audio == null) {
      _audio.controller.dispose();
      _audio.loadedLibrary?.dispose();
      _audio.store.dispose();
    }
    if (widget.video == null) _video.dispose();
    if (widget.documents == null) _documents.dispose();
    if (widget.images == null) _images.dispose();
    if (widget.gallery == null) _gallery.dispose();
    if (widget.online == null) _online.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AudioScope(
    services: _audio,
    child: VideoScope(
      services: _video,
      child: DocumentScope(
        services: _documents,
        child: ImageScope(
          services: _images,
          child: OnlineScope(
            services: _online,
            child: HavenScope(
              haven: widget.haven,
              child: GalleryScope(services: _gallery, child: _app()),
            ),
          ),
        ),
      ),
    ),
  );

  final _navigator = GlobalKey<NavigatorState>();

  Widget _app() => ListenableBuilder(
    listenable: _library,
    builder: (context, _) => MaterialApp(
      title: 'PORTA',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigator,
      navigatorObservers: [_playbackTap],
      theme: portaTheme(Brightness.light, _library.look),
      darkTheme: portaTheme(Brightness.dark, _library.look),
      themeMode: _library.mode,
      // PORTA's words, and Flutter's own button and dialog labels.
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      // Restated below the theme so the system bars stay transparent, with
      // icons that suit the theme actually in use, on every screen.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: portaSystemBars(Theme.of(context).brightness),
        child: Stack(
          children: [
            child ?? const SizedBox.shrink(),
            Positioned.fill(child: FloatingVideo(navigator: _navigator)),
          ],
        ),
      ),
      home: _library.onboarded
          ? HomeScreen(
              library: _library,
              pickFile: widget.pickFile,
              pickFiles: widget.pickFiles,
              takeExternalFile: widget.takeExternalFile,
            )
          : WelcomeScreen(
              storageUnavailable: _library.storageUnavailable,
              onStart: (allowOnline) async {
                try {
                  await _library.finishOnboarding();
                  try {
                    await _online.store.answer(enabled: allowOnline);
                  } on Exception {
                    // Online features stay off; Settings can turn them on.
                  }
                } on LibraryFailure {
                  // The welcome screen shows a retryable save error.
                }
              },
            ),
    ),
  );
}
