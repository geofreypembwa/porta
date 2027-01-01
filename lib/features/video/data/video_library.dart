import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../shared/file_labels.dart';
import '../../device_library/still_on_device.dart';
import '../../audio/domain/tag_reader.dart';
import '../../device_library/device_library.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../../media/folder_tree.dart';
import '../../media/music_video.dart';
import '../domain/video_item.dart';
import 'mp4_frame.dart';
import 'video_platform.dart';
import 'video_store.dart';

enum VideoLibrarySource {
  /// Android's shared-storage index (when All files access is on).
  deviceIndex,

  /// Folders the viewer adds on desktop.
  videoFolders,
}

/// The local video library, built from PORTA's existing sources: the
/// Android device index, files saved in PORTA, and desktop video folders.
/// It never starts a device-wide scan of its own.
///
/// Technical details are read lazily in the background and cached in
/// [VideoStore] by size and modification time. No video is decoded during
/// discovery; Android reads container metadata only.
class VideoLibrary extends ChangeNotifier {
  VideoLibrary({
    required this.store,
    required this.library,
    required this.platform,
    this.device,
    VideoLibrarySource? source,
    this.listFolder = _listVideoFolder,
    this.readDesktopInfo = _readContainerInfo,
  }) : source =
           source ??
           (device?.android == true
               ? VideoLibrarySource.deviceIndex
               : VideoLibrarySource.videoFolders);

  final VideoStore store;
  final LocalLibrary library;
  final VideoPlatform platform;
  final DeviceLibrary? device;
  final VideoLibrarySource source;
  final Stream<VideoItem> Function(String folder) listFolder;
  final Future<VideoInfo?> Function(String path) readDesktopInfo;

  static const maxVideos = 20000;

  /// On a computer, the folders Audio takes music from: their videos are
  /// music videos.
  List<String> Function()? musicRoots;

  /// Folders that hold songs (phone), and the videos of the music folders
  /// (computer), some of which are in no video folder.
  Set<String> _songFolders = const {};
  Map<Uri, VideoItem> _fromMusic = const {};

  /// Whether where [item] is kept makes it a music video.
  bool keptAsMusic(VideoItem item) =>
      _fromMusic.containsKey(item.reference) ||
      besideSongs(item.folder, _songFolders);

  /// Videos found in music folders only.
  Iterable<VideoItem> get musicOnly => _fromMusic.values.where(
    (item) => !_byReference.containsKey(item.reference),
  );

  List<VideoItem> _items = const [];
  final _byReference = <Uri, VideoItem>{};
  bool _loading = false;
  bool _loaded = false;
  bool _reload = false;
  bool _disposed = false;
  bool _truncated = false;
  int _generation = 0;
  int _pending = 0;
  List<VideoItem>? _groupedFrom;
  List<MediaFolder<VideoItem>> _folders = const [];

  List<VideoItem> get items => _items;
  bool get loading => _loading;
  bool get loaded => _loaded;
  bool get readingDetails => _pending > 0;
  int get pendingDetails => _pending;
  bool get truncated => _truncated;
  bool get deviceAccess => device?.access == DeviceAccess.granted;

  VideoItem? item(Uri reference) => _byReference[reference];
  VideoItem resolve(VideoItem item) => _byReference[item.reference] ?? item;
  VideoItem resolveFile(LibraryFile file) =>
      _byReference[file.reference] ??
      _withRecord(VideoItem.fromLibraryFile(file));

  /// One root per storage volume, containing only folders with videos.
  List<MediaFolder<VideoItem>> get folders {
    if (!identical(_groupedFrom, _items)) {
      _groupedFrom = _items;
      _folders = buildMediaFolders<VideoItem>(
        _items,
        folderOf: (item) => item.folder,
        volumeOf: (item) => item.volume,
        compareItems: (a, b) =>
            a.filename.toLowerCase().compareTo(b.filename.toLowerCase()),
      );
    }
    return _folders;
  }

  Future<void> ensureLoaded() => _loaded ? Future.value() : reload();

  /// What a person's refresh does: looks for new, moved and deleted files on
  /// the device, or re-reads PORTA's own sources when it cannot. The list
  /// follows when a scan ends.
  Future<void> refresh() async {
    if (!(await device?.rescan() ?? false)) await reload();
  }

  /// Re-reads PORTA's index and video folders. Does not rescan the device.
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
    final found = <Uri, VideoItem>{};
    var truncated = false;
    var partial = false;
    void add(VideoItem item) {
      if (found.length >= maxVideos) {
        truncated = true;
        return;
      }
      found.putIfAbsent(item.reference, () => item);
    }

    try {
      switch (source) {
        case VideoLibrarySource.deviceIndex:
          await for (final item in _deviceVideos(
            onPartial: () => partial = true,
          )) {
            add(item);
            if (truncated || generation != _generation) break;
          }
        case VideoLibrarySource.videoFolders:
          for (final folder in store.videoFolders) {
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
        if (!found.containsKey(item.reference) &&
            await stillOnDevice(item.reference, device?.excluded ?? const [])) {
          add(item);
        }
      }
    }
    // PORTA also knows files that were opened once and may be gone since.
    for (final file in library.knownFiles) {
      if (file.details.category != FileCategory.videos ||
          found.containsKey(file.reference)) {
        continue;
      }
      if (!file.reference.isScheme('file') || await _exists(file.reference)) {
        add(VideoItem.fromLibraryFile(file));
      }
    }
    if (generation != _generation || _disposed) return;
    // What is in a folder the person hid is left out of Videos altogether.
    final hidden = store.settings.hiddenFolders;
    if (hidden.isNotEmpty) {
      found.removeWhere((reference, _) {
        if (!reference.isScheme('file')) return false;
        final path = reference.toFilePath();
        return hidden.any((folder) => isInFolder(path, folder));
      });
    }
    store.markSeen(found.keys);
    final songFolders = <String>{};
    final fromMusic = <Uri, VideoItem>{};
    try {
      if (source == VideoLibrarySource.deviceIndex) {
        await _readSongFolders(songFolders);
      } else {
        for (final root in musicRoots?.call() ?? const <String>[]) {
          await for (final item in listFolder(root)) {
            if (fromMusic.length >= maxVideos) break;
            fromMusic[item.reference] = item;
          }
        }
      }
    } on Exception {
      // Without them nothing is taken for a music video until the next look.
    }
    if (generation != _generation || _disposed) return;
    _songFolders = songFolders;
    _fromMusic = {
      for (final entry in fromMusic.entries)
        entry.key: _withRecord(entry.value),
    };
    final items = [for (final item in found.values) _withRecord(item)];
    _items = List.unmodifiable(items);
    _byReference
      ..clear()
      ..addEntries(items.map((item) => MapEntry(item.reference, item)));
    _truncated = truncated;
    _notify();
    unawaited(_readMissing(generation));
  }

  static Future<bool> _exists(Uri reference) async {
    try {
      return await File.fromUri(reference).exists();
    } on FileSystemException {
      return false;
    }
  }

  Stream<VideoItem> _deviceVideos({required void Function() onPartial}) async* {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages < maxVideos ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: 'videos',
        volume: null,
        order: 'name',
        offset: offset,
      );
      if (page.partial) onPartial();
      for (final file in page.files) {
        yield VideoItem(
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

  Future<void> _readSongFolders(Set<String> folders) async {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages < maxVideos ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: 'audio',
        volume: null,
        order: 'name',
        offset: offset,
      );
      for (final file in page.files) {
        folders.add(file.parent);
      }
      if (!page.hasMore || page.files.isEmpty) return;
      offset += page.files.length;
    }
  }

  static String? signature(VideoItem item) {
    final size = item.details.byteLength;
    final modified = item.modified?.millisecondsSinceEpoch;
    if (size == null && modified == null) return null;
    return '$size:$modified';
  }

  VideoItem _withRecord(VideoItem item) {
    final record = store.record(item.reference);
    if (record == null) return item;
    final current = record.signature == signature(item);
    return item.copyWith(
      info: current
          ? record.info
          : record.info?.duration == null
          ? null
          : VideoInfo(duration: record.info!.duration),
      customTitle: record.customTitle,
    );
  }

  Future<void> _readMissing(int generation) async {
    final pending = [
      for (final item in _items)
        if (item.reference.scheme == 'file' &&
            store.record(item.reference)?.signature != signature(item))
          item,
    ];
    _pending = pending.length;
    _notify();
    var batch = 0;
    for (final item in pending) {
      if (generation != _generation || _disposed) return;
      final info = platform.android
          ? await platform.details(item.reference)
          : await readDesktopInfo(item.reference.toFilePath());
      if (info != null) {
        store.saveInfo(
          item.reference,
          signature: signature(item) ?? '',
          info: info,
        );
        _byReference[item.reference] = item.copyWith(info: info);
      }
      _pending--;
      if (++batch >= 25 || _pending == 0) {
        batch = 0;
        _publish();
      }
    }
    _pending = 0;
    _publish();
  }

  void _publish() {
    _items = List.unmodifiable([
      for (final item in _items) _byReference[item.reference] ?? item,
    ]);
    _notify();
  }

  /// Records a duration reported by the engine while playing.
  void learnDuration(Uri reference, Duration duration) {
    if (duration <= Duration.zero) return;
    store.saveDuration(reference, duration);
    final item = _byReference[reference];
    if (item == null || item.duration == duration) return;
    _byReference[reference] = item.copyWith(
      info: item.info.withDuration(duration),
    );
    _publish();
  }

  /// Applies a display title set in PORTA. The file is not renamed.
  void rename(Uri reference, String? title) {
    store.setCustomTitle(reference, title);
    final item = _byReference[reference];
    if (item == null) return;
    final trimmed = title?.trim();
    _byReference[reference] = trimmed == null || trimmed.isEmpty
        ? item.copyWith(clearTitle: true)
        : item.copyWith(customTitle: trimmed);
    _publish();
  }

  Future<void> refreshMetadata() async {
    store.clearMetadata();
    await reload();
  }

  /// Case-insensitive partial match on title, filename, extension and folder,
  /// across the whole library.
  List<VideoItem> search(String query, {Iterable<VideoItem>? within}) {
    final terms = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((term) => term.isEmpty);
    final source = within ?? _items;
    if (terms.isEmpty) return source.toList();
    // Best first: a title starting with the first word, then every word in the
    // title, then in the file name, then only through the folder.
    int score(VideoItem item) {
      final title = item.title.toLowerCase();
      if (title.startsWith(terms.first)) return 0;
      if (terms.every(title.contains)) return 1;
      return terms.every('$title | ${item.filename.toLowerCase()}'.contains)
          ? 2
          : 3;
    }

    final found = [
      for (final item in source)
        if (terms.every(
          [
            item.title,
            item.filename,
            item.folder ?? '',
          ].join(' | ').toLowerCase().contains,
        ))
          item,
    ];
    final ranked = [
      for (var i = 0; i < found.length; i++) (found[i], score(found[i]), i),
    ]..sort((a, b) => a.$2 != b.$2 ? a.$2 - b.$2 : a.$3 - b.$3);
    return [for (final entry in ranked) entry.$1];
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}

/// Reads the duration, picture size and turn of MP4, MOV and M4V files without
/// decoding. Other containers learn them the first time they play.
Future<VideoInfo?> _readContainerInfo(String path) async {
  try {
    return await withFileTagSource(path, (source) async {
      final duration = (await readAudioTags(source)).duration;
      final frame = await readMp4Frame(source);
      final sound = frame == null ? null : await mp4HasSound(source);
      return duration == null && frame == null
          ? null
          : VideoInfo(
              duration: duration,
              width: frame?.width,
              height: frame?.height,
              rotation: frame?.rotation,
              hasAudio: sound,
            );
    });
  } on FileSystemException {
    return null;
  }
}

/// Lists video files below [folder] without following links.
Stream<VideoItem> _listVideoFolder(String folder) async* {
  final directory = Directory(folder);
  if (!await directory.exists()) return;
  await for (final entity
      in directory
          .list(recursive: true, followLinks: false)
          .handleError(
            (Object _) {},
            test: (error) => error is FileSystemException,
          )) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.lastOrNull ?? '';
    if (name.startsWith('.')) continue;
    if (FileDetails(name: name).category != FileCategory.videos) continue;
    final FileStat stat;
    try {
      stat = await entity.stat();
    } on FileSystemException {
      continue;
    }
    yield VideoItem(
      reference: entity.absolute.uri,
      details: FileDetails(name: name, byteLength: stat.size),
      folder: entity.parent.path,
      volume: folder,
      modified: stat.modified,
    );
  }
}
