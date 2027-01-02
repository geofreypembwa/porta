import 'dart:io';

import '../files/file_operations.dart';
import 'same_files.dart';

/// Where a file in [folder] on the phone goes on the card: the same folders.
/// Apps' media leaves `Android`, where PORTA would no longer list it.
String cardFolder(
  String folder, {
  required String phone,
  required String card,
}) {
  var parts = folder.startsWith('$phone/')
      ? folder.substring(phone.length + 1).split('/')
      : <String>[];
  if (parts.isNotEmpty && parts.first == 'Android') {
    parts = parts.length > 3 && parts[1] == 'media' ? parts.sublist(3) : [];
  }
  return [card, ...parts].join('/');
}

/// Moves the file at [reference] into [folder] on another storage, and gives
/// where it is then. The original goes only once the copy has been read back
/// and found the same. Nothing is overwritten: a taken name gets a new one.
Future<Uri> moveVerified(
  Uri reference,
  String folder, {
  Future<bool> Function(File original, File copy) same = sameContents,
}) async {
  if (!FileOperations.canModify(reference)) {
    throw const FileOperationException(FileOperationFailure.unsupported);
  }
  final source = File.fromUri(reference);
  // Written under a hidden name first, so a copy that was cut short is never
  // mistaken for the file.
  final part = File(
    '$folder/.porta-moving-${DateTime.now().microsecondsSinceEpoch}',
  );
  var copy = part.uri;
  try {
    if (!await source.exists()) {
      throw const FileOperationException(FileOperationFailure.missing);
    }
    await Directory(folder).create(recursive: true);
    final modified = await source.lastModified();
    await source.copy(part.path);
    // On the card before the original goes, not only in memory.
    final handle = await part.open(mode: FileMode.append);
    try {
      await handle.flush();
    } finally {
      await handle.close();
    }
    if (!await same(source, part)) {
      throw const FileOperationException(FileOperationFailure.failed);
    }
    try {
      await part.setLastModified(modified);
    } on FileSystemException {
      // The date is worth keeping, but not worth failing for.
    }
    copy = await _giveName(part.uri, folder, reference.pathSegments.last);
    await FileOperations.delete(reference);
    return copy;
  } on Exception catch (error) {
    // The original stays, so the copy must not. One that has its name was
    // checked, and is all there is should the original be gone by now.
    if (copy == part.uri || await source.exists()) {
      try {
        await File.fromUri(copy).delete();
      } on FileSystemException {
        // Nothing was written, or the card is gone.
      }
    }
    if (error is FileOperationException) rethrow;
    throw const FileOperationException(FileOperationFailure.failed);
  }
}

Future<Uri> _giveName(Uri part, String folder, String name) async {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  for (var n = 0; n <= 99; n++) {
    final suffix = switch (n) {
      0 => '',
      1 => ' (copy)',
      _ => ' (copy $n)',
    };
    try {
      return await FileOperations.move(
        part,
        folder,
        name: '$stem$suffix$extension',
        nameWasOnDisk: true,
      );
    } on FileOperationException catch (error) {
      if (error.failure != FileOperationFailure.exists) rethrow;
    }
  }
  throw const FileOperationException(FileOperationFailure.exists);
}
