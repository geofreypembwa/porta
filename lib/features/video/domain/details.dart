/// What the person wrote about a film or a series. Nothing here touches the
/// video file.
class VideoDetails {
  const VideoDetails({
    this.year,
    this.stars = 0,
    this.note = '',
    this.tags = const [],
  });

  static const empty = VideoDetails();
  static const maxNote = 2000;
  static const maxTags = 10;
  static const maxTagLength = 30;

  final int? year;

  /// 0 means not rated, else 1 to 5.
  final int stars;
  final String note;
  final List<String> tags;

  bool get isEmpty =>
      year == null && stars == 0 && note.isEmpty && tags.isEmpty;

  /// A year films can have, or null.
  static int? yearFrom(String text) {
    final year = int.tryParse(text.trim());
    return year != null && year >= 1880 && year <= 2200 ? year : null;
  }

  /// Comma-separated tags, without repeats that differ only in case.
  static List<String> tagsFrom(Iterable<String> words) {
    final tags = <String, String>{};
    for (var word in words) {
      word = word.trim();
      if (word.isEmpty) continue;
      if (word.length > maxTagLength) word = word.substring(0, maxTagLength);
      tags.putIfAbsent(word.toLowerCase(), () => word);
      if (tags.length == maxTags) break;
    }
    return List.unmodifiable(tags.values);
  }

  static VideoDetails? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final stars = value['stars'];
    final note = value['note'];
    final tags = value['tags'];
    final details = VideoDetails(
      year: yearFrom('${value['year']}'),
      stars: stars is int ? stars.clamp(0, 5) : 0,
      note: note is String
          ? note.substring(0, note.length.clamp(0, maxNote))
          : '',
      tags: tags is List ? tagsFrom(tags.whereType<String>()) : const [],
    );
    return details.isEmpty ? null : details;
  }

  Map<String, Object?> toJson() => {
    'year': ?year,
    if (stars > 0) 'stars': stars,
    if (note.isNotEmpty) 'note': note,
    if (tags.isNotEmpty) 'tags': tags,
  };
}
