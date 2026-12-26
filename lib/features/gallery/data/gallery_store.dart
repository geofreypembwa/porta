import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio/data/json_file.dart';

/// Gallery's own choices: which folders it shows, how large thumbnails are,
/// and the cover and pinning of albums. The albums themselves are the
/// library's collections.
class GalleryStore extends ChangeNotifier {
  GalleryStore({this._data});

  factory GalleryStore.persistent() => GalleryStore(
    data: JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('porta-gallery-v1.json'));
    }, maxBytes: 1 << 20),
  );

  static const maxFolders = 200;
  static const maxAlbums = 30;
  static const maxHidden = 500;

  /// Thumbnail sizes, largest first.
  static const densities = 3;

  final JsonFile? _data;
  final _folders = <String>[];
  final _covers = <String, String>{};
  final _pinned = <String>[];
  final _hidden = <String>{};
  bool _camera = true;
  int _density = 1;
  bool _disposed = false;
  bool storageFailed = false;

  /// Whether the camera's files are shown.
  bool get camera => _camera;

  /// Folders the person added, with everything below them.
  List<String> get folders => List.unmodifiable(_folders);
  int get density => _density;

  /// Names of the albums kept among the pinned ones.
  List<String> get pinned => List.unmodifiable(_pinned);

  /// Memories not to be shown again, named by date or period.
  Set<String> get hidden => Set.unmodifiable(_hidden);

  /// The picture chosen for [album], or null for its newest.
  Uri? cover(String album) => switch (_covers[album]) {
    final cover? => Uri.tryParse(cover),
    null => null,
  };

  Future<void> load() async {
    try {
      final data = await _data?.read() ?? const <String, dynamic>{};
      if (data['camera'] case final bool camera) _camera = camera;
      if (data['density'] case final int density
          when density >= 0 && density < densities) {
        _density = density;
      }
      if (data['folders'] case final List<dynamic> folders) {
        _folders.addAll(
          folders
              .whereType<String>()
              .where((f) => f.isNotEmpty && f.length <= 4096)
              .toSet()
              .take(maxFolders),
        );
      }
      if (data['covers'] case final Map<String, dynamic> covers) {
        for (final MapEntry(:key, :value) in covers.entries.take(maxAlbums)) {
          if (value is String && value.length <= 4096) _covers[key] = value;
        }
      }
      if (data['pinned'] case final List<dynamic> pinned) {
        _pinned.addAll(pinned.whereType<String>().toSet().take(maxAlbums));
      }
      if (data['hidden'] case final List<dynamic> hidden) {
        _hidden.addAll(
          hidden
              .whereType<String>()
              .where((id) => id.length <= 40)
              .take(maxHidden),
        );
      }
    } on Exception {
      // Damaged data: start with defaults and leave the file untouched until
      // something is saved.
      storageFailed = true;
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> setCamera(bool value) {
    _camera = value;
    return _save();
  }

  Future<void> setDensity(int value) {
    final next = value.clamp(0, densities - 1);
    if (next == _density) return Future.value();
    _density = next;
    return _save();
  }

  Future<void> addFolder(String path) {
    if (_folders.contains(path) || _folders.length >= maxFolders) {
      return Future.value();
    }
    _folders.add(path);
    return _save();
  }

  Future<void> removeFolder(String path) {
    if (!_folders.remove(path)) return Future.value();
    return _save();
  }

  Future<void> setCover(String album, Uri reference) {
    if (!_covers.containsKey(album) && _covers.length >= maxAlbums) {
      return Future.value();
    }
    _covers[album] = reference.toString();
    return _save();
  }

  Future<void> setPinned(String album, bool pinned) {
    if (pinned == _pinned.contains(album) ||
        pinned && _pinned.length >= maxAlbums) {
      return Future.value();
    }
    pinned ? _pinned.add(album) : _pinned.remove(album);
    return _save();
  }

  Future<void> renameAlbum(String from, String to) {
    final cover = _covers.remove(from);
    if (cover != null) _covers[to] = cover;
    final at = _pinned.indexOf(from);
    if (at >= 0) _pinned[at] = to;
    return _save();
  }

  Future<void> forgetAlbum(String album) {
    _covers.remove(album);
    _pinned.remove(album);
    return _save();
  }

  Future<void> hideMemory(String id) {
    // Full: the oldest choice makes room.
    if (_hidden.length >= maxHidden) _hidden.remove(_hidden.first);
    _hidden.add(id);
    return _save();
  }

  Future<void> showHiddenMemories() {
    _hidden.clear();
    return _save();
  }

  Future<void> _save() async {
    if (!_disposed) notifyListeners();
    try {
      await _data?.write({
        'camera': _camera,
        'density': _density,
        'folders': _folders,
        'covers': _covers,
        'pinned': _pinned,
        'hidden': _hidden.toList(),
      });
      storageFailed = false;
    } on Exception {
      // The choice holds for this session.
      storageFailed = true;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
