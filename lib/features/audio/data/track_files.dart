import 'dart:io';

import '../../files/file_operations.dart';
import '../domain/audio_track.dart';
import 'audio_store.dart';

/// Changes to the files behind songs: the bin, restoring, and renaming.
///
/// PORTA normally leaves original files alone. These run only when the
/// listener asks, and each one is checked first: a song goes to a hidden bin
/// folder on the same storage (a rename, not a copy, so it is instant and
/// cannot be half done), and only "Delete for good" removes bytes.
class TrackFiles {
  const TrackFiles._();

  /// The bin folder's name. It sits at the top of the storage the song is on,
  /// and holds a `.nomedia` file so other apps do not list what is inside.
  static const binFolderName = '.porta-bin';

  /// Whether PORTA can change the file behind [track].
  static bool canChange(AudioTrack track) =>
      FileOperations.canModify(track.reference);

  /// The bin folder for a file at [path]: the storage volume root when the
  /// path is on shared storage or a memory card, otherwise the file's own
  /// folder.
  static String binFolderFor(String path) {
    final emulated = RegExp(r'^(/storage/emulated/\d+)(/|$)').firstMatch(path);
    if (emulated != null) return '${emulated.group(1)}/$binFolderName';
    final card = RegExp(r'^(/storage/[^/]+)(/|$)').firstMatch(path);
    if (card != null) return '${card.group(1)}/$binFolderName';
    final sdcard = RegExp(r'^(/sdcard)(/|$)').firstMatch(path);
    if (sdcard != null) return '${sdcard.group(1)}/$binFolderName';
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    final parent = slash > 0 ? path.substring(0, slash) : '.';
    return '$parent${Platform.pathSeparator}$binFolderName';
  }

  /// Moves [track] to the bin and returns the record to keep.
  static Future<BinnedTrack> moveToBin(
    AudioTrack track, {
    DateTime? now,
  }) async {
    final path = track.reference.toFilePath();
    final folder = binFolderFor(path);
    final at = now ?? DateTime.now();
    final stored = await FileOperations.move(
      track.reference,
      folder,
      // The leading dot hides it from music scans; the stamp keeps two songs
      // with the same name apart.
      name: '.${at.microsecondsSinceEpoch}-${track.details.name}',
    );
    try {
      final marker = File('$folder${Platform.pathSeparator}.nomedia');
      if (!await marker.exists()) await marker.create();
    } on FileSystemException {
      // The marker only keeps other apps from listing the bin.
    }
    return BinnedTrack(
      original: track.reference,
      stored: stored,
      name: track.details.name,
      deletedAt: at,
      bytes: track.details.byteLength,
      title: track.tags.title,
      artist: track.tags.artist,
    );
  }

  /// Puts a binned song back in its folder and returns where it landed. When
  /// the old name is taken the song comes back as "name (restored)".
  static Future<Uri> restore(BinnedTrack item) async {
    final original = item.original.toFilePath();
    final slash = original.lastIndexOf(RegExp(r'[/\\]'));
    final folder = slash > 0 ? original.substring(0, slash) : '.';
    try {
      return await FileOperations.move(item.stored, folder, name: item.name);
    } on FileOperationException catch (error) {
      if (error.failure != FileOperationFailure.exists) rethrow;
    }
    final dot = item.name.lastIndexOf('.');
    final stem = dot > 0 ? item.name.substring(0, dot) : item.name;
    final extension = dot > 0 ? item.name.substring(dot) : '';
    for (var n = 1; n <= 99; n++) {
      final suffix = n == 1 ? ' (restored)' : ' (restored $n)';
      try {
        return await FileOperations.move(
          item.stored,
          folder,
          name: '$stem$suffix$extension',
        );
      } on FileOperationException catch (error) {
        if (error.failure != FileOperationFailure.exists) rethrow;
      }
    }
    throw const FileOperationException(FileOperationFailure.exists);
  }

  /// Removes a song for good. A song that is already gone counts as removed.
  static Future<void> deleteForever(Uri file) async {
    try {
      await FileOperations.delete(file);
    } on FileOperationException catch (error) {
      if (error.failure != FileOperationFailure.missing) rethrow;
    }
  }

  /// Gives the song's file a new name. The extension stays: it is added
  /// unless the new name already ends with it. Returns the new location.
  static Future<Uri> rename(AudioTrack track, String name) {
    final trimmed = name.trim();
    final old = track.details.name;
    final dot = old.lastIndexOf('.');
    final extension = dot > 0 && dot < old.length - 1 ? old.substring(dot) : '';
    final keeps =
        extension.isEmpty ||
        trimmed.toLowerCase().endsWith(extension.toLowerCase());
    return FileOperations.rename(
      track.reference,
      keeps ? trimmed : '$trimmed$extension',
    );
  }
}
