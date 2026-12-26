import 'dart:io';

import '../../files/file_operations.dart';
import 'video_platform.dart';

/// Saves [start] to [end] of the video at [reference] as a new MP4 beside it.
/// The original and every other file are left alone. Null when this video
/// cannot be cut.
Future<Uri?> saveTrim(
  VideoPlatform platform,
  Uri reference,
  Duration start,
  Duration end,
) async {
  final cut = await platform.trim(reference, start, end);
  if (cut == null) return null;
  final source = File.fromUri(reference);
  final name = source.uri.pathSegments.last;
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  try {
    for (var n = 1; ; n++) {
      try {
        return await FileOperations.move(
          Uri.file(cut),
          source.parent.path,
          name: '$base (trim${n == 1 ? '' : ' $n'}).mp4',
          // The base is a name the file system already holds.
          nameWasOnDisk: true,
        );
      } on FileOperationException catch (error) {
        // A taken name gets a number; anything else stops here.
        if (error.failure != FileOperationFailure.exists || n >= 99) rethrow;
      }
    }
  } finally {
    final left = File(cut);
    if (await left.exists()) await left.delete();
  }
}
