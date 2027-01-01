import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/licenses.dart';
import 'app/porta_app.dart';
import 'features/files/launch_file.dart';
import 'features/files/system_file_picker.dart';
import 'features/library/browse_preferences.dart';
import 'features/library/local_library.dart';
import 'features/audio/audio_services.dart';
import 'features/bin/bin.dart';
import 'features/documents/document_services.dart';
import 'features/gallery/gallery_services.dart';
import 'features/haven/haven.dart';
import 'features/haven/linux/linux_haven.dart';
import 'features/images/image_services.dart';
import 'features/media/media_coordinator.dart';
import 'features/online/online_services.dart';
import 'features/video/video_services.dart';

Future<void> main([List<String> arguments = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  // PORTA paints its own backgrounds from edge to edge. Without this the
  // operating system keeps the app out of the system bar insets and draws its
  // own opaque band under them, which shows as a strip below every screen.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  registerBundledNotices();
  launchFiles.add(arguments);
  final library = LocalLibrary.persistent(
    retainGrant: retainFile,
    pruneGrants: pruneFileGrants,
  );
  // One bin for every kind of file.
  final bin = Bin.persistent();
  // Nothing here needs anything else here, so none of it waits in line.
  await Future.wait([
    library.load(),
    BrowsePreferences.shared.attach(),
    bin.load(),
  ]);
  // One coordinator decides whether Audio or Video may be heard.
  final coordinator = MediaCoordinator();
  // Each reads its own files. Haven is on Android and Linux.
  final (audio, video, documents, images, gallery, online, haven) = await (
    AudioServices.start(coordinator: coordinator, bin: bin),
    VideoServices.start(coordinator: coordinator, bin: bin),
    DocumentServices.start(bin: bin),
    ImageServices.start(bin: bin),
    GalleryServices.start(),
    OnlineServices.start(),
    Platform.isAndroid
        ? Haven.start(bin: bin)
        : Platform.isLinux
        ? startLinuxHaven(bin: bin)
        : Future<Haven?>.value(),
  ).wait;
  audio.videoThumbnail = (track) => video.store.settings.thumbnails
      ? video.platform.thumbnail(track.reference, width: 320)
      : Future.value(null);
  audio.mediaSession?.attachVideo(
    video.playback,
    artwork: (item) => video.store.settings.thumbnails
        ? video.platform.thumbnail(item.reference, width: 320)
        : Future.value(null),
  );
  runApp(
    PortaApp(
      library: library,
      audio: audio,
      video: video,
      documents: documents,
      images: images,
      gallery: gallery,
      online: online,
      haven: haven,
      // Android delivers a file through its own channel instead.
      takeExternalFile: Platform.isLinux || Platform.isWindows
          ? launchFiles.take
          : null,
    ),
  );
  // Giving back access PORTA no longer needs changes nothing on screen, so the
  // first frame does not wait for it. Later changes to the library queue
  // behind it.
  if (!library.storageUnavailable) unawaited(_tidyGrants(library));
}

Future<void> _tidyGrants(LocalLibrary library) async {
  try {
    await library.reconcileGrants();
  } on LibraryFailure {
    // The library reports pending cleanup in the app and will retry.
  }
}
