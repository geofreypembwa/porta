import 'clips.dart';
import 'video_item.dart';

/// Videos at least this long are taken for films.
const minMovieLength = Duration(minutes: 40);

/// Where a video sits in a series.
class Episode {
  const Episode({required this.show, required this.season, this.number});

  final String show;
  final int season;

  /// Null when only the season folder is known.
  final int? number;
}

/// `S01E02`, `s1.e2` or `1x02`. The digit guards keep sizes such as
/// `1920x1080` from reading as an episode.
final _marker = RegExp(
  r'(?<![a-z0-9])(?:s(\d{1,2})[ ._-]?e(\d{1,3})|(\d{1,2})x(\d{2}))(?![a-z0-9])',
  caseSensitive: false,
);
final _seasonFolder = RegExp(
  r'^(?:season|series)[ ._-]*(\d{1,2})$',
  caseSensitive: false,
);
final _leadingNumber = RegExp(
  r'^(?:e|ep|episode)?[ ._-]*(\d{1,3})(?![a-z0-9])',
  caseSensitive: false,
);
final _separators = RegExp(r'[._]+|\s{2,}');
final _edges = RegExp(r'^[\s\-–([]+|[\s\-–)\]([]+$');

String _clean(String name) =>
    name.replaceAll(_separators, ' ').replaceAll(_edges, '').trim();

String _withoutExtension(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// Reads an episode from the file's name and folders. It never guesses from
/// length, so a short episode is one too.
Episode? episodeOf(VideoItem item) {
  if (wasFilmed(item)) return null;
  final name = _withoutExtension(item.filename);
  final folder =
      item.folder ??
      // Files known only from Recent have no folder recorded.
      (item.reference.isScheme('file')
          ? item.reference.resolve('.').toFilePath()
          : '');
  final folders = folder.split(RegExp(r'[/\\]'))
    ..removeWhere((part) => part.isEmpty);
  final folderSeason = folders.isEmpty
      ? null
      : _seasonFolder.firstMatch(folders.last);
  // The folder that names the show sits above a season folder.
  final above = folderSeason == null
      ? folders.lastOrNull
      : folders.length > 1
      ? folders[folders.length - 2]
      : null;

  final marker = _marker.firstMatch(name);
  if (marker != null) {
    var show = _clean(name.substring(0, marker.start));
    if (show.isEmpty) show = _clean(above ?? '');
    if (show.isEmpty) return null;
    return Episode(
      show: show,
      season: int.parse(marker.group(1) ?? marker.group(3)!),
      number: int.parse(marker.group(2) ?? marker.group(4)!),
    );
  }
  final show = _clean(above ?? '');
  if (folderSeason == null || show.isEmpty) return null;
  final number = _leadingNumber.firstMatch(name)?.group(1);
  return Episode(
    show: show,
    season: int.parse(folderSeason.group(1)!),
    number: number == null ? null : int.parse(number),
  );
}

/// What the person decided about a video, which always wins over the rules.
typedef Choice = bool? Function(Uri reference);

class Show {
  Show(this.name, this.episodes);

  final String name;

  /// In watching order: by season, then episode, then file name.
  final List<(Episode, VideoItem)> episodes;

  /// Spelling that differs only in case is one show.
  String get key => name.toLowerCase();

  List<int> get seasons =>
      {for (final (episode, _) in episodes) episode.season}.toList();

  List<VideoItem> get videos => [for (final (_, video) in episodes) video];

  /// The first episode that is not finished, or null when all are.
  VideoItem? nextUp(bool Function(VideoItem item) watched) =>
      videos.where((video) => !watched(video)).firstOrNull;
}

/// The series among [items], by name. [isMovie] is true for videos the person
/// called a film, and [inSeries] is false for ones they took out of a series.
List<Show> showsAmong(
  Iterable<VideoItem> items, {
  required Choice isMovie,
  required Choice inSeries,
}) {
  final byKey = <String, Show>{};
  for (final item in items) {
    if (isMovie(item.reference) == true) continue;
    if (inSeries(item.reference) == false) continue;
    final episode = episodeOf(item);
    if (episode == null) continue;
    byKey
        .putIfAbsent(episode.show.toLowerCase(), () => Show(episode.show, []))
        .episodes
        .add((episode, item));
  }
  for (final show in byKey.values) {
    show.episodes.sort((a, b) {
      final season = a.$1.season.compareTo(b.$1.season);
      if (season != 0) return season;
      final number = (a.$1.number ?? 1000).compareTo(b.$1.number ?? 1000);
      return number != 0 ? number : a.$2.filename.compareTo(b.$2.filename);
    });
  }
  return byKey.values.toList()..sort((a, b) => a.key.compareTo(b.key));
}

/// Whether [item] is a film: what the person said, or else long enough, not
/// filmed by them and not an episode.
bool isMovie(
  VideoItem item, {
  required Choice chosen,
  required Choice inSeries,
}) {
  if (chosen(item.reference) case final decided?) return decided;
  final length = item.duration;
  return length != null &&
      length >= minMovieLength &&
      !wasFilmed(item) &&
      (inSeries(item.reference) == false || episodeOf(item) == null);
}
