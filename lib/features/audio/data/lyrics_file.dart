import 'dart:convert';
import 'dart:io';

/// [songPath] without the extension of its file name. A dot in a folder's
/// name is not an extension.
String lyricsPathBase(String songPath) {
  final slash = songPath.lastIndexOf(RegExp(r'[/\\]'));
  final dot = songPath.lastIndexOf('.');
  return dot > slash + 1 ? songPath.substring(0, dot) : songPath;
}

enum LyricsFileResult { saved, exists, failed }

/// Writes [text] as a `.lrc` file beside [songPath], under the song's name. A
/// lyrics file that is already there is left as it is. The song is never
/// opened or changed.
Future<LyricsFileResult> saveLyricsBeside(String songPath, String text) async {
  final base = lyricsPathBase(songPath);
  try {
    for (final path in ['$base.lrc', '$base.LRC']) {
      // A link counts as a file that is there, wherever it points.
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.notFound) return LyricsFileResult.exists;
    }
  } on FileSystemException {
    return LyricsFileResult.failed;
  }
  final file = File('$base.lrc');
  try {
    // Fails rather than replaces, if one appeared since the look above.
    await file.create(exclusive: true);
  } on PathExistsException {
    return LyricsFileResult.exists;
  } on FileSystemException {
    return LyricsFileResult.failed;
  }
  try {
    await file.writeAsBytes(utf8.encode(text), flush: true);
    return LyricsFileResult.saved;
  } on FileSystemException {
    // Half a file would be taken for the whole of the lyrics.
    try {
      await file.delete();
    } on FileSystemException {
      // Nothing more can be done.
    }
    return LyricsFileResult.failed;
  }
}
