import 'video_item.dart';

/// Videos that look like copies of one another: the same size in bytes and
/// the same length to the second. A guess, so the person decides.
List<List<VideoItem>> likelyDuplicates(Iterable<VideoItem> items) {
  final groups = <(int, int), List<VideoItem>>{};
  for (final item in items) {
    final bytes = item.details.byteLength;
    final length = item.duration;
    if (bytes == null || bytes <= 0 || length == null) continue;
    groups.putIfAbsent((bytes, length.inSeconds), () => []).add(item);
  }
  return [
    for (final group in groups.values)
      if (group.length > 1) group,
  ];
}

/// Whether [chosen] takes every copy in any of the [groups], leaving none.
bool takesEveryCopy(List<List<VideoItem>> groups, Set<Uri> chosen) => groups
    .any((group) => group.every((item) => chosen.contains(item.reference)));

/// Empty files and files that report no length at all.
List<VideoItem> brokenVideos(Iterable<VideoItem> items) => [
  for (final item in items)
    if (item.details.byteLength == 0 || item.duration == Duration.zero) item,
];

/// Videos watched to the end and not opened for [age].
List<VideoItem> watchedAndOld(
  Iterable<VideoItem> items, {
  required bool Function(VideoItem item) watched,
  required DateTime? Function(VideoItem item) lastWatched,
  required DateTime now,
  Duration age = const Duration(days: 90),
}) => [
  for (final item in items)
    if (watched(item))
      if (lastWatched(item) case final last? when now.difference(last) >= age)
        item,
];

/// Bytes used in each folder, largest first.
List<(String, int)> spaceByFolder(Iterable<VideoItem> items) {
  final sums = <String, int>{};
  for (final item in items) {
    final folder = item.folder ?? '';
    sums[folder] = (sums[folder] ?? 0) + (item.details.byteLength ?? 0);
  }
  final sorted = sums.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [for (final entry in sorted) (entry.key, entry.value)];
}
