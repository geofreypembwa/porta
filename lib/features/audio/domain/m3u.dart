import 'audio_track.dart';

class M3uImport {
  const M3uImport(this.references, {this.skippedRemote = 0});

  /// Local file references in playlist order. They may point to files that
  /// do not exist; playlists keep such references and mark them unavailable.
  final List<Uri> references;

  /// Remote entries that were ignored. PORTA never fetches playlist URLs.
  final int skippedRemote;
}

/// Parses M3U or M3U8 text. Relative paths resolve against [playlistPath],
/// the absolute path of the playlist file itself.
M3uImport parseM3u(String text, {required String playlistPath}) {
  final windows = playlistPath.contains(r'\') && !playlistPath.startsWith('/');
  final separator = windows ? r'\' : '/';
  final folderEnd = playlistPath.lastIndexOf(RegExp(r'[/\\]'));
  final folder = folderEnd < 0 ? '' : playlistPath.substring(0, folderEnd);
  final references = <Uri>[];
  var remote = 0;
  for (final raw in text.replaceFirst('﻿', '').split(RegExp(r'\r?\n'))) {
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
    final absolute =
        line.startsWith('/') ||
        line.startsWith(r'\\') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(line);
    final path = absolute
        ? line
        : '$folder$separator${windows ? line.replaceAll('/', r'\') : line}';
    references.add(Uri.file(_normalize(path, windows), windows: windows));
  }
  return M3uImport(references, skippedRemote: remote);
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
(String, int) formatM3u(List<AudioTrack> tracks) {
  final buffer = StringBuffer('#EXTM3U\n');
  var skipped = 0;
  for (final track in tracks) {
    if (track.reference.scheme != 'file') {
      skipped++;
      continue;
    }
    final seconds = track.duration?.inSeconds ?? -1;
    final name = track.tags.artist == null
        ? track.title
        : '${track.tags.artist} - ${track.title}';
    buffer
      ..writeln('#EXTINF:$seconds,${name.replaceAll(RegExp(r'[\r\n]'), ' ')}')
      ..writeln(track.reference.toFilePath());
  }
  return (buffer.toString(), skipped);
}
