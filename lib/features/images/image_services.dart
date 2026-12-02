import 'package:material_ui/material_ui.dart';

import '../device_library/device_library.dart';
import '../library/local_library.dart';
import 'data/image_library.dart';
import 'data/image_store.dart';

enum ImageWorkspace { library, explore }

/// The images a viewer can step through, in the order the list showed them.
class ImageGallery {
  const ImageGallery(this.files, this.index);

  final List<LibraryFile> files;
  final int index;
}

/// The application-wide Images objects: one store and, once needed, one
/// library. Workspace choice, tab and Explore folder are remembered only in
/// memory, so every new session opens Images on Library.
class ImageServices {
  ImageServices({required this.store});

  static Future<ImageServices> start() async {
    final store = ImageStore.persistent();
    await store.load();
    return ImageServices(store: store);
  }

  /// Services without persistence, for tests and fallback start-up.
  factory ImageServices.inMemory() => ImageServices(store: ImageStore());

  final ImageStore store;
  ImageLibrary? _library;

  /// Session-only state.
  ImageWorkspace workspace = ImageWorkspace.library;
  int libraryTab = 0;
  String? exploreFolder;
  final workspaceChanges = ValueNotifier<int>(0);

  ImageLibrary library({
    required LocalLibrary library,
    DeviceLibrary? device,
  }) =>
      _library ??= ImageLibrary(store: store, library: library, device: device);

  ImageLibrary? get loadedLibrary => _library;

  ImageGallery? _pending;

  /// Sets the list the next opened image belongs to, so its viewer can offer
  /// Previous and Next. Cleared by [clearGallery] once the open has finished.
  void offerGallery(List<LibraryFile> files, LibraryFile current) {
    final index = files.indexWhere((f) => f.reference == current.reference);
    _pending = index < 0 ? null : ImageGallery(List.unmodifiable(files), index);
  }

  /// Gives the viewer its gallery, once, when it is for [reference].
  ImageGallery? takeGallery(Uri reference) {
    final gallery = _pending;
    _pending = null;
    if (gallery == null) return null;
    return gallery.files[gallery.index].reference == reference ? gallery : null;
  }

  void clearGallery() => _pending = null;

  /// Shows [folder] in Explore, for Locate in storage.
  void locate(String folder) {
    workspace = ImageWorkspace.explore;
    exploreFolder = folder;
    workspaceChanges.value++;
  }

  void dispose() {
    _library?.dispose();
    store.dispose();
    workspaceChanges.dispose();
  }
}

class ImageScope extends InheritedWidget {
  const ImageScope({super.key, required this.services, required super.child});

  final ImageServices services;

  static ImageServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ImageScope>()!.services;

  /// The services, without making [context] depend on the scope.
  static ImageServices? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ImageScope>()?.services;

  @override
  bool updateShouldNotify(ImageScope oldWidget) =>
      services != oldWidget.services;
}
