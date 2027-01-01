import 'dart:io';
import 'dart:typed_data';

import 'file_details.dart';

/// An on-demand read capability scoped to one user-selected file.
abstract interface class FileAccess {
  Future<Uint8List> readPrefix(int length);
  Future<Uint8List> readAll({required int maxBytes});
}

abstract interface class PlayableFileAccess {
  Future<MediaLease> openMedia();
}

/// Keeps a picked document readable until the native player stops using it.
class MediaLease {
  const MediaLease(this.uri, {this.release});

  final String uri;
  final Future<void> Function()? release;
}

/// A local filesystem path for a reader that requires seekable access.
abstract interface class DocumentPathAccess {
  Future<DocumentPathLease> openDocumentPath();
}

class DocumentPathLease {
  const DocumentPathLease(this.path, {this.release});

  final String path;
  final Future<void> Function()? release;
}

class SelectedFile {
  const SelectedFile({
    required this.details,
    required this.access,
    this.releaseSelection,
    this.reference,
    this.private = false,
  });

  /// The scheme the players give a [private] file in their queue. Only `file`
  /// and `content` addresses are ever written to history.
  static const privateScheme = 'porta-private';

  /// From Haven: its name stays out of notifications and online lookups, and
  /// it stops when PORTA leaves the screen.
  final bool private;

  final FileDetails details;
  final FileAccess access;
  final Uri? reference;
  final Future<void> Function()? releaseSelection;

  /// The whole file, up to [maxBytes]. Android hands over only 24 MB of
  /// another app's file at once, so a larger one is read from a private copy.
  Future<Uint8List> readWhole({required int maxBytes}) async {
    try {
      return await access.readAll(maxBytes: maxBytes);
    } on FileReadException catch (error) {
      if (error.failure != FileReadFailure.tooLarge ||
          access is! DocumentPathAccess) {
        rethrow;
      }
    }
    final lease = await openDocumentPath();
    try {
      return await LocalFileAccess(lease.path).readAll(maxBytes: maxBytes);
    } finally {
      await lease.release?.call();
    }
  }

  Future<DocumentPathLease> openDocumentPath() async {
    final source = access;
    if (source is DocumentPathAccess) {
      return (source as DocumentPathAccess).openDocumentPath();
    }
    throw const FileReadException(FileReadFailure.inaccessible);
  }

  Future<MediaLease> openMedia() async {
    final source = access;
    if (source is PlayableFileAccess) {
      return (source as PlayableFileAccess).openMedia();
    }
    throw const FileReadException(FileReadFailure.inaccessible);
  }
}

enum FileReadFailure { inaccessible, tooLarge }

class FileReadException implements Exception {
  const FileReadException(this.failure);

  final FileReadFailure failure;
}

class LocalFileAccess
    implements FileAccess, PlayableFileAccess, DocumentPathAccess {
  const LocalFileAccess(this.path);

  final String path;

  Future<File> _regularFile() async {
    final file = File(path).absolute;
    // A desktop chooser can return named pipes and other special paths.
    // Reject them before opening a handle that could wait for a writer.
    if ((await file.stat()).type != FileSystemEntityType.file) {
      throw const FileReadException(FileReadFailure.inaccessible);
    }
    return file;
  }

  @override
  Future<MediaLease> openMedia() async {
    final lease = await openDocumentPath();
    return MediaLease(File(lease.path).uri.toString());
  }

  @override
  Future<DocumentPathLease> openDocumentPath() async {
    try {
      final file = await _regularFile();
      final handle = await file.open();
      await handle.close();
      return DocumentPathLease(file.path);
    } on FileSystemException {
      throw const FileReadException(FileReadFailure.inaccessible);
    }
  }

  @override
  Future<Uint8List> readPrefix(int length) async {
    try {
      final handle = await (await _regularFile()).open();
      try {
        return await handle.read(length);
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      throw const FileReadException(FileReadFailure.inaccessible);
    }
  }

  @override
  Future<Uint8List> readAll({required int maxBytes}) async {
    try {
      final handle = await (await _regularFile()).open();
      try {
        final size = await handle.length();
        if (size > maxBytes) {
          throw const FileReadException(FileReadFailure.tooLarge);
        }
        final bytes = await handle.read(size);
        // Probe the same open file for growth. The common case uses just the
        // original buffer, while appended data is still subject to the cap.
        var extra = await handle.read(1);
        if (extra.isEmpty) return bytes;
        final chunks = BytesBuilder(copy: false)..add(bytes);
        while (extra.isNotEmpty) {
          if (chunks.length + extra.length > maxBytes) {
            throw const FileReadException(FileReadFailure.tooLarge);
          }
          chunks.add(extra);
          final remaining = maxBytes - chunks.length;
          extra = await handle.read(
            remaining < 64 * 1024 ? remaining + 1 : 64 * 1024,
          );
        }
        return chunks.takeBytes();
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      throw const FileReadException(FileReadFailure.inaccessible);
    }
  }
}
