import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../device_library/still_on_device.dart';
import '../../device_library/device_library.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../../media/folder_tree.dart';
import '../domain/document_format.dart';
import '../domain/document_item.dart';
import 'document_store.dart';

enum DocumentLibrarySource {
  /// Android's shared-storage index (when All files access is on).
  deviceIndex,

  /// Folders added on desktop.
  documentFolders,
}

/// The local document library, built from PORTA's existing sources: the
/// Android device index (`kind = documents`), files opened or saved in PORTA,
/// and folders added on desktop. It never starts a device scan of its own
/// and never reads document contents while listing.
class DocumentLibrary extends ChangeNotifier {
  DocumentLibrary({
    required this.store,
    required this.library,
    this.device,
    DocumentLibrarySource? source,
    this.listFolder = listDocumentFolder,
  }) : source =
           source ??
           (device?.android == true
               ? DocumentLibrarySource.deviceIndex
               : DocumentLibrarySource.documentFolders);

  final DocumentStore store;
  final LocalLibrary library;
  final DeviceLibrary? device;
  final DocumentLibrarySource source;
  final Stream<DocumentItem> Function(String folder) listFolder;

  static const maxDocuments = 20000;

  List<DocumentItem> _items = const [];
  final _byReference = <Uri, DocumentItem>{};
  bool _loading = false;
  bool _loaded = false;
  bool _reload = false;
  bool _disposed = false;
  bool _truncated = false;
  int _generation = 0;
  List<DocumentItem>? _groupedFrom;
  List<MediaFolder<DocumentItem>> _folders = const [];
  List<DocumentItem>? _sectionsFrom;
  List<DeviceVolume>? _sectionsVolumes;
  List<StorageFolderSection<DocumentItem>> _storageFolders = const [];

  List<DocumentItem> get items => _items;
  bool get loading => _loading;
  bool get loaded => _loaded;
  bool get truncated => _truncated;
  bool get deviceAccess => device?.access == DeviceAccess.granted;

  DocumentItem? item(Uri reference) => _byReference[reference];

  /// The library's entry for [reference], or a minimal one built from what
  /// is known, so history and positions stay usable while a volume is away.
  DocumentItem resolve(Uri reference, {String? name, int? byteLength}) =>
      _byReference[reference] ??
      DocumentItem.fromLibraryFile(
        LibraryFile(
          reference,
          FileDetails(
            name: name ?? _lastSegment(reference),
            byteLength: byteLength,
          ),
        ),
      );

  /// One root per storage volume, containing only folders with documents.
  List<MediaFolder<DocumentItem>> get folders {
    if (!identical(_groupedFrom, _items)) {
      _groupedFrom = _items;
      _folders = buildMediaFolders<DocumentItem>(
        _items,
        folderOf: (item) => item.folder,
        volumeOf: (item) => item.volume,
        compareItems: (a, b) =>
            a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    }
    return _folders;
  }

  /// Every folder that directly holds documents, grouped by storage (Internal
  /// storage, then SD card, then connected drives), the same way Audio's
  /// Folders tab is. Rebuilt only when the documents or the volumes change.
  List<StorageFolderSection<DocumentItem>> get storageFolders {
    final volumes = device?.mountedVolumes;
    if (!identical(_sectionsFrom, _items) ||
        !identical(_sectionsVolumes, volumes)) {
      _sectionsFrom = _items;
      _sectionsVolumes = volumes;
      _storageFolders = groupMediaFoldersByStorage<DocumentItem>(
        _items,
        folderOf: (item) => item.folder,
        volumeOf: (item) => item.volume,
        compareItems: (a, b) => compareMediaText(a.name, b.name),
        otherLabel: 'Document folders',
        volumes: volumes ?? const [],
      );
    }
    return _storageFolders;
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
    final found = <Uri, DocumentItem>{};
    var truncated = false;
    var partial = false;
    void add(DocumentItem item) {
      if (found.length >= maxDocuments) {
        truncated = true;
        return;
      }
      if (item.format == null) return;
      // Extensions such as .ts are media first; Audio and Video own them.
      if (const {
        FileCategory.images,
        FileCategory.videos,
        FileCategory.audio,
      }.contains(item.details.category)) {
        return;
      }
      found.putIfAbsent(item.reference, () => item);
    }

    try {
      switch (source) {
        case DocumentLibrarySource.deviceIndex:
          await for (final item in _deviceDocuments(
            onPartial: () => partial = true,
          )) {
            add(item);
            if (truncated || generation != _generation) break;
          }
        case DocumentLibrarySource.documentFolders:
          for (final folder in store.folders) {
            await for (final item in listFolder(folder)) {
              add(item);
              if (truncated || generation != _generation) break;
            }
          }
      }
    } on Exception {
      // What was listed before stays, as during a scan.
      partial = true;
    }
    // While a scan runs the index holds only what it has reached. What was
    // listed before stays until the scan ends, unless its file has gone.
    if (partial) {
      for (final item in _items) {
        if (generation != _generation || _disposed) return;
        if (!found.containsKey(item.reference) &&
            await stillOnDevice(item.reference, device?.excluded ?? const [])) {
          add(item);
        }
      }
    }
    for (final file in library.knownFiles) {
      add(DocumentItem.fromLibraryFile(file));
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

  Stream<DocumentItem> _deviceDocuments({
    required void Function() onPartial,
  }) async* {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages < maxDocuments ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: 'documents',
        volume: null,
        order: 'name',
        offset: offset,
      );
      if (page.partial) onPartial();
      for (final file in page.files) {
        yield DocumentItem(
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

  static String _lastSegment(Uri reference) {
    final segments = reference.pathSegments.where((s) => s.isNotEmpty);
    return segments.isEmpty ? 'Document' : Uri.decodeComponent(segments.last);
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

/// Lists documents below [folder] on desktop, without following links and
/// without reading file contents.
Stream<DocumentItem> listDocumentFolder(String folder) async* {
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
    if (name.startsWith('.') || documentFormatFor(extensionOf(name)) == null) {
      continue;
    }
    FileStat? stat;
    try {
      stat = await entity.stat();
    } on FileSystemException {
      continue;
    }
    yield DocumentItem(
      reference: entity.uri,
      details: FileDetails(name: name, byteLength: stat.size),
      folder: entity.parent.path,
      modified: stat.modified,
    );
  }
}
