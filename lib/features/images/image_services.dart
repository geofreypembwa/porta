import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bin/bin.dart';
import '../device_library/device_library.dart';
import '../library/local_library.dart';
import 'data/image_library.dart';
import 'data/image_platform.dart';
import 'data/image_store.dart';

/// The images a viewer can step through, in the order the list showed them.
class ImageGallery {
  const ImageGallery(this.files, this.index);

  final List<LibraryFile> files;
  final int index;
}

/// The application-wide Images objects: one store and, once needed, one
/// library.
class ImageServices {
  ImageServices({required this.store, Bin? bin, ImagePlatform? platform})
    : bin = bin ?? Bin(),
      platform = platform ?? ImagePlatform() {
    this.bin.follow(
      BinFollower(onRestored: (_, _) async => unawaited(_library?.reload())),
    );
  }

  static Future<ImageServices> start({Bin? bin}) async {
    final store = ImageStore.persistent();
    await store.load();
    return ImageServices(store: store, bin: bin);
  }

  /// Services without persistence, for tests and fallback start-up.
  factory ImageServices.inMemory({Bin? bin}) =>
      ImageServices(store: ImageStore(), bin: bin);

  final ImageStore store;
  final ImagePlatform platform;

  /// Where deleted files wait, shared by every workspace.
  final Bin bin;
  ImageLibrary? _library;

  /// Opens the folder a file is in, for Locate in storage. Set by the app,
  /// which owns Browse.
  ValueChanged<LibraryFile>? onLocate;

  ImageLibrary library({
    required LocalLibrary library,
    DeviceLibrary? device,
  }) => _library ??= ImageLibrary(
    store: store,
    library: library,
    device: device,
    platform: platform,
  );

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

  void dispose() {
    _library?.dispose();
    store.dispose();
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
