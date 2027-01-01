import 'dart:convert';

import 'network_gateway.dart';
import 'online_feature.dart';

/// Lyrics found online, as text PORTA can parse like any `.lrc` file.
class FoundLyrics {
  const FoundLyrics({
    required this.text,
    required this.synced,
    this.certain = true,
  });

  final String text;

  /// True when the lines carry timestamps; false for plain text.
  final bool synced;

  /// False when PORTA cannot tell that these belong to the song: the title or
  /// artist only nearly matches, or there is no length to compare.
  final bool certain;
}

/// One result of a search, for the listener to look at and pick.
class LyricsMatch {
  const LyricsMatch({
    required this.title,
    required this.artist,
    required this.lyrics,
    this.album,
    this.length,
  });

  final String title;
  final String artist;
  final String? album;
  final Duration? length;
  final FoundLyrics lyrics;
}

/// Looks a song up on LRCLIB, a free public lyrics database, by what its tags
/// say or what the listener typed. It only reads: it saves nothing and the
/// caller decides what to keep.
///
/// A request carries the song's title, artist, album and length, and nothing
/// else. Never a path, and words from a file name only when the listener has
/// seen them and asked for the search.
class LyricsFinder {
  LyricsFinder({required this.gateway});

  final NetworkGateway gateway;

  static const _host = 'lrclib.net';
  static const sends = 'the song’s title, artist, album and length';
  static const searchSends = 'the title and artist shown in the search';

  /// The largest lyrics text accepted, matching what PORTA stores.
  static const maxChars = 512 * 1024;

  /// How far a result's length may differ from the song's and still count.
  static const lengthTolerance = Duration(seconds: 3);

  /// Whether [title] and [artist] are good enough to look a song up without
  /// asking the listener.
  static bool canLookUp(String? title, String? artist) =>
      (title?.trim().isNotEmpty ?? false) &&
      (artist?.trim().isNotEmpty ?? false);

  static final _spaces = RegExp(r'\s+');

  /// A bracketed note about the upload or the pressing, not about the song.
  /// Notes that change the words or the timing, such as Live, Acoustic or
  /// Remix, are kept.
  static final _note = RegExp(
    r'\s*[(\[{]\s*(?:'
    r'official\b[^)\]}]*|[^)\]}]*\b(?:lyrics?|music) video\b[^)\]}]*|'
    r'[^)\]}]*\bremaster(?:ed)?\b[^)\]}]*|'
    r'lyrics?|audio|video|visuali[sz]er|hd|hq|4k|mv|m/v|explicit|'
    r'(?:feat\.?|ft\.?|featuring|prod\.?)\s[^)\]}]*'
    r')\s*[)\]}]',
    caseSensitive: false,
  );

  /// The same notes after a dash, at the end.
  static final _dashNote = RegExp(
    r'\s+[-–—]\s+(?:official\b.*|(?:\d{4}\s+)?(?:digital\s+)?'
    r'remaster(?:ed)?\b.*|(?:lyrics?|music) video|lyrics|audio)$',
    caseSensitive: false,
  );

  /// Guests written without brackets. "feat" and "ft" need their full stop,
  /// so that a title such as "A Feat of Strength" stays whole.
  static final _guests = RegExp(
    r'\s+(?:feat\.|ft\.|featuring\s).*$',
    caseSensitive: false,
  );

  static String _tidy(String text, String cleaned) {
    final result = cleaned.replaceAll(_spaces, ' ').trim();
    return result.isEmpty ? text.trim() : result;
  }

  /// [title] without the notes that stop a database from knowing it.
  static String cleanTitle(String title) => _tidy(
    title,
    title
        .replaceAll(_note, '')
        .replaceFirst(_dashNote, '')
        .replaceFirst(_guests, ''),
  );

  /// [artist] without guests and channel names.
  static String cleanArtist(String artist) => _tidy(
    artist,
    artist
        .replaceAll(_note, '')
        .replaceFirst(_guests, '')
        .replaceFirst(RegExp(r'\s+-\s+topic$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'vevo$', caseSensitive: false), ''),
  );

  /// The best lyrics for the song, or null when LRCLIB has none (or marks it
  /// as an instrumental). Timed lyrics are preferred; ones PORTA is not sure
  /// of are given only when there is nothing sure, and say so. Network
  /// problems throw [OnlineFailure].
  Future<FoundLyrics?> find({
    required String title,
    required String artist,
    String? album,
    Duration? length,
  }) async {
    if (!canLookUp(title, artist)) return null;
    final name = cleanTitle(title);
    final by = cleanArtist(artist);
    final seconds = length == null || length <= Duration.zero
        ? null
        : (length.inMilliseconds / 1000).round();
    final albumName = album?.trim();
    final exact = await _read(
      Uri.https(_host, '/api/get', {
        'track_name': name,
        'artist_name': by,
        if (albumName != null && albumName.isNotEmpty) 'album_name': albumName,
        if (seconds != null) 'duration': '$seconds',
      }),
      sends,
    );
    FoundLyrics? own;
    if (exact is Map<String, dynamic>) {
      if (exact['instrumental'] == true) return null;
      own = _use(exact, length, certain: seconds != null);
      if (own != null && own.synced && own.certain) return own;
    }
    // Nothing timed and sure yet: see what a search by name has.
    final Object? results;
    try {
      results = await _read(
        Uri.https(_host, '/api/search', {
          'track_name': name,
          'artist_name': by,
        }),
        searchSends,
        maxBytes: 768 << 10,
      );
    } on OnlineFailure {
      // What was already found is better than nothing.
      if (own == null) rethrow;
      return own;
    }
    var best = own;
    if (results is List<dynamic>) {
      for (final item in results.take(20)) {
        if (item is! Map<String, dynamic>) continue;
        if (!_sameArtist(item['artistName'], by)) continue;
        final found = _use(
          item,
          length,
          certain:
              length != null &&
              item['duration'] is num &&
              _alike(item['trackName'], name) &&
              _alike(item['artistName'], by),
        );
        if (found != null && (best == null || _rank(found) > _rank(best))) {
          best = found;
        }
      }
    }
    return best;
  }

  static int _rank(FoundLyrics found) =>
      (found.certain ? 2 : 0) + (found.synced ? 1 : 0);

  /// Everything a search for [title], and [artist] if given, turns up: timed
  /// lyrics first, then the closest in length. The words are sent as they are,
  /// since the listener has seen them.
  Future<List<LyricsMatch>> search({
    required String title,
    String artist = '',
    Duration? length,
  }) async {
    if (title.trim().isEmpty) return const [];
    final results = await _read(
      Uri.https(_host, '/api/search', {
        'track_name': title.trim(),
        if (artist.trim().isNotEmpty) 'artist_name': artist.trim(),
      }),
      searchSends,
      maxBytes: 768 << 10,
    );
    if (results is! List<dynamic>) return const [];
    final matches = <LyricsMatch>[];
    for (final item in results.take(20)) {
      if (item is! Map<String, dynamic>) continue;
      // Any length: the listener sees it and decides.
      final found = _use(item, null);
      if (found == null) continue;
      final name = item['trackName'];
      final by = item['artistName'];
      final on = item['albumName'];
      final duration = item['duration'];
      matches.add(
        LyricsMatch(
          title: name is String && name.trim().isNotEmpty ? name : title,
          artist: by is String ? by : '',
          album: on is String && on.trim().isNotEmpty ? on : null,
          length: duration is num && duration > 0
              ? Duration(milliseconds: (duration * 1000).round())
              : null,
          lyrics: found,
        ),
      );
    }
    Duration apart(LyricsMatch match) => length == null || match.length == null
        ? const Duration(days: 1)
        : (match.length! - length).abs();
    // A stable order: the database's own, where nothing else tells them apart.
    final order = {for (var i = 0; i < matches.length; i++) matches[i]: i};
    return matches..sort((a, b) {
      if (a.lyrics.synced != b.lyrics.synced) return a.lyrics.synced ? -1 : 1;
      final near = apart(a).compareTo(apart(b));
      return near != 0 ? near : order[a]!.compareTo(order[b]!);
    });
  }

  /// One GET. A 404 means "not found" and gives null.
  Future<Object?> _read(Uri uri, String what, {int? maxBytes}) async {
    final GatewayResponse response;
    try {
      response = await gateway.get(
        OnlineFeature.lyrics,
        uri,
        sends: what,
        headers: const {'accept': 'application/json'},
        maxBytes: maxBytes ?? 640 << 10,
      );
    } on OnlineFailure catch (failure) {
      if (failure.problem == OnlineProblem.http && failure.status == 404) {
        return null;
      }
      rethrow;
    }
    try {
      return jsonDecode(response.text);
    } on FormatException {
      throw const OnlineFailure(OnlineProblem.badData);
    }
  }

  /// The lyrics in one LRCLIB record, when it fits the song.
  FoundLyrics? _use(
    Map<String, dynamic> record,
    Duration? length, {
    bool certain = true,
  }) {
    if (record['instrumental'] == true) return null;
    final duration = record['duration'];
    if (length != null && duration is num && duration > 0) {
      final apart = (Duration(milliseconds: (duration * 1000).round()) - length)
          .abs();
      if (apart > lengthTolerance) return null;
    }
    for (final (key, synced) in const [
      ('syncedLyrics', true),
      ('plainLyrics', false),
    ]) {
      final text = record[key];
      if (text is String && text.trim().isNotEmpty && text.length <= maxChars) {
        return FoundLyrics(text: text, synced: synced, certain: certain);
      }
    }
    return null;
  }

  static final _marks = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

  /// The same name, whatever its capitals, punctuation and notes.
  static bool _alike(Object? found, String wanted) {
    if (found is! String) return false;
    String plain(String text) =>
        cleanTitle(text).toLowerCase().replaceAll(_marks, '');
    final a = plain(found);
    return a.isNotEmpty && a == plain(wanted);
  }

  static bool _sameArtist(Object? found, String wanted) {
    if (found is! String) return false;
    final a = found.trim().toLowerCase();
    final b = wanted.trim().toLowerCase();
    return a.isNotEmpty && b.isNotEmpty && (a.contains(b) || b.contains(a));
  }
}
