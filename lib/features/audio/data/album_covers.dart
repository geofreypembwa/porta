import 'dart:io';
import 'dart:typed_data';

/// Where the cover images the listener chose are kept.
///
/// These are PORTA's own copies. The listener's audio files and the original
/// images are never written to.
abstract interface class CoverFiles {
  Future<Uint8List?> read(String name);
  Future<void> write(String name, Uint8List bytes);
  Future<void> delete(String name);
}

/// Keeps covers as files in a private directory.
class DirectoryCoverFiles implements CoverFiles {
  DirectoryCoverFiles(this._locate);

  final Future<Directory> Function() _locate;

  Future<File> _file(String name) async {
    final directory = await _locate();
    return File('${directory.path}/$name');
  }

  @override
  Future<Uint8List?> read(String name) async {
    try {
      return await (await _file(name)).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String name, Uint8List bytes) async {
    final file = await _file(name);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<void> delete(String name) async {
    try {
      await (await _file(name)).delete();
    } on FileSystemException {
      // Already gone.
    }
  }
}

/// Keeps covers in memory, for tests and for a store with no storage.
class MemoryCoverFiles implements CoverFiles {
  final _files = <String, Uint8List>{};

  List<String> get names => _files.keys.toList();

  @override
  Future<Uint8List?> read(String name) async => _files[name];

  @override
  Future<void> write(String name, Uint8List bytes) async =>
      _files[name] = bytes;

  @override
  Future<void> delete(String name) async => _files.remove(name);
}
