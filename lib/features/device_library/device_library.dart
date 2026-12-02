import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../files/file_details.dart';
import '../library/local_library.dart';

enum DeviceAccess { unavailable, limited, granted }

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
  const DevicePage(this.files, {this.hasMore = false, this.pageSize = 60});

  final List<DeviceFile> files;
  final bool hasMore;
  final int pageSize;
}

class DeviceLibrary extends ChangeNotifier {
  DeviceLibrary({
    required this.android,
    this.channel = const MethodChannel('porta/file_picker'),
  });

  final bool android;
  final MethodChannel channel;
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
  bool failed = false;
  int skipped = 0;
  Map<String, int> counts = const {};

  /// Folders left out of the library. PORTA never lists or scans them.
  List<String> excluded = const [];
  Map<String, String> volumes = const {};
  DateTime? lastScan;

  int get count => counts.values.fold(0, (total, count) => total + count);

  String get statusMessage {
    if (access == DeviceAccess.unavailable) {
      return 'Device indexing is unavailable in this build.';
    }
    if (access == DeviceAccess.limited) {
      return 'Enable shared storage access to search your device library.';
    }
    if (failed) return 'Library refresh failed. Try refreshing again.';
    if (running) return 'Finding files on your device… $count found';
    if (paused) {
      return 'Device library indexing is paused. Resume to continue.';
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
        volumes = {
          for (final volume in (data?['volumes'] as List? ?? []).cast<Map>())
            volume['id'] as String: volume['name'] as String,
        };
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

  Future<void> resume() => _command('deviceIndexStart', {'resume': true});

  Future<void> pause() => _command('deviceIndexCancel');
  Future<void> clear() => _command('deviceIndexClear');

  /// Leaves [path] and everything in it out of the library.
  Future<void> exclude(String path) =>
      _command('deviceIndexExclude', {'path': path, 'exclude': true});

  /// Brings an excluded folder back. The library is refreshed to find it.
  Future<void> include(String path) =>
      _command('deviceIndexExclude', {'path': path, 'exclude': false});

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
      },
    );
    return DevicePage(
      (result?['items'] as List? ?? [])
          .cast<Map<Object?, Object?>>()
          .map(DeviceFile.fromMap)
          .toList(),
      hasMore: result?['hasMore'] == true,
      pageSize: result?['pageSize'] as int? ?? 60,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    super.dispose();
  }
}
