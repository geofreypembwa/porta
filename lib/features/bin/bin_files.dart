import 'dart:convert';
import 'dart:io';

import '../files/file_operations.dart';
import 'bin_item.dart';

/// The file side of the bin: where it is, and moving files in and out.
///
/// A deleted file is renamed into a hidden folder on the same storage, so it
/// is instant, cannot be half done and keeps the bytes. Only [deleteForever]
/// removes anything.
class BinFiles {
  const BinFiles._();

  /// The bin folder's name. It sits at the top of the storage the file is on,
  /// and holds a `.nomedia` file so other apps do not list what is inside.
  static const folderName = '.porta-bin';

  /// Whether [reference] is a file inside a bin folder.
  static bool holds(Uri reference) =>
      reference.scheme == 'file' && reference.pathSegments.contains(folderName);

  /// The bin folder for a file at [path]: the storage volume root when the
  /// path is on shared storage or a memory card, otherwise the file's own
  /// folder.
  static String folderFor(String path) {
    final emulated = RegExp(r'^(/storage/emulated/\d+)(/|$)').firstMatch(path);
    if (emulated != null) return '${emulated.group(1)}/$folderName';
    final card = RegExp(r'^(/storage/[^/]+)(/|$)').firstMatch(path);
    if (card != null) return '${card.group(1)}/$folderName';
    final sdcard = RegExp(r'^(/sdcard)(/|$)').firstMatch(path);
    if (sdcard != null) return '${sdcard.group(1)}/$folderName';
    return '${_split(path).$1}${Platform.pathSeparator}$folderName';
  }

  /// The record for the file at [reference], and the place it will wait in.
  /// Nothing is moved yet.
  static BinItem plan(
    Uri reference, {
    required DateTime at,
    int? bytes,
    String? title,
    String? artist,
  }) {
    final path = reference.toFilePath();
    final name = _split(path).$2;
    // The leading dot hides it from scans; the stamp keeps two files with the
    // same name apart.
    final stored = '.${at.microsecondsSinceEpoch}-${_storable(name)}';
    return BinItem(
      original: reference,
      stored: Uri.file('${folderFor(path)}${Platform.pathSeparator}$stored'),
      name: name,
      deletedAt: at,
      bytes: bytes,
      title: title,
      artist: artist,
    );
  }

  /// Moves the file of a planned [item] into the bin.
  static Future<void> moveIn(BinItem item) async {
    final (folder, name) = _split(item.stored.toFilePath());
    await FileOperations.move(item.original, folder, name: name);
    try {
      final marker = File('$folder${Platform.pathSeparator}.nomedia');
      if (!await marker.exists()) await marker.create();
    } on FileSystemException {
      // The marker only keeps other apps from listing the bin.
    }
  }

  /// Puts a file back in its folder and returns where it landed. When the old
  /// name is taken the file comes back as "name (restored)".
  static Future<Uri> restore(BinItem item) async {
    // The name on disk, which may hold characters a new name could not.
    final (folder, name) = _split(item.original.toFilePath());
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final extension = dot > 0 ? name.substring(dot) : '';
    for (var n = 0; n <= 99; n++) {
      final suffix = switch (n) {
        0 => '',
        1 => ' (restored)',
        _ => ' (restored $n)',
      };
      try {
        return await FileOperations.move(
          item.stored,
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

  /// Removes a file for good. A file that is already gone counts as removed.
  static Future<void> deleteForever(Uri file) async {
    try {
      await FileOperations.delete(file);
    } on FileOperationException catch (error) {
      if (error.failure != FileOperationFailure.missing) rethrow;
    }
  }

  /// Whether the bin folder of [item] can be reached. It cannot while its
  /// memory card is out, and then a missing file does not mean a deleted one.
  static Future<bool> reachable(BinItem item) =>
      File.fromUri(item.stored).parent.exists();

  /// [name] as it can be stored behind the stamp: without the characters
  /// PORTA refuses in new names, and short enough for the 255 bytes a file
  /// name may take. The extension stays, so the type is still known.
  static String _storable(String name) {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    if (utf8.encode(safe).length <= _maxNameBytes) return safe;
    final dot = safe.lastIndexOf('.');
    final extension = dot > 0 && safe.length - dot <= 20
        ? safe.substring(dot)
        : '';
    final kept = StringBuffer();
    var room = _maxNameBytes - utf8.encode(extension).length;
    for (final rune in safe.runes) {
      final character = String.fromCharCode(rune);
      room -= utf8.encode(character).length;
      if (room < 0) break;
      kept.write(character);
    }
    return '$kept$extension';
  }

  static const _maxNameBytes = 200;

  static (String, String) _split(String path) {
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    return (
      slash > 0 ? path.substring(0, slash) : '.',
      path.substring(slash + 1),
    );
  }
}
