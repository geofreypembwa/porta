import 'dart:io';

import '../../files/file_access.dart';
import '../../files/file_details.dart';
import '../../media/local_subtitles.dart';
import '../domain/subtitle_files.dart';
import '../domain/video_item.dart';

/// A line of a video's subtitles that holds the searched words.
class SubtitleHit {
  const SubtitleHit(this.item, this.at, this.line);

  final VideoItem item;
  final Duration at;
  final String line;
}

final _cueStart = RegExp(r'^(?:(\d+):)?(\d\d):(\d\d)[.,](\d{3}) +-->');
final _tags = RegExp(r'<[^>]*>|\{[^}]*\}');

/// The cues of SRT or WebVTT [text] as (start, words).
List<(Duration, String)> parseCues(String text) {
  final cues = <(Duration, String)>[];
  for (final block in text.split(RegExp(r'\n[ \t]*\n'))) {
    final lines = block.split('\n');
    final at = lines.indexWhere(_cueStart.hasMatch);
    if (at < 0) continue;
    final time = _cueStart.firstMatch(lines[at])!;
    final words = lines.skip(at + 1).join(' ').replaceAll(_tags, '').trim();
    if (words.isEmpty) continue;
    cues.add((
      Duration(
        hours: int.parse(time[1] ?? '0'),
        minutes: int.parse(time[2]!),
        seconds: int.parse(time[3]!),
        milliseconds: int.parse(time[4]!),
      ),
      words,
    ));
  }
  return cues;
}

/// Looks for [query] in the subtitle files lying beside [items]. Only those
/// files are read; subtitles inside a video's own container are not searched.
Future<List<SubtitleHit>> searchSubtitles(
  Iterable<VideoItem> items,
  String query, {
  int limit = 100,
  int perVideo = 5,
  bool Function()? cancelled,
}) async {
  final wanted = query.trim().toLowerCase();
  final hits = <SubtitleHit>[];
  if (wanted.length < 2) return hits;
  final folders = <String, List<String>>{};
  for (final item in items) {
    if (hits.length >= limit || (cancelled?.call() ?? false)) break;
    if (!item.reference.isScheme('file')) continue;
    final folder = File.fromUri(item.reference).parent.path;
    var names = folders[folder];
    if (names == null) {
      names = folders[folder] = [];
      try {
        await for (final entity in Directory(folder).list(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.last;
          final dot = name.lastIndexOf('.');
          if (subtitleExtensions.contains(
            name.substring(dot + 1).toLowerCase(),
          )) {
            names.add(name);
            if (names.length >= 200) break;
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    var found = 0;
    for (final match in matchSubtitles(item.filename, names)) {
      if (found >= perVideo) break;
      try {
        final text = await readLocalSubtitle(
          SelectedFile(
            details: FileDetails(name: match.name),
            access: LocalFileAccess('$folder/${match.name}'),
          ),
        );
        for (final (at, line) in parseCues(text)) {
          if (!line.toLowerCase().contains(wanted)) continue;
          hits.add(SubtitleHit(item, at, line));
          if (++found >= perVideo || hits.length >= limit) break;
        }
      } on Exception {
        // A file that cannot be read or is not subtitles is passed over.
      }
      if (hits.length >= limit) break;
    }
  }
  return hits;
}
