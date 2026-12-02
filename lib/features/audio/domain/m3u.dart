import '../../video/domain/video_item.dart';
import 'audio_track.dart';

class M3uImport {
  const M3uImport(
    this.references, {
    this.skippedRemote = 0,
    this.skippedRelative = 0,
  });

  /// Local file references in playlist order. They may point to files that
  /// do not exist; playlists keep such references and mark them unavailable.
  final List<Uri> references;

  /// Remote entries that were ignored. PORTA never fetches playlist URLs.
  final int skippedRemote;

  /// Relative entries that could not be resolved because the playlist came
  /// from an Android document URI without a local folder path.
  final int skippedRelative;
}

/// Parses M3U or M3U8 text. When [playlistPath] is known and non-empty,
/// relative paths resolve against the playlist file's directory; otherwise only
/// explicit local paths and `file://` URIs are imported.
M3uImport parseM3u(String text, {String? playlistPath}) {
  final base = playlistPath ?? '';
  final windows = base.contains(r'\') && !base.startsWith('/');
  final separator = windows ? r'\' : '/';
  final folderEnd = base.lastIndexOf(RegExp(r'[/\\]'));
  final folder = folderEnd < 0 ? '' : base.substring(0, folderEnd);
  final references = <Uri>[];
  var remote = 0;
  var relativeSkipped = 0;
  for (final raw in text.replaceFirst('\ufeff', '').split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final uri = Uri.tryParse(line);
    if (uri != null && uri.hasScheme && uri.scheme.length > 1) {
      if (uri.scheme == 'file') {
        references.add(uri);
      } else {
        remote++;
      }
      continue;
    }
    final entryWindows = windows || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(line);
    final absolute =
        line.startsWith('/') ||
        line.startsWith(r'\\') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(line);
    if (!absolute && folder.isEmpty) {
      relativeSkipped++;
      continue;
    }
    final path = absolute
        ? line
        : '$folder$separator${entryWindows ? line.replaceAll('/', r'\') : line}';
    references.add(
      Uri.file(_normalize(path, entryWindows), windows: entryWindows),
    );
  }
  return M3uImport(
    references,
    skippedRemote: remote,
    skippedRelative: relativeSkipped,
  );
}

/// Resolves "." and ".." segments without touching the file system.
String _normalize(String path, bool windows) {
  final separator = windows ? r'\' : '/';
  final parts = path.split(RegExp(r'[/\\]'));
  final output = <String>[];
  for (final part in parts) {
    if (part == '.') continue;
    if (part == '..') {
      if (output.length > 1) output.removeLast();
      continue;
    }
    if (part.isEmpty && output.isNotEmpty) continue;
    output.add(part);
  }
  return output.join(separator);
}

/// Writes an extended M3U8 playlist with absolute paths. Entries that are
/// not local files, such as Android content references, are left out and
/// counted in the result.
(String, int) formatM3u(List<AudioTrack> tracks) => _formatEntries([
  for (final track in tracks)
    (
      reference: track.reference,
      seconds: track.duration?.inSeconds ?? -1,
      label: track.tags.artist == null
          ? track.title
          : '${track.tags.artist} - ${track.title}',
    ),
]);

/// Writes an extended M3U8 playlist for video items with local file paths.
(String, int) formatVideoM3u(List<VideoItem> items) => _formatEntries([
  for (final item in items)
    (
      reference: item.reference,
      seconds: item.duration?.inSeconds ?? -1,
      label: item.title,
    ),
]);

(String, int) _formatEntries(
  List<({Uri reference, int seconds, String label})> entries,
) {
  final buffer = StringBuffer('#EXTM3U\n');
  var skipped = 0;
  for (final entry in entries) {
    if (entry.reference.scheme != 'file') {
      skipped++;
      continue;
    }
    buffer
      ..writeln(
        '#EXTINF:${entry.seconds},${entry.label.replaceAll(RegExp(r'[\r\n]'), ' ')}',
      )
      ..writeln(entry.reference.toFilePath());
  }
  return (buffer.toString(), skipped);
}
