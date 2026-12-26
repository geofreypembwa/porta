/// Finds subtitle files that belong to a video by filename.
///
/// `Movie.mkv` matches `Movie.srt`, `Movie.en.srt` and `Movie.sw.forced.vtt`,
/// but not `Movie 2.srt` or `Other.srt`. Matching is case-insensitive.
/// Unrelated subtitles are never attached.
List<SubtitleMatch> matchSubtitles(
  String videoName,
  Iterable<String> siblings,
) {
  final dot = videoName.lastIndexOf('.');
  final base = (dot > 0 ? videoName.substring(0, dot) : videoName)
      .toLowerCase();
  final matches = <SubtitleMatch>[];
  for (final name in siblings) {
    final lower = name.toLowerCase();
    final extension = lower.substring(lower.lastIndexOf('.') + 1);
    if (!subtitleExtensions.contains(extension) || !lower.startsWith(base)) {
      continue;
    }
    final middle = lower.substring(
      base.length,
      lower.length - extension.length - 1,
    );
    if (middle.isNotEmpty && !middle.startsWith('.')) continue;
    final parts = middle.split('.').where((part) => part.isNotEmpty).toList();
    final language = parts.where(_looksLikeLanguage).firstOrNull;
    matches.add(
      SubtitleMatch(
        name,
        language: language,
        forced: parts.contains('forced'),
        hearingImpaired:
            parts.contains('sdh') ||
            parts.contains('hi') ||
            parts.contains('cc'),
      ),
    );
  }
  matches.sort((a, b) {
    // Exact matches first, then by name.
    final exact = (a.language == null ? 0 : 1).compareTo(
      b.language == null ? 0 : 1,
    );
    return exact != 0 ? exact : a.name.compareTo(b.name);
  });
  return matches;
}

/// Text formats PORTA validates and loads. Bitmap formats are not supported
/// by the current renderer.
const subtitleExtensions = {'srt', 'vtt', 'ass', 'ssa'};

bool _looksLikeLanguage(String part) =>
    RegExp(r'^[a-z]{2,3}(-[a-z0-9]{2,4})?$').hasMatch(part) &&
    !const {'sdh', 'cc', 'hi'}.contains(part);

class SubtitleMatch {
  const SubtitleMatch(
    this.name, {
    this.language,
    this.forced = false,
    this.hearingImpaired = false,
  });

  final String name;

  /// The language code from the filename, such as `en` or `sw`. Not verified.
  final String? language;
  final bool forced;
  final bool hearingImpaired;
}
