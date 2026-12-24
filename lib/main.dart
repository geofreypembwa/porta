import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/porta_app.dart';
import 'features/files/system_file_picker.dart';
import 'features/library/browse_preferences.dart';
import 'features/library/local_library.dart';
import 'features/audio/audio_services.dart';
import 'features/bin/bin.dart';
import 'features/documents/document_services.dart';
import 'features/gallery/gallery_services.dart';
import 'features/haven/haven.dart';
import 'features/images/image_services.dart';
import 'features/media/media_coordinator.dart';
import 'features/online/online_services.dart';
import 'features/video/video_services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // PORTA paints its own backgrounds from edge to edge. Without this the
  // operating system keeps the app out of the system bar insets and draws its
  // own opaque band under them, which shows as a strip below every screen.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  for (final (name, file) in [
    ('Inter', 'Inter-OFL.txt'),
    ('Plus Jakarta Sans', 'PlusJakartaSans-OFL.txt'),
  ]) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString('assets/fonts/$file'));
    });
  }
  final library = LocalLibrary.persistent(
    retainGrant: retainFile,
    pruneGrants: pruneFileGrants,
  );
  await library.load();
  await BrowsePreferences.shared.attach();
  if (!library.storageUnavailable) {
    try {
      await library.reconcileGrants();
    } on LibraryFailure {
      // The library reports pending cleanup in the app and will retry.
    }
  }
  // One coordinator decides whether Audio or Video may be heard.
  final coordinator = MediaCoordinator();
  // One bin for every kind of file.
  final bin = Bin.persistent();
  await bin.load();
  final audio = await AudioServices.start(coordinator: coordinator, bin: bin);
  final video = await VideoServices.start(coordinator: coordinator, bin: bin);
  audio.videoThumbnail = (track) => video.store.settings.thumbnails
      ? video.platform.thumbnail(track.reference, width: 320)
      : Future.value(null);
  audio.mediaSession?.attachVideo(
    video.playback,
    artwork: (item) => video.store.settings.thumbnails
        ? video.platform.thumbnail(item.reference, width: 320)
        : Future.value(null),
  );
  final documents = await DocumentServices.start(bin: bin);
  final images = await ImageServices.start(bin: bin);
  final gallery = await GalleryServices.start();
  final online = await OnlineServices.start();
  // Haven needs Android's key store; other platforms do not offer it yet.
  final haven = Platform.isAndroid ? await Haven.start(bin: bin) : null;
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
    ),
  );
}
