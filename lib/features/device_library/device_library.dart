import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../files/file_details.dart';
import '../files/system_file_picker.dart' show storageVolumeChanges;
import '../library/local_library.dart';

enum DeviceAccess { unavailable, limited, granted }

enum StorageVolumeKind { internal, sdCard, connected }

class DeviceVolume {
  const DeviceVolume({
    required this.id,
    required this.name,
    this.volumeId,
    this.rootUri,
    this.primary = false,
    this.removable = false,
    this.readOnly = false,
    this.downloadsUri,
  });

  factory DeviceVolume.fromMap(Map<Object?, Object?> map) {
    Uri? parseUri(Object? raw) =>
        raw is String && raw.isNotEmpty ? Uri.tryParse(raw) : null;

    final id = map['id'] as String? ?? '';
    return DeviceVolume(
      id: id,
      volumeId: map['volumeId'] as String?,
      name: map['name'] as String? ?? id,
      rootUri:
          parseUri(map['rootUri']) ??
          (id.startsWith('/') ? DirectoryUri.fromPath(id) : null),
      primary: map['primary'] == true,
      removable: map['removable'] == true,
      readOnly: map['readOnly'] == true,
      downloadsUri: parseUri(map['downloadsUri']),
    );
  }

  final String id;
  final String? volumeId;
  final String name;
  final Uri? rootUri;
  final bool primary;
  final bool removable;
  final bool readOnly;
  final Uri? downloadsUri;

  /// Classifies mounted Android storage into internal storage, SD card, or
  /// another connected volume (for example a USB OTG drive).
  StorageVolumeKind get kind {
    if (primary) return StorageVolumeKind.internal;
    final lower = name.toLowerCase();
    if (lower.contains('usb') ||
        lower.contains('otg') ||
        lower.contains('mass storage') ||
        lower.contains('flash') ||
        (lower.contains('drive') && !lower.contains('sd'))) {
      return StorageVolumeKind.connected;
    }
    if (removable) return StorageVolumeKind.sdCard;
    return StorageVolumeKind.connected;
  }
}

class DirectoryUri {
  const DirectoryUri._();

  static Uri fromPath(String path) => Uri.directory(path);
}

class DeviceFile {
  const DeviceFile(this.file, this.parent, this.volume, {this.modified});

  factory DeviceFile.fromMap(Map<Object?, Object?> map) => DeviceFile(
    LibraryFile(
      Uri.parse(map['uri'] as String),
      FileDetails(
        name: map['name'] as String,
        byteLength: map['bytes'] as int?,
      ),
    ),
    map['parent'] as String,
    map['volume'] as String?,
    modified: switch (map['modified']) {
      final int stamp when stamp > 0 => DateTime.fromMillisecondsSinceEpoch(
        stamp,
      ),
      _ => null,
    },
  );

  final LibraryFile file;
  final String parent;
  final String? volume;
  final DateTime? modified;
}

class DevicePage {
  const DevicePage(
    this.files, {
    this.hasMore = false,
    this.pageSize = 60,
    this.partial = false,
  });

  final List<DeviceFile> files;
  final bool hasMore;
  final int pageSize;

  /// A scan is not finished, so files it has not reached yet are missing.
  final bool partial;
}

/// One folder and the room the files right in it take.
class FolderUse {
  const FolderUse(this.path, {required this.bytes, required this.files});

  final String path;
  final int bytes;
  final int files;
}

/// Room on one storage, in bytes.
class VolumeSpace {
  const VolumeSpace(
    this.name, {
    required this.total,
    required this.free,
    this.id = '',
    this.bytes = const {},
  });

  /// The storage's root folder.
  final String id;

  /// Indexed bytes on this storage, by kind.
  final Map<String, int> bytes;
  final String name;
  final int total;
  final int free;
}

/// What takes up the storages PORTA may read.
class DeviceSummary {
  const DeviceSummary({this.volumes = const [], this.bytes = const {}});

  final List<VolumeSpace> volumes;

  /// Indexed bytes by kind: images, videos, audio, documents and other.
  final Map<String, int> bytes;
}

class DeviceLibrary extends ChangeNotifier {
  DeviceLibrary({
    required this.android,
    this.channel = const MethodChannel('porta/file_picker'),
  }) {
    if (android && channel.name == 'porta/file_picker') {
      _volumeSubscription = storageVolumeChanges.listen(
        (_) => unawaited(sync()),
      );
    }
  }

  final bool android;
  final MethodChannel channel;
  StreamSubscription<void>? _volumeSubscription;
  Timer? _poll;
  bool _disposed = false;
  bool _checking = false;
  bool _retryAccess = false;
  bool _autoStart = false;
  bool _startWhenIdle = false;

  DeviceAccess access = DeviceAccess.unavailable;
  bool running = false;
  bool paused = false;
  bool incomplete = true;
  bool includeHidden = false;

  /// Whether pictures and videos under Android/media are listed too.
  bool appMedia = false;
  bool failed = false;
  int skipped = 0;

  /// Goes up when [forget] drops files, so lists read the index again.
  int forgotten = 0;
  Map<String, int> counts = const {};

  /// Folders left out of the library. PORTA never lists or scans them.
  List<String> excluded = const [];
  Map<String, String> volumes = const {};
  List<DeviceVolume> mountedVolumes = const [];
  DateTime? lastScan;

  /// First internal primary storage volume, when available.
  DeviceVolume? get internalVolume {
    for (final volume in mountedVolumes) {
      if (volume.primary) return volume;
    }
    return mountedVolumes.firstOrNull;
  }

  /// Removable SD card volume, when mounted.
  DeviceVolume? get sdCardVolume {
    for (final volume in mountedVolumes) {
      if (!volume.primary && volume.kind == StorageVolumeKind.sdCard) {
        return volume;
      }
    }
    return null;
  }

  /// Additional removable/external storage (for example USB OTG or extra cards).
  List<DeviceVolume> get connectedVolumes {
    final primarySd = sdCardVolume;
    return [
      for (final volume in mountedVolumes)
        if (!volume.primary && !identical(volume, primarySd)) volume,
    ];
  }

  int get count => counts.values.fold(0, (total, count) => total + count);

  String get statusMessage {
    if (access == DeviceAccess.unavailable) {
      return 'Scanning is not available.';
    }
    if (access == DeviceAccess.limited) {
      return 'Allow file access to search this device.';
    }
    if (failed) return 'Library refresh failed. Try refreshing again.';
    if (running) return 'Finding files on your device… $count found';
    if (paused) {
      return 'Scanning is paused.';
    }
    if (volumes.isEmpty) return 'No shared storage volumes are available.';
    if (incomplete) return 'The library is incomplete. Refresh to continue.';
    if (skipped > 0) {
      return '$count files indexed · $skipped folders unavailable';
    }
    return count == 0 ? 'No files found yet.' : '$count files indexed';
  }

  Future<void> sync({bool autoStart = false}) async {
    if (!android || _disposed) return;
    _autoStart |= autoStart;
    if (_checking) {
      _retryAccess = true;
      return;
    }
    _checking = true;
    try {
      do {
        _retryAccess = false;
        final shouldStart = _autoStart || _startWhenIdle;
        _autoStart = false;
        final data = await channel.invokeMapMethod<Object?, Object?>(
          'deviceIndexStatus',
        );
        if (_disposed) return;
        access =
            DeviceAccess.values.asNameMap()[data?['access']] ??
            DeviceAccess.unavailable;
        running = data?['running'] == true;
        failed = data?['failed'] == true;
        paused = data?['paused'] == true;
        incomplete = data?['incomplete'] == true;
        includeHidden = data?['hidden'] == true;
        appMedia = data?['appMedia'] == true;
        skipped = (data?['skipped'] as int?) ?? 0;
        counts = (data?['counts'] as Map?)?.cast<String, int>() ?? {};
        excluded = [
          for (final path in (data?['excluded'] as List? ?? const []))
            if (path is String) path,
        ];
        lastScan = switch (data?['last']) {
          final int stamp => DateTime.fromMillisecondsSinceEpoch(stamp),
          _ => null,
        };
        final rawVolumes = (data?['volumes'] as List? ?? []).cast<Map>();
        volumes = {
          for (final volume in rawVolumes)
            volume['id'] as String: volume['name'] as String,
        };
        final rawMounted = (data?['mountedVolumes'] as List?)?.cast<Map>();
        mountedVolumes = [
          for (final volume in rawMounted ?? rawVolumes)
            DeviceVolume.fromMap(volume),
        ];
        _startWhenIdle = shouldStart && running;
        if (shouldStart &&
            access == DeviceAccess.granted &&
            !paused &&
            !running &&
            !failed &&
            incomplete &&
            volumes.isNotEmpty) {
          await channel.invokeMethod<void>('deviceIndexStart', {
            'refresh': false,
          });
          if (_disposed) return;
          running = true;
        }
        notifyListeners();
      } while (_retryAccess);
      _poll?.cancel();
      if (running) {
        _poll = Timer(const Duration(milliseconds: 900), sync);
      }
    } on PlatformException {
      if (!_disposed) {
        failed = true;
        running = false;
        notifyListeners();
      }
    } on MissingPluginException {
      if (!_disposed) {
        access = DeviceAccess.unavailable;
        running = false;
        notifyListeners();
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> openSettings() =>
      channel.invokeMethod<void>('sharedStorageSettings');

  Future<void> refresh() => _command('deviceIndexStart', {'refresh': true});

  /// What a refresh gesture does: looks for new, moved and deleted files when
  /// PORTA may read the device and no scan is already running (a running one
  /// will find them). False when it cannot, so the caller re-reads PORTA's own
  /// index instead. The lists follow when a scan finishes.
  Future<bool> rescan() async {
    if (access != DeviceAccess.granted) return false;
    if (!running) await refresh();
    return true;
  }

  /// Looks for new, moved and deleted files when the last finished scan is
  /// older than [age]. Leaves a running, paused or unfinished scan alone.
  Future<void> refreshIfOlder(Duration age) async {
    final last = lastScan;
    if (access != DeviceAccess.granted || running || paused || incomplete) {
      return;
    }
    if (last == null || DateTime.now().difference(last) < age) return;
    await refresh();
  }

  Future<void> resume() => _command('deviceIndexStart', {'resume': true});

  Future<void> pause() => _command('deviceIndexCancel');
  Future<void> clear() => _command('deviceIndexClear');

  /// Leaves [path] and everything in it out of the library.
  Future<void> exclude(String path) =>
      _command('deviceIndexExclude', {'path': path, 'exclude': true});

  /// Brings an excluded folder back. The library is refreshed to find it.
  Future<void> include(String path) =>
      _command('deviceIndexExclude', {'path': path, 'exclude': false});

  /// Drops files PORTA renamed, moved or deleted from the index right away.
  /// A [refresh] afterwards finds the ones that now live somewhere else.
  Future<void> forget(Iterable<String> paths) {
    final list = paths.toList();
    if (list.isEmpty) return Future.value();
    forgotten++;
    return _command('deviceIndexForget', {'paths': list});
  }

  Future<void> setAppMedia(bool include) =>
      _command('deviceIndexAppMedia', {'include': include});

  Future<void> setHidden(bool include) =>
      _command('deviceIndexHidden', {'include': include});

  Future<void> _command(String method, [Map<String, Object?>? args]) async {
    try {
      await channel.invokeMethod<void>(method, args);
      await sync();
    } on PlatformException {
      if (!_disposed) {
        failed = true;
        notifyListeners();
      }
    }
  }

  Future<DevicePage> page({
    required String query,
    required String? kind,
    required String? volume,
    required String order,
    required int offset,
    String? extension,
    String? folder,

    /// Only the files right in this folder.
    String? parent,

    /// How many files to return, up to 500. The index's own page when null.
    int? limit,
  }) async {
    if (access != DeviceAccess.granted) return const DevicePage([]);
    final result = await channel.invokeMapMethod<Object?, Object?>(
      'deviceIndexPage',
      {
        'query': query,
        'kind': kind,
        'volume': volume,
        'order': order,
        'offset': offset,
        'extension': extension,
        'folder': folder,
        'parent': ?parent,
        'limit': ?limit,
      },
    );
    return DevicePage(
      (result?['items'] as List? ?? [])
          .cast<Map<Object?, Object?>>()
          .map(DeviceFile.fromMap)
          .toList(),
      hasMore: result?['hasMore'] == true,
      pageSize: result?['pageSize'] as int? ?? 60,
      partial: result?['partial'] == true,
    );
  }

  /// Null when PORTA may not read the storage or the phone cannot say.
  Future<DeviceSummary?> summary() async {
    if (access != DeviceAccess.granted) return null;
    try {
      final result = await channel.invokeMapMethod<String, Object?>(
        'deviceIndexSummary',
      );
      if (result == null) return null;
      return DeviceSummary(
        volumes: [
          for (final volume in result['volumes'] as List? ?? const [])
            if (volume case final Map<Object?, Object?> map)
              VolumeSpace(
                map['name'] as String? ?? 'Storage',
                total: map['total'] as int? ?? 0,
                free: map['free'] as int? ?? 0,
                id: map['id'] as String? ?? '',
                bytes: (map['bytes'] as Map?)?.cast<String, int>() ?? const {},
              ),
        ],
        bytes: (result['bytes'] as Map? ?? const {}).cast<String, int>(),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The folders whose own files take the most room, biggest first. Empty
  /// when PORTA may not read the storage or the phone cannot say.
  Future<List<FolderUse>> folders() async {
    if (access != DeviceAccess.granted) return const [];
    try {
      final result = await channel.invokeMapMethod<String, Object?>(
        'deviceIndexFolders',
      );
      return [
        for (final item in result?['items'] as List? ?? const [])
          if (item case final Map<Object?, Object?> map)
            if (map['path'] case final String path)
              FolderUse(
                path,
                bytes: map['bytes'] as int? ?? 0,
                files: map['files'] as int? ?? 0,
              ),
      ];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Files whose size another file has too, biggest first. [DevicePage.hasMore]
  /// says the phone held more than were returned.
  Future<DevicePage> sameSize() async {
    if (access != DeviceAccess.granted) return const DevicePage([]);
    try {
      final result = await channel.invokeMapMethod<Object?, Object?>(
        'deviceIndexSameSize',
      );
      return DevicePage(
        (result?['items'] as List? ?? [])
            .cast<Map<Object?, Object?>>()
            .map(DeviceFile.fromMap)
            .toList(),
        hasMore: result?['hasMore'] == true,
      );
    } on PlatformException {
      return const DevicePage([]);
    } on MissingPluginException {
      return const DevicePage([]);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _volumeSubscription?.cancel();
    _poll?.cancel();
    super.dispose();
  }
}
