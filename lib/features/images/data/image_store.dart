import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio/data/json_file.dart';

/// Images' own data: saved sorts, list or grid choice, desktop folders and
/// when each image was first found. Favorites and collections stay in
/// PORTA's shared library. Image contents are never stored.
class ImageStore extends ChangeNotifier {
  ImageStore({this._data, this._catalog, this.catalogDelay = Duration.zero});

  factory ImageStore.persistent() {
    Future<File> Function() locate(String name) => () async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve(name));
    };
    return ImageStore(
      data: JsonFile(locate('porta-images-v1.json'), maxBytes: 1 << 20),
      catalog: JsonFile(
        locate('porta-images-catalog-v1.json'),
        maxBytes: 8 << 20,
      ),
      catalogDelay: const Duration(seconds: 3),
    );
  }

  static const maxSeen = 60000;

  final JsonFile? _data;
  final JsonFile? _catalog;
  final Duration catalogDelay;
  Timer? _catalogTimer;
  bool _disposed = false;
  bool storageFailed = false;

  final _sorts = <String, (String, bool)>{};
  final _grid = <String, bool>{};
  final _folders = <String>[];
  final _seen = <String, int>{};

  /// Folders added on desktop. Android uses the device index instead.
  List<String> get folders => List.unmodifiable(_folders);

  Future<void> addFolder(String path) {
    if (_folders.contains(path)) return Future.value();
    _folders.add(path);
    return _save();
  }

  Future<void> removeFolder(String path) {
    _folders.remove(path);
    return _save();
  }

  Future<void> load() async {
    try {
      final data = await _data?.read() ?? const <String, dynamic>{};
      if (data['sorts'] case final Map<String, dynamic> sorts) {
        for (final MapEntry(:key, :value) in sorts.entries) {
          if (key.length <= 80 &&
              value is List &&
              value.length == 2 &&
              value[0] is String &&
              value[1] is bool) {
            _sorts[key] = (value[0] as String, value[1] as bool);
          }
        }
      }
      if (data['grid'] case final Map<String, dynamic> grid) {
        for (final MapEntry(:key, :value) in grid.entries) {
          if (key.length <= 80 && value is bool) _grid[key] = value;
        }
      }
      if (data['folders'] case final List<dynamic> folders) {
        _folders.addAll(
          folders.whereType<String>().where((f) => f.length <= 4096).take(50),
        );
      }
      final catalog = await _catalog?.read() ?? const <String, dynamic>{};
      if (catalog['seen'] case final Map<String, dynamic> seen) {
        for (final MapEntry(:key, :value) in seen.entries.take(maxSeen)) {
          if (value is int) _seen[key] = value;
        }
      }
    } on Exception {
      // Damaged data: start with defaults and leave the file untouched until
      // something is saved.
      storageFailed = true;
    }
    _notify();
  }

  // Preferences -------------------------------------------------------------

  /// The saved sort for a list, such as `all` or `favorites`.
  (String, bool)? sortFor(String context) => _sorts[context];

  Future<void> setSort(String context, String field, bool descending) {
    _sorts[context] = (field, descending);
    return _save();
  }

  /// Whether a list shows thumbnails in a grid. Lists default to rows.
  bool gridFor(String context) => _grid[context] ?? false;

  Future<void> setGrid(String context, bool grid) {
    _grid[context] = grid;
    return _save();
  }

  /// Forgets every saved sort and view choice. Folders are kept.
  Future<void> resetPreferences() {
    _sorts.clear();
    _grid.clear();
    return _save();
  }

  // Discovery ---------------------------------------------------------------

  DateTime? firstSeen(Uri reference) {
    final stamp = _seen[reference.toString()];
    return stamp == null ? null : DateTime.fromMillisecondsSinceEpoch(stamp);
  }

  /// Records the discovery time of new images. Existing dates are never
  /// reset, so Recently added survives refreshes.
  void markSeen(Iterable<Uri> references) {
    final now = DateTime.now().millisecondsSinceEpoch;
    var added = false;
    for (final reference in references) {
      if (_seen.length >= maxSeen) break;
      if (_seen.putIfAbsent(reference.toString(), () => now) == now) {
        added = true;
      }
    }
    if (added) _scheduleCatalog();
  }

  // Persistence -------------------------------------------------------------

  Map<String, Object?> _toJson() => {
    'folders': _folders,
    'grid': _grid,
    'sorts': {
      for (final MapEntry(:key, :value) in _sorts.entries)
        key: [value.$1, value.$2],
    },
  };

  Future<void> _save() async {
    _notify();
    final data = _data;
    if (data == null) return;
    try {
      await data.write(_toJson());
      if (storageFailed) {
        storageFailed = false;
        _notify();
      }
    } on Exception {
      storageFailed = true;
      _notify();
      rethrow;
    }
  }

  void _scheduleCatalog() {
    final catalog = _catalog;
    if (catalog == null) return;
    _catalogTimer?.cancel();
    _catalogTimer = Timer(catalogDelay, () {
      unawaited(
        catalog
            .write({'seen': Map<String, int>.of(_seen)})
            .catchError((Object _) {}),
      );
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final pending = _catalogTimer?.isActive ?? false;
    _catalogTimer?.cancel();
    final catalog = _catalog;
    if (catalog != null && pending) {
      unawaited(
        catalog
            .write({'seen': Map<String, int>.of(_seen)})
            .catchError((Object _) {}),
      );
    }
    super.dispose();
  }
}
