import 'dart:convert';
import 'dart:typed_data';

import 'network_gateway.dart';
import 'online_feature.dart';
import 'online_store.dart';

/// One film or series TMDB suggests for a title.
class FilmMatch {
  const FilmMatch({
    required this.id,
    required this.title,
    this.year,
    this.overview = '',
    this.posterPath,
  });

  final int id;
  final String title;
  final int? year;
  final String overview;
  final String? posterPath;
}

/// Looks one film or series up on TMDB, with the viewer's own key.
///
/// A search carries the title the viewer confirmed and nothing else about
/// their files: no file name, path, year, season or episode number. The key
/// goes in a header, never in the address.
class FilmFinder {
  FilmFinder({required this.gateway, required this.store});

  final NetworkGateway gateway;
  final OnlineStore store;

  static const _api = 'api.themoviedb.org';
  static const _images = 'image.tmdb.org';
  static const maxTitle = 120;
  static const maxOverview = 1200;
  static const maxResults = 10;

  /// TMDB's picture names. Anything else is not asked for.
  static final _poster = RegExp(r'^/[A-Za-z0-9_-]{4,64}\.(?:jpg|png)$');

  Future<List<FilmMatch>> search(String title, {required bool series}) async {
    final query = title.trim();
    final key = store.tmdbKey;
    if (query.isEmpty || query.length > maxTitle || key == null) {
      return const [];
    }
    final GatewayResponse response;
    try {
      response = await gateway.get(
        OnlineFeature.filmDetails,
        Uri.https(_api, '/3/search/${series ? 'tv' : 'movie'}', {
          'query': query,
          'include_adult': 'false',
        }),
        sends: OnlineFeature.filmDetails.sends,
        headers: {'accept': 'application/json', 'authorization': 'Bearer $key'},
        maxBytes: 512 << 10,
      );
    } on FormatException {
      throw const OnlineFailure(OnlineProblem.badData);
    }
    final Object? body;
    try {
      body = jsonDecode(response.text);
    } on FormatException {
      throw const OnlineFailure(OnlineProblem.badData);
    }
    if (body is! Map<String, dynamic> || body['results'] is! List<dynamic>) {
      throw const OnlineFailure(OnlineProblem.badData);
    }
    final matches = <FilmMatch>[];
    for (final item in body['results'] as List<dynamic>) {
      if (matches.length == maxResults) break;
      if (item is! Map<String, dynamic>) continue;
      final id = item['id'];
      final name = item[series ? 'name' : 'title'];
      if (id is! int || name is! String || name.trim().isEmpty) continue;
      final date = item[series ? 'first_air_date' : 'release_date'];
      final overview = item['overview'];
      final poster = item['poster_path'];
      matches.add(
        FilmMatch(
          id: id,
          title: _short(name.trim(), maxTitle),
          year: date is String && date.length >= 4
              ? int.tryParse(date.substring(0, 4))
              : null,
          overview: overview is String
              ? _short(overview.trim(), maxOverview)
              : '',
          posterPath: poster is String && _poster.hasMatch(poster)
              ? poster
              : null,
        ),
      );
    }
    return matches;
  }

  /// The cover of [match], or null when it has none. Sends no key.
  Future<Uint8List?> poster(FilmMatch match) async {
    final path = match.posterPath;
    if (path == null || !_poster.hasMatch(path)) return null;
    final response = await gateway.get(
      OnlineFeature.filmDetails,
      Uri.https(_images, '/t/p/w342$path'),
      sends: 'the address of the cover you chose',
      maxBytes: 2 << 20,
    );
    return Uint8List.fromList(response.body);
  }

  static String _short(String text, int most) =>
      text.length <= most ? text : text.substring(0, most);
}
