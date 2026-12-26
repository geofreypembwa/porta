/// What was looked up for one film or series, and kept on the device.
class FoundDetails {
  const FoundDetails({
    required this.id,
    required this.title,
    required this.at,
    this.year,
    this.overview = '',
    this.poster,
  });

  /// TMDB's terms allow keeping what it sends for six months at most.
  static const keptFor = Duration(days: 180);

  final int id;
  final String title;
  final int? year;
  final String overview;

  /// PORTA's own copy of the cover, when there is one.
  final String? poster;

  /// When it was looked up.
  final DateTime at;

  bool expired(DateTime now) => now.difference(at) >= keptFor;

  static FoundDetails? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final id = value['id'];
    final title = value['title'];
    final at = value['at'];
    if (id is! int || title is! String || at is! int) return null;
    final year = value['year'];
    final overview = value['overview'];
    final poster = value['poster'];
    return FoundDetails(
      id: id,
      title: title,
      at: DateTime.fromMillisecondsSinceEpoch(at),
      year: year is int ? year : null,
      overview: overview is String && overview.length <= 2000 ? overview : '',
      poster: poster is String ? poster : null,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'at': at.millisecondsSinceEpoch,
    'year': ?year,
    if (overview.isNotEmpty) 'overview': overview,
    'poster': ?poster,
  };
}
