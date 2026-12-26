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
// The last group of the first form allows a double episode: `S01E01E02`.
final _marker = RegExp(
  r'(?<![a-z0-9])(?:s(\d{1,2})[ ._-]?e(\d{1,3})(?:[ ._-]?e\d{1,3})*'
  r'|(\d{1,2})x(\d{2})'
  r'|season[ ._-]*(\d{1,2})[ ._-]*(?:episode|ep)[ ._-]*(\d{1,3}))'
  r'(?![a-z0-9])',
  caseSensitive: false,
);

/// `Season 2`, `Show Name Season 2`, `Show.S02.1080p`. Group 1 is what comes
/// before, which may name the show.
final _seasonFolder = RegExp(
  r'^(.*?)(?:(?<![a-z])(?:season|series)[ ._-]*|(?<=[ ._-])s)'
  r'(\d{1,2})(?![a-z0-9]).*$',
  caseSensitive: false,
);

/// An episode without a season, such as `Show Episode 5`.
final _episodeWord = RegExp(
  r'(?<![a-z])(?:episode|ep)[ ._-]*(\d{1,3})(?![a-z0-9])',
  caseSensitive: false,
);

/// A site or release group put in front of a name.
final _prefix = RegExp(
  r'^(?:\s*\[[^\]]*\]|\s*www\.[a-z0-9-]+\.[a-z]{2,6})+[\s\-–_.]*',
  caseSensitive: false,
);

/// A year or a release tag after a name. `(US)` stays: it names another show.
final _suffix = RegExp(
  r'(?:\s*(?:\([^)]*\d[^)]*\)|\[[^\]]*\]|(?<=\s)(?:19|20)\d\d))+[\s\-–]*$',
);
final _notAName = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _leadingNumber = RegExp(
  r'^(?:e|ep|episode)?[ ._-]*(\d{1,3})(?![a-z0-9])',
  caseSensitive: false,
);
final _separators = RegExp(r'[._]+|\s{2,}');
final _edges = RegExp(r'^[\s\-–([]+|[\s\-–)\]([]+$');

String _clean(String name) {
  var spaced = name
      .replaceFirst(_prefix, '')
      .replaceAll(_separators, ' ')
      .trim();
  // `Show 720P` and `Show 1080P` are one show.
  final untagged = spaced.replaceFirst(_release, '').trim();
  if (untagged.isNotEmpty) spaced = untagged;
  final bare = spaced.replaceFirst(_suffix, '').replaceAll(_edges, '').trim();
  return bare.isEmpty ? spaced.replaceAll(_edges, '').trim() : bare;
}

/// Where a release tag starts in a file name.
final _release = RegExp(
  r'(?<![a-z0-9])(?:2160p|1080p|720p|480p|blu-?ray|brrip|web-?dl|webrip|'
  r'hdtv|dvdrip|x26[45]|h\.?26[45]|hevc)(?![a-z0-9]).*$',
  caseSensitive: false,
);

/// A file's name as a title to search for: without its extension, release
/// tags or year. The viewer sees it, and can change it, before it is sent.
String searchTitleOf(String name) {
  return _clean(_withoutExtension(name));
}

/// Spellings that differ only in case, spacing or punctuation are one show.
String showKeyOf(String name) {
  final key = name
      .toLowerCase()
      .replaceAll('&', 'and')
      .replaceAll(RegExp('[\'’]'), '')
      .replaceAll(_notAName, ' ')
      .trim();
  return key.isEmpty ? name.toLowerCase() : key;
}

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
  // The folder that names the show is the season folder itself when it says
  // more than the season, or else the one above it.
  var named = folderSeason == null
      ? folders.lastOrNull ?? ''
      : _clean(folderSeason.group(1)!);
  if (folderSeason != null && named.isEmpty && folders.length > 1) {
    named = folders[folders.length - 2];
  }
  final above = _clean(named);

  final marker = _marker.firstMatch(name);
  if (marker != null) {
    var show = _clean(name.substring(0, marker.start));
    if (show.isEmpty) show = above;
    if (show.isEmpty) return null;
    int group(int a, int b, int c) =>
        int.parse(marker.group(a) ?? marker.group(b) ?? marker.group(c)!);
    return Episode(show: show, season: group(1, 3, 5), number: group(2, 4, 6));
  }
  final word = _episodeWord.firstMatch(name);
  if (folderSeason != null && above.isNotEmpty) {
    final number = word?.group(1) ?? _leadingNumber.firstMatch(name)?.group(1);
    return Episode(
      show: above,
      season: int.parse(folderSeason.group(2)!),
      number: number == null ? null : int.parse(number),
    );
  }
  if (word == null) return null;
  final show = _clean(name.substring(0, word.start));
  if (show.isEmpty) return null;
  return Episode(show: show, season: 1, number: int.parse(word.group(1)!));
}

/// What the person decided about a video, which always wins over the rules.
typedef Choice = bool? Function(Uri reference);

class Show {
  Show(this.name, this.episodes);

  String name;

  /// In watching order: by season, then episode, then file name.
  final List<(Episode, VideoItem)> episodes;

  String get key => showKeyOf(name);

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
        .putIfAbsent(showKeyOf(episode.show), () => Show(episode.show, []))
        .episodes
        .add((episode, item));
  }
  for (final show in byKey.values) {
    // The spelling most episodes use, the first one found on a tie.
    final spellings = <String, int>{};
    for (final (episode, _) in show.episodes) {
      spellings.update(episode.show, (n) => n + 1, ifAbsent: () => 1);
    }
    show.name = spellings.entries
        .reduce((a, b) => b.value > a.value ? b : a)
        .key;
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
