/// Finding a song by words from its lyrics.
library;

final _apostrophes = RegExp(r"['’ʼ]");
final _marks = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

/// [text] without capitals, punctuation or extra spaces, so that a line typed
/// from memory still matches.
String foldLyrics(String text) => text
    .toLowerCase()
    .replaceAll(_apostrophes, '')
    .replaceAll(_marks, ' ')
    .trim();

/// Whether [query] is long enough to look for in lyrics: one or two letters
/// would match almost every song.
bool canSearchLyrics(String query) => foldLyrics(query).length >= 3;

/// The line of [lines] where the words of [query] are found in order, or null.
/// A phrase that runs on into the next line gives both, joined by " / ". The
/// match must start at the start of a word.
String? matchingLyric(Iterable<String> lines, String query) {
  final wanted = foldLyrics(query);
  if (wanted.length < 3) return null;
  final shown = <String>[];
  final starts = <int>[];
  final all = StringBuffer();
  for (final line in lines) {
    final folded = foldLyrics(line);
    if (folded.isEmpty) continue;
    all.write(' ');
    starts.add(all.length);
    shown.add(line.trim());
    all.write(folded);
  }
  final at = all.toString().indexOf(' $wanted');
  if (at < 0) return null;
  final from = at + 1;
  var first = starts.length - 1;
  while (starts[first] > from) {
    first--;
  }
  var last = first;
  while (last + 1 < starts.length && starts[last + 1] < from + wanted.length) {
    last++;
  }
  return shown.sublist(first, last + 1).join(' / ');
}
