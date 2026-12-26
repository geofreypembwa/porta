/// Whether every word of [query] is somewhere in one of [texts], whatever
/// stands between them: "clip 20s" finds `clip20s.mp4`. The device index
/// matches the same way (`DeviceIndex.kt`).
bool matchesWords(String query, Iterable<String?> texts) {
  final words = query.toLowerCase().split(RegExp(r'\s+'));
  final lower = [for (final text in texts) ?text?.toLowerCase()];
  return words.every((word) => lower.any((text) => text.contains(word)));
}
