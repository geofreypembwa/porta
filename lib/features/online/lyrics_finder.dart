import 'dart:convert';

import 'network_gateway.dart';
import 'online_feature.dart';

/// Lyrics found online, as text PORTA can parse like any `.lrc` file.
class FoundLyrics {
  const FoundLyrics({required this.text, required this.synced});

  final String text;

  /// True when the lines carry timestamps; false for plain text.
  final bool synced;
}

/// Looks a song up on LRCLIB, a free public lyrics database, by what its tags
/// say. It only reads: it saves nothing and the caller decides what to keep.
///
/// A request carries the song's title, artist, album and length, and nothing
/// else. Never a file name or path, so a song without a title and artist in
/// its tags is not looked up at all.
class LyricsFinder {
  LyricsFinder({required this.gateway});

  final NetworkGateway gateway;

  static const _host = 'lrclib.net';
  static const sends = 'the song’s title, artist, album and length';

  /// The largest lyrics text accepted, matching what PORTA stores.
  static const maxChars = 512 * 1024;

  /// How far a result's length may differ from the song's and still count.
  static const lengthTolerance = Duration(seconds: 3);

  /// Whether [title] and [artist] are good enough to search with.
  static bool canLookUp(String? title, String? artist) =>
      (title?.trim().isNotEmpty ?? false) &&
      (artist?.trim().isNotEmpty ?? false);

  /// The lyrics for the song, or null when LRCLIB has none (or marks it as an
  /// instrumental). Network problems throw [OnlineFailure].
  Future<FoundLyrics?> find({
    required String title,
    required String artist,
    String? album,
    Duration? length,
  }) async {
    if (!canLookUp(title, artist)) return null;
    final seconds = length == null || length <= Duration.zero
        ? null
        : (length.inMilliseconds / 1000).round();
    final albumName = album?.trim();
    final exact = await _read(
      Uri.https(_host, '/api/get', {
        'track_name': title.trim(),
        'artist_name': artist.trim(),
        if (albumName != null && albumName.isNotEmpty) 'album_name': albumName,
        if (seconds != null) 'duration': '$seconds',
      }),
    );
    if (exact is Map<String, dynamic>) {
      final found = _use(exact, length);
      if (found != null || exact['instrumental'] == true) return found;
    }
    // No exact match (or the length differs a little): search by name.
    final results = await _read(
      Uri.https(_host, '/api/search', {
        'track_name': title.trim(),
        'artist_name': artist.trim(),
      }),
      maxBytes: 768 << 10,
    );
    if (results is! List<dynamic>) return null;
    FoundLyrics? plain;
    for (final item in results.take(20)) {
      if (item is! Map<String, dynamic>) continue;
      if (!_sameArtist(item['artistName'], artist)) continue;
      final found = _use(item, length);
      if (found == null) continue;
      if (found.synced) return found;
      plain ??= found;
    }
    return plain;
  }

  /// One GET. A 404 means "not found" and gives null.
  Future<Object?> _read(Uri uri, {int? maxBytes}) async {
    final GatewayResponse response;
    try {
      response = await gateway.get(
        OnlineFeature.lyrics,
        uri,
        sends: sends,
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
  FoundLyrics? _use(Map<String, dynamic> record, Duration? length) {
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
        return FoundLyrics(text: text, synced: synced);
      }
    }
    return null;
  }

  static bool _sameArtist(Object? found, String wanted) {
    if (found is! String) return false;
    final a = found.trim().toLowerCase();
    final b = wanted.trim().toLowerCase();
    return a.isNotEmpty && b.isNotEmpty && (a.contains(b) || b.contains(a));
  }
}
