import 'details.dart';
import 'video_item.dart';

/// A list that fills itself: every video that meets all of its rules.
class SmartList {
  const SmartList({
    required this.id,
    required this.name,
    this.words = '',
    this.tag = '',
    this.minStars = 0,
    this.unwatched = false,
    this.minMinutes = 0,
    this.maxMinutes = 0,
  });

  final String id;
  final String name;

  /// Words the title must hold.
  final String words;
  final String tag;
  final int minStars;
  final bool unwatched;

  /// Length in minutes; 0 means no bound.
  final int minMinutes;
  final int maxMinutes;

  /// Whether [item], with the person's [details], belongs in the list. A video
  /// of unknown length never meets a length rule.
  bool matches(
    VideoItem item, {
    required VideoDetails details,
    required bool watched,
  }) {
    final title = item.title.toLowerCase();
    for (final word in words.toLowerCase().split(' ')) {
      if (!title.contains(word)) return false;
    }
    if (tag.isNotEmpty &&
        !details.tags.any((t) => t.toLowerCase() == tag.toLowerCase())) {
      return false;
    }
    if (details.stars < minStars || (unwatched && watched)) return false;
    if (minMinutes > 0 || maxMinutes > 0) {
      final length = item.duration;
      if (length == null) return false;
      if (length < Duration(minutes: minMinutes)) return false;
      if (maxMinutes > 0 && length > Duration(minutes: maxMinutes)) {
        return false;
      }
    }
    return true;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (words.isNotEmpty) 'words': words,
    if (tag.isNotEmpty) 'tag': tag,
    if (minStars > 0) 'stars': minStars,
    if (unwatched) 'unwatched': true,
    if (minMinutes > 0) 'min': minMinutes,
    if (maxMinutes > 0) 'max': maxMinutes,
  };

  static SmartList? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final id = value['id'];
    final name = value['name'];
    if (id is! String || name is! String || name.trim().isEmpty) return null;
    String text(String key) {
      final found = value[key];
      return found is String && found.length <= 80 ? found : '';
    }

    int number(String key, int high) => switch (value[key]) {
      final int n when n >= 0 && n <= high => n,
      _ => 0,
    };

    return SmartList(
      id: id,
      name: name,
      words: text('words'),
      tag: text('tag'),
      minStars: number('stars', 5),
      unwatched: value['unwatched'] == true,
      minMinutes: number('min', 10000),
      maxMinutes: number('max', 10000),
    );
  }
}
