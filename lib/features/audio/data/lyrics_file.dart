import 'dart:convert';
import 'dart:io';

/// [songPath] without the extension of its file name. A dot in a folder's
/// name is not an extension.
String lyricsPathBase(String songPath) {
  final slash = songPath.lastIndexOf(RegExp(r'[/\\]'));
  final dot = songPath.lastIndexOf('.');
  return dot > slash + 1 ? songPath.substring(0, dot) : songPath;
}

enum LyricsFileResult { saved, replaced, exists, failed }

/// Whether there is already a lyrics file, or anything else, under the name
/// one would have beside [songPath]. A link counts, wherever it points.
Future<bool> hasLyricsBeside(String songPath) async =>
    await lyricsFileBeside(songPath) != null;

/// What is there under a lyrics file's name beside [songPath], the one PORTA
/// reads first.
Future<String?> lyricsFileBeside(String songPath) async {
  final base = lyricsPathBase(songPath);
  for (final path in ['$base.lrc', '$base.LRC']) {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.notFound) return path;
  }
  return null;
}

/// A larger file than this is not taken for lyrics PORTA may replace.
const maxReplacedLyricsBytes = 8 << 20;

/// Writes [text] as a `.lrc` file beside [songPath], under the song's name.
/// The song is never opened or changed.
///
/// A lyrics file that is already there is left as it is unless [replace] is
/// set, which the listener has to have agreed to (ADR-023). Then the old one
/// is kept as a backup, and on any failure it stays where it was.
///
/// [tamper] is for tests: it runs on the finished copy before it is checked.
Future<LyricsFileResult> saveLyricsBeside(
  String songPath,
  String text, {
  bool replace = false,
  Future<void> Function(File copy)? tamper,
}) async {
  final String? there;
  try {
    there = await lyricsFileBeside(songPath);
  } on FileSystemException {
    return LyricsFileResult.failed;
  }
  final bytes = utf8.encode(text);
  if (there != null) {
    return replace ? _replace(there, bytes, tamper) : LyricsFileResult.exists;
  }
  final file = File('${lyricsPathBase(songPath)}.lrc');
  try {
    // Fails rather than replaces, if one appeared since the look above.
    await file.create(exclusive: true);
  } on PathExistsException {
    return LyricsFileResult.exists;
  } on FileSystemException {
    return LyricsFileResult.failed;
  }
  try {
    await file.writeAsBytes(bytes, flush: true);
    return LyricsFileResult.saved;
  } on FileSystemException {
    // Half a file would be taken for the whole of the lyrics.
    await _drop(file);
    return LyricsFileResult.failed;
  }
}

/// The new words are written and read back, the old file is copied to a
/// backup and that read back, and only then is the new one renamed over it,
/// so that the name is never missing.
Future<LyricsFileResult> _replace(
  String path,
  List<int> bytes,
  Future<void> Function(File copy)? tamper,
) async {
  final old = File(path);
  final copy = File(
    '${old.parent.path}/.porta-lyrics-'
    '${DateTime.now().microsecondsSinceEpoch}.tmp',
  );
  File? backup;
  var replaced = false;
  try {
    // A link or a folder under the name is not PORTA's to replace.
    if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.file ||
        await old.length() > maxReplacedLyricsBytes) {
      return LyricsFileResult.exists;
    }
    await copy.create(exclusive: true);
    await copy.writeAsBytes(bytes, flush: true);
    await tamper?.call(copy);
    if (!await _holds(copy, bytes)) return LyricsFileResult.failed;
    final before = await old.readAsBytes();
    backup = await _newBackup(path);
    await backup.writeAsBytes(before, flush: true);
    if (!await _holds(backup, before) || !await _holds(old, before)) {
      return LyricsFileResult.failed;
    }
    await copy.rename(path);
    replaced = true;
    return LyricsFileResult.replaced;
  } on FileSystemException {
    return LyricsFileResult.failed;
  } finally {
    await _drop(copy);
    // Nothing changed, so a backup would only be a second copy.
    if (!replaced && backup != null) await _drop(backup);
  }
}

/// An empty file under the first backup name not yet taken: `Song.lrc.bak`,
/// then `Song.lrc.2.bak`. Creating it that way never overwrites one.
Future<File> _newBackup(String path) async {
  for (var number = 1; number < 1000; number++) {
    final file = File(number == 1 ? '$path.bak' : '$path.$number.bak');
    try {
      await file.create(exclusive: true);
      return file;
    } on PathExistsException {
      continue;
    }
  }
  throw FileSystemException('No free backup name', path);
}

Future<bool> _holds(File file, List<int> bytes) async {
  final read = await file.readAsBytes();
  if (read.length != bytes.length) return false;
  for (var i = 0; i < read.length; i++) {
    if (read[i] != bytes[i]) return false;
  }
  return true;
}

Future<void> _drop(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Nothing more can be done.
  }
}
