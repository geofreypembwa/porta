import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../device_library/device_library.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../../media/folder_tree.dart';
import '../domain/image_item.dart';
import 'image_store.dart';

/// The local image library, built from PORTA's existing sources: the Android
/// device index (`kind = images`), files opened or saved in PORTA, and
/// folders added on desktop. It never starts a device scan of its own and
/// never decodes an image while listing.
class ImageLibrary extends ChangeNotifier {
  ImageLibrary({
    required this.store,
    required this.library,
    this.device,
    bool? deviceIndex,
    this.listFolder = listImageFolder,
  }) : deviceIndex = deviceIndex ?? device?.android == true;

  final ImageStore store;
  final LocalLibrary library;
  final DeviceLibrary? device;
  final bool deviceIndex;
  final Stream<ImageItem> Function(String folder) listFolder;

  static const maxImages = 30000;

  List<ImageItem> _items = const [];
  final _byReference = <Uri, ImageItem>{};
  bool _loading = false;
  bool _loaded = false;
  bool _reload = false;
  bool _disposed = false;
  bool _truncated = false;
  int _generation = 0;
  List<ImageItem>? _groupedFrom;
  List<MediaFolder<ImageItem>> _folders = const [];

  List<ImageItem> get items => _items;
  bool get loading => _loading;
  bool get loaded => _loaded;
  bool get truncated => _truncated;
  bool get deviceAccess => device?.access == DeviceAccess.granted;

  ImageItem? item(Uri reference) => _byReference[reference];

  /// One root per storage volume, containing only folders with images.
  List<MediaFolder<ImageItem>> get folders {
    if (!identical(_groupedFrom, _items)) {
      _groupedFrom = _items;
      _folders = buildMediaFolders<ImageItem>(
        _items,
        folderOf: (item) => item.folder,
        volumeOf: (item) => item.volume,
        compareItems: (a, b) =>
            a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    }
    return _folders;
  }

  /// Every folder that directly contains images, with its images.
  List<(String, List<ImageItem>)> get albums {
    final byFolder = <String, List<ImageItem>>{};
    for (final item in _items) {
      final folder = item.folder;
      if (folder != null) byFolder.putIfAbsent(folder, () => []).add(item);
    }
    return byFolder.entries.map((e) => (e.key, e.value)).toList()..sort(
      (a, b) =>
          splitMediaPath(a.$1).$2
              .toLowerCase()
              .compareTo(splitMediaPath(b.$1).$2.toLowerCase()),
    );
  }

  Future<void> ensureLoaded() => _loaded ? Future.value() : reload();

  /// Re-reads PORTA's index and folders. Does not rescan the device.
  Future<void> reload() async {
    if (_loading) {
      _reload = true;
      return;
    }
    _loading = true;
    _notify();
    try {
      do {
        _reload = false;
        await _load(++_generation);
      } while (_reload && !_disposed);
    } finally {
      _loading = false;
      _loaded = true;
      _notify();
    }
  }

  Future<void> _load(int generation) async {
    final found = <Uri, ImageItem>{};
    var truncated = false;
    void add(ImageItem item) {
      if (found.length >= maxImages) {
        truncated = true;
        return;
      }
      if (!isImageName(item.name)) return;
      found.putIfAbsent(item.reference, () => item);
    }

    try {
      if (deviceIndex) {
        await for (final item in _deviceImages()) {
          add(item);
          if (truncated || generation != _generation) break;
        }
      } else {
        for (final folder in store.folders) {
          await for (final item in listFolder(folder)) {
            add(item);
            if (truncated || generation != _generation) break;
          }
        }
      }
    } on Exception {
      // Keep what was found before the failure.
    }
    for (final file in library.knownFiles) {
      add(ImageItem.fromLibraryFile(file));
    }
    if (generation != _generation || _disposed) return;
    store.markSeen(found.keys);
    _items = List.unmodifiable(found.values);
    _byReference
      ..clear()
      ..addAll(found);
    _truncated = truncated;
    _notify();
  }

  Stream<ImageItem> _deviceImages() async* {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages < maxImages ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: 'images',
        volume: null,
        order: 'name',
        offset: offset,
      );
      for (final file in page.files) {
        yield ImageItem(
          reference: file.file.reference,
          details: file.file.details,
          folder: file.parent,
          volume: file.volume,
          modified: file.modified,
        );
      }
      if (!page.hasMore || page.files.isEmpty) return;
      offset += page.files.length;
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Lists images below [folder] on desktop, without following links and
/// without decoding anything.
Stream<ImageItem> listImageFolder(String folder) async* {
  final root = Directory(folder);
  if (!await root.exists()) return;
  await for (final entity
      in root
          .list(recursive: true, followLinks: false)
          .handleError(
            (Object _) {},
            test: (error) => error is FileSystemException,
          )) {
    if (entity is! File) continue;
    final path = entity.path;
    final name = path.substring(path.lastIndexOf(Platform.pathSeparator) + 1);
    if (name.startsWith('.') || !isImageName(name)) continue;
    FileStat? stat;
    try {
      stat = await entity.stat();
    } on FileSystemException {
      continue;
    }
    yield ImageItem(
      reference: entity.uri,
      details: FileDetails(name: name, byteLength: stat.size),
      folder: entity.parent.path,
      modified: stat.modified,
    );
  }
}
