import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../device_library/device_library.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../../media/folder_tree.dart';
import '../domain/image_item.dart';
import '../exif_info.dart';
import 'image_platform.dart';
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
    ImagePlatform? platform,
  }) : deviceIndex = deviceIndex ?? device?.android == true,
       platform = platform ?? ImagePlatform();

  final ImageStore store;
  final LocalLibrary library;
  final DeviceLibrary? device;
  final bool deviceIndex;
  final Stream<ImageItem> Function(String folder) listFolder;

  final ImagePlatform platform;

  static const maxImages = 30000;
  static const _pageSize = 500;
  static const _dateBatch = 50;
  static const _dateStep = 1000;

  List<ImageItem> _items = const [];
  final _byReference = <Uri, ImageItem>{};
  bool _loading = false;
  bool _loaded = false;
  bool _reload = false;
  bool _disposed = false;
  bool _truncated = false;
  int _generation = 0;
  Set<Uri> _missing = const {};
  List<ImageItem>? _groupedFrom;
  List<MediaFolder<ImageItem>> _folders = const [];

  List<ImageItem> get items => _items;
  bool get loading => _loading;
  bool get loaded => _loaded;
  bool get truncated => _truncated;
  bool get deviceAccess => device?.access == DeviceAccess.granted;

  ImageItem? item(Uri reference) => _byReference[reference];

  /// Whether the file was looked for and is no longer there.
  bool isMissing(Uri reference) => _missing.contains(reference);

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
    unawaited(_readDates(_generation));
  }

  /// Reads when each new or changed picture was taken, a few at a time, and
  /// puts them in place in large steps so a list does not keep moving. Each
  /// step is saved: closing PORTA does not start a big library over.
  Future<void> _readDates(int generation) async {
    final waiting = [
      for (final item in _items)
        if (_mayHoldDate(item) &&
            item.signature != null &&
            store.takenFor(item.reference, item.signature) == null)
          item,
    ]..sort(_newestFirst);
    if (waiting.isEmpty) return;
    for (var start = 0; start < waiting.length; start += _dateBatch) {
      final batch = waiting.skip(start).take(_dateBatch).toList();
      final dates = await platform.datesTaken([
        for (final item in batch) item.reference,
      ]);
      if (_disposed || dates == null) return;
      store.saveTaken({
        for (final (index, item) in batch.indexed)
          item.reference: (item.signature!, dates[index]),
      });
      // A newer load continues from here with what has been saved.
      if (generation != _generation) return;
      final done = start + batch.length;
      if (done % _dateStep == 0 || done == waiting.length) await _useDates();
    }
  }

  Future<void> _useDates() async {
    _items = List.unmodifiable(_items.map(_withTaken));
    _byReference
      ..clear()
      ..addAll({for (final item in _items) item.reference: item});
    _notify();
    await store.writeTaken(_byReference.containsKey);
  }

  static int _newestFirst(ImageItem a, ImageItem b) =>
      (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0));

  static bool _mayHoldDate(ImageItem item) =>
      const {'jpg', 'jpeg', 'heic', 'heif'}.contains(item.extension);

  ImageItem _withTaken(ImageItem item) {
    final taken = parseExifDate(store.takenFor(item.reference, item.signature));
    return taken == item.taken ? item : item.withTaken(taken);
  }

  Future<void> _load(int generation) async {
    final found = <Uri, ImageItem>{};
    var truncated = false;
    var partial = false;
    void add(ImageItem item) {
      if (found.length >= maxImages) {
        truncated = true;
        return;
      }
      if (!isImageName(item.name)) return;
      found.putIfAbsent(item.reference, () => _withTaken(item));
    }

    try {
      if (deviceIndex) {
        await for (final item in _deviceImages(
          onPartial: () => partial = true,
        )) {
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
      partial = true;
    }
    // While a scan runs the index holds only what it has reached. What was
    // listed before stays until the scan ends, unless its file has gone.
    if (partial) {
      for (final item in _items) {
        if (generation != _generation || _disposed) return;
        if (!found.containsKey(item.reference) && await _stillThere(item)) {
          add(item);
        }
      }
    }
    // PORTA also knows files that were opened once and may be gone since.
    final missing = <Uri>{};
    for (final file in library.knownFiles) {
      final item = ImageItem.fromLibraryFile(file);
      if (found.containsKey(file.reference) || !isImageName(item.name)) {
        continue;
      }
      if (file.reference.isScheme('file') && !await _exists(file.reference)) {
        missing.add(file.reference);
      } else {
        add(item);
      }
    }
    if (generation != _generation || _disposed) return;
    store.markSeen(found.keys);
    _items = List.unmodifiable(found.values);
    _byReference
      ..clear()
      ..addAll(found);
    _missing = missing;
    _truncated = truncated;
    _notify();
  }

  Future<bool> _stillThere(ImageItem item) async {
    if (!item.reference.isScheme('file')) return false;
    final path = item.reference.toFilePath();
    final excluded = device?.excluded ?? const [];
    if (excluded.any((folder) => path.startsWith('$folder/'))) return false;
    return _exists(item.reference);
  }

  static Future<bool> _exists(Uri reference) async {
    try {
      return await File.fromUri(reference).exists();
    } on FileSystemException {
      return false;
    }
  }

  Stream<ImageItem> _deviceImages({required void Function() onPartial}) async* {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages <= maxImages ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: 'images',
        volume: null,
        order: 'name',
        offset: offset,
        limit: _pageSize,
      );
      if (page.partial) onPartial();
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
