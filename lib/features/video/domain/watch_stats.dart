/// Time watched, kept by day on the device. Stored data is untrusted: every
/// number and string is limited when read.
class WatchStats {
  static const maxDays = 400;
  static const maxPerDay = 100;

  /// Day ("2026-12-26") to title to milliseconds watched.
  final days = <String, Map<String, int>>{};

  static String dayOf(DateTime time) =>
      '${time.year}-${'${time.month}'.padLeft(2, '0')}-'
      '${'${time.day}'.padLeft(2, '0')}';

  void add(String title, Duration watched, DateTime now) {
    final name = title.length > 200 ? title.substring(0, 200) : title;
    final day = days.putIfAbsent(dayOf(now), () => {});
    if (!day.containsKey(name) && day.length >= maxPerDay) return;
    day[name] = (day[name] ?? 0) + watched.inMilliseconds;
    while (days.length > maxDays) {
      days.remove(days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b));
    }
  }

  /// Time per title over the last [span] days, today included, most first.
  List<(String, Duration)> totals(int span, DateTime now) {
    final from = dayOf(DateTime(now.year, now.month, now.day - span + 1));
    final sums = <String, int>{};
    for (final MapEntry(:key, :value) in days.entries) {
      if (key.compareTo(from) < 0) continue;
      for (final MapEntry(:key, :value) in value.entries) {
        sums[key] = (sums[key] ?? 0) + value;
      }
    }
    final sorted = sums.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [
      for (final entry in sorted)
        (entry.key, Duration(milliseconds: entry.value)),
    ];
  }

  Map<String, Object?> toJson() => days;

  void read(Object? value) {
    days.clear();
    if (value is! Map) return;
    for (final MapEntry(:key, :value) in value.entries.take(maxDays)) {
      if (key is! String || key.length != 10 || value is! Map) continue;
      days[key] = {
        for (final MapEntry(:key, :value) in value.entries.take(maxPerDay))
          if (key is String && key.length <= 200 && value is int && value > 0)
            key: value,
      };
    }
  }
}
