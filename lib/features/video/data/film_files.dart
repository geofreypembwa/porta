import 'dart:convert';
import 'dart:io';

import '../../files/file_details.dart';
import '../domain/details.dart';
import '../domain/subtitle_files.dart';
import '../domain/video_item.dart';

/// What lies beside a film on the device: a poster, a `.nfo` description and
/// subtitle files. These are untrusted, so sizes are limited, links are not
/// followed and only a few fields are read.
class FilmFiles {
  const FilmFiles({
    this.poster,
    this.title,
    this.year,
    this.plot,
    this.genres = const [],
    this.subtitles = const [],
  });

  static const none = FilmFiles();

  final String? poster;
  final String? title;
  final int? year;
  final String? plot;
  final List<String> genres;
  final List<SubtitleMatch> subtitles;
}

const _maxPosterBytes = 8 << 20;
const _maxNfoBytes = 64 << 10;
const _maxEntries = 2000;
const _pictures = ['jpg', 'jpeg', 'png', 'webp'];

Future<FilmFiles> readFilmFiles(VideoItem item) async {
  if (!item.reference.isScheme('file')) return FilmFiles.none;
  try {
    final video = File.fromUri(item.reference);
    // Lower-case name to path, for files that are not links.
    final beside = <String, String>{};
    var videos = 0;
    var seen = 0;
    await for (final entity in video.parent.list(followLinks: false)) {
      if (++seen > _maxEntries) break;
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      beside[name.toLowerCase()] = entity.path;
      if (FileDetails(name: name).category == FileCategory.videos) videos++;
    }
    final name = item.filename;
    final dot = name.lastIndexOf('.');
    final base = (dot > 0 ? name.substring(0, dot) : name).toLowerCase();
    // Names such as poster.jpg belong to a folder with one film only.
    final alone = videos == 1;

    Future<String?> found(Iterable<String> names, int limit) async {
      for (final name in names) {
        final path = beside[name];
        if (path != null && await File(path).length() <= limit) return path;
      }
      return null;
    }

    final poster = await found([
      for (final type in _pictures) '$base-poster.$type',
      for (final type in _pictures) '$base.$type',
      if (alone)
        for (final type in _pictures) ...['poster.$type', 'folder.$type'],
    ], _maxPosterBytes);
    final nfo = await found([
      '$base.nfo',
      if (alone) 'movie.nfo',
    ], _maxNfoBytes);
    final text = nfo == null
        ? ''
        : utf8.decode(await File(nfo).readAsBytes(), allowMalformed: true);
    return FilmFiles(
      poster: poster,
      title: _tag(text, 'title', 200),
      year: VideoDetails.yearFrom(_tag(text, 'year', 4) ?? ''),
      plot: _tag(text, 'plot', VideoDetails.maxNote),
      genres: VideoDetails.tagsFrom([
        for (final match in _element('genre').allMatches(text).take(20))
          _plain(match.group(1)!),
      ]),
      subtitles: matchSubtitles(item.filename, [
        for (final path in beside.values) File(path).uri.pathSegments.last,
      ]),
    );
  } on FileSystemException {
    return FilmFiles.none;
  }
}

// Only plain elements are read: no XML parser, so no entities to expand.
RegExp _element(String name) => RegExp('<$name>([^<]*)</$name>');

String _plain(String text) => text
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&')
    .trim();

String? _tag(String text, String name, int limit) {
  final value = _plain(_element(name).firstMatch(text)?.group(1) ?? '');
  if (value.isEmpty) return null;
  return value.length > limit ? value.substring(0, limit) : value;
}
