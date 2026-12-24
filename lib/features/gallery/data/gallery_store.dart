import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio/data/json_file.dart';

/// Gallery's own choices: which folders it shows and how large thumbnails
/// are. It keeps nothing about single files.
class GalleryStore extends ChangeNotifier {
  GalleryStore({this._data});

  factory GalleryStore.persistent() => GalleryStore(
    data: JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('porta-gallery-v1.json'));
    }, maxBytes: 1 << 20),
  );

  static const maxFolders = 200;

  /// Thumbnail sizes, largest first.
  static const densities = 3;

  final JsonFile? _data;
  final _folders = <String>[];
  bool _camera = true;
  int _density = 1;
  bool _disposed = false;
  bool storageFailed = false;

  /// Whether the camera's files are shown.
  bool get camera => _camera;

  /// Folders the person added, with everything below them.
  List<String> get folders => List.unmodifiable(_folders);
  int get density => _density;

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

  Future<void> _save() async {
    if (!_disposed) notifyListeners();
    try {
      await _data?.write({
        'camera': _camera,
        'density': _density,
        'folders': _folders,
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
