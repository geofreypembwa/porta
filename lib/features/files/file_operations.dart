import 'dart:io';
import 'dart:typed_data';

/// Why a file operation did not happen.
enum FileOperationFailure {
  /// The file is not a plain path PORTA may change, for example a document
  /// opened through the system picker.
  unsupported(
    'PORTA can only change files it can reach by path. Files opened through the system picker cannot be changed here.',
  ),
  invalidName('Use a name without slashes or colons, up to 255 characters.'),
  reservedName(
    'Windows cannot keep that name, such as CON or one ending in a dot. Choose another.',
  ),
  exists('A file with that name is already in that folder.'),
  missing('PORTA can no longer find this file.'),
  denied('Android or this device did not allow that change.'),
  failed(
    'PORTA could not finish the change. The original file was left as it was.',
  );

  const FileOperationFailure(this.message);
  final String message;
}

class FileOperationException implements Exception {
  const FileOperationException(this.failure);

  final FileOperationFailure failure;

  String get message => failure.message;
}

/// Renames, copies, moves and deletes files that PORTA reaches by path.
///
/// Nothing here overwrites an existing file. A move across storage volumes
/// copies, checks the size, and only then removes the original.
class FileOperations {
  const FileOperations._();

  /// Whether PORTA can change the file behind [reference].
  static bool canModify(Uri reference) => reference.scheme == 'file';

  /// Names that are devices to Windows, whatever their ending: writing to one
  /// would not make a file.
  static final _device = RegExp(
    r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]) *(\..*)?$',
    caseSensitive: false,
  );

  /// Returns the problem with [name], or null when it is a usable file name.
  /// [windows] adds that system's own rules; it is the system PORTA is on.
  static FileOperationFailure? checkName(String name, {bool? windows}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.length > 255 ||
        trimmed.contains(RegExp(r'[\\/:*?"<>|\x00-\x1f]'))) {
      return FileOperationFailure.invalidName;
    }
    // Windows drops a dot at the end, so another file could be meant.
    if ((windows ?? Platform.isWindows) &&
        (trimmed.endsWith('.') || _device.hasMatch(trimmed))) {
      return FileOperationFailure.reservedName;
    }
    return null;
  }

  static File _source(Uri reference) {
    if (!canModify(reference)) {
      throw const FileOperationException(FileOperationFailure.unsupported);
    }
    return File.fromUri(reference);
  }

  static Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FileOperationException {
      rethrow;
    } on PathNotFoundException {
      throw const FileOperationException(FileOperationFailure.missing);
    } on PathAccessException {
      throw const FileOperationException(FileOperationFailure.denied);
    } on FileSystemException {
      throw const FileOperationException(FileOperationFailure.failed);
    }
  }

  /// Gives the file a new [name] in the same folder.
  static Future<Uri> rename(Uri reference, String name) => _guard(() async {
    final source = _source(reference);
    final problem = checkName(name);
    if (problem != null) throw FileOperationException(problem);
    if (!await source.exists()) {
      throw const FileOperationException(FileOperationFailure.missing);
    }
    final target = File(_join(source.parent.path, name.trim()));
    if (target.path == source.path) return reference;
    // Where the file system takes no notice of case (Windows, memory cards),
    // a name that differs only in case is already "taken" by this very file.
    if (target.path.toLowerCase() == source.path.toLowerCase() &&
        await _taken(target) &&
        await FileSystemEntity.identical(source.path, target.path)) {
      return (await source.rename(target.path)).uri;
    }
    await _reserve(target);
    try {
      return (await source.rename(target.path)).uri;
    } on FileSystemException {
      await _discard(target);
      rethrow;
    }
  });

  /// Copies the file into [folder] under a free name and returns the copy.
  static Future<Uri> copy(Uri reference, String folder) => _guard(() async {
    final source = _source(reference);
    if (!await source.exists()) {
      throw const FileOperationException(FileOperationFailure.missing);
    }
    final target = await _reserveFreeName(folder, _nameOf(source.path));
    try {
      await _copyChecked(source, target);
      return target.uri;
    } on Exception {
      await _discard(target);
      rethrow;
    }
  });

  /// Writes [bytes] as a new file in the folder of [reference], named [name] or,
  /// when that is taken, `name (copy).ext`, `name (copy 2).ext` and so on. The
  /// original and every existing file are left alone. A partly written file is
  /// removed again.
  static Future<Uri> saveNewNextTo(
    Uri reference,
    String name,
    Uint8List bytes,
  ) => _guard(() async {
    final source = _source(reference);
    final problem = checkName(name);
    if (problem != null) throw FileOperationException(problem);
    final target = await _reserveFreeName(source.parent.path, name.trim());
    try {
      await target.writeAsBytes(bytes, flush: true);
      if (await target.length() != bytes.length) {
        throw const FileOperationException(FileOperationFailure.failed);
      }
      return target.uri;
    } on Exception {
      await _discard(target);
      rethrow;
    }
  });

  /// Moves the file into [folder], optionally under a different [name]. A name
  /// already used there is an error. The folder is created when it is missing.
  ///
  /// [nameWasOnDisk] accepts a [name] the file system already held, such as
  /// `Part 1: start.pdf`, which PORTA would refuse as a new name.
  static Future<Uri> move(
    Uri reference,
    String folder, {
    String? name,
    bool nameWasOnDisk = false,
  }) => _guard(() async {
    final source = _source(reference);
    if (!await source.exists()) {
      throw const FileOperationException(FileOperationFailure.missing);
    }
    if (name != null && !nameWasOnDisk) {
      final problem = checkName(name);
      if (problem != null) throw FileOperationException(problem);
    }
    await Directory(folder).create(recursive: true);
    final target = File(_join(folder, name ?? _nameOf(source.path)));
    if (target.path == source.path) return reference;
    await _reserve(target);
    try {
      try {
        return (await source.rename(target.path)).uri;
      } on FileSystemException {
        await _copyChecked(source, target);
        await source.delete();
        return target.uri;
      }
    } on Exception {
      await _discard(target);
      rethrow;
    }
  });

  /// Deletes the file. This cannot be undone.
  static Future<void> delete(Uri reference) => _guard(() async {
    final source = _source(reference);
    if (!await source.exists()) {
      throw const FileOperationException(FileOperationFailure.missing);
    }
    await source.delete();
  });

  static Future<bool> _taken(File target) async =>
      await FileSystemEntity.type(target.path, followLinks: false) !=
      FileSystemEntityType.notFound;

  static Future<void> _reserve(File target) async {
    try {
      // Reserve the name atomically so two simultaneous PORTA operations
      // cannot pick the same destination.
      await target.create(exclusive: true);
    } on FileSystemException {
      if (await _taken(target)) {
        throw const FileOperationException(FileOperationFailure.exists);
      }
      rethrow;
    }
  }

  static Future<File> _reserveFreeName(String folder, String name) async {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final extension = dot > 0 ? name.substring(dot) : '';
    for (var n = 0; n <= 999; n++) {
      final filename = switch (n) {
        0 => name,
        1 => '$stem (copy)$extension',
        _ => '$stem (copy $n)$extension',
      };
      final candidate = File(_join(folder, filename));
      try {
        await _reserve(candidate);
        return candidate;
      } on FileOperationException catch (error) {
        if (error.failure != FileOperationFailure.exists) rethrow;
      }
    }
    throw const FileOperationException(FileOperationFailure.failed);
  }

  static Future<void> _copyChecked(File source, File target) async {
    final size = await source.length();
    await source.openRead().pipe(target.openWrite());
    if (await target.length() != size || await source.length() != size) {
      throw const FileOperationException(FileOperationFailure.failed);
    }
  }

  static Future<void> _discard(File target) async {
    try {
      await target.delete();
    } on FileSystemException {
      // Keep the original error when cleanup is blocked by the filesystem.
    }
  }

  static String _nameOf(String path) =>
      path.substring(path.lastIndexOf(RegExp(r'[/\\]')) + 1);

  static String _join(String folder, String name) =>
      folder.endsWith('/') || folder.endsWith(r'\')
      ? '$folder$name'
      : '$folder${Platform.pathSeparator}$name';
}
