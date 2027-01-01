import 'package:material_ui/material_ui.dart';

import '../../shared/file_labels.dart';
import '../bin/bin.dart';
import '../images/domain/image_item.dart';
import '../images/image_services.dart';
import '../video/domain/video_item.dart';
import '../video/video_services.dart';
import 'data/gallery_store.dart';
import 'domain/gallery_item.dart';

/// Gallery's store. Its photos and clips come from Images and Videos.
class GalleryServices {
  GalleryServices({GalleryStore? store}) : store = store ?? GalleryStore();

  static Future<GalleryServices> start() async {
    final store = GalleryStore.persistent();
    await store.load();
    return GalleryServices(store: store);
  }

  final GalleryStore store;

  /// Every photo and clip Images and Videos know, except what waits in the
  /// bin or lies in Haven.
  static List<GalleryItem> known(
    ImageServices images,
    VideoServices video,
    Bin bin,
  ) => [
    for (final item in images.loadedLibrary?.items ?? const <ImageItem>[])
      if (!bin.isAway(item.reference)) GalleryItem.photo(item),
    for (final item in video.loadedLibrary?.items ?? const <VideoItem>[])
      if (!bin.isAway(item.reference)) GalleryItem.clip(item),
  ];

  /// Whether Gallery shows what is in [folder].
  bool shows(String? folder) =>
      folder != null &&
      (store.camera && isCameraFolder(folder) ||
          store.folders.any((parent) => isInFolder(folder, parent)));

  void dispose() => store.dispose();
}

class GalleryScope extends InheritedWidget {
  const GalleryScope({super.key, required this.services, required super.child});

  final GalleryServices services;

  static GalleryServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GalleryScope>()!.services;

  @override
  bool updateShouldNotify(GalleryScope oldWidget) =>
      services != oldWidget.services;
}
