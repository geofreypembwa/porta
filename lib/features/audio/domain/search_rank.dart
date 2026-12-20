import 'audio_track.dart';

/// Splits a search box entry into lower-case words.
List<String> searchTerms(String query) => [
  for (final term in query.toLowerCase().split(RegExp(r'\s+')))
    if (term.isNotEmpty) term,
];

/// How well [track] fits [terms]; lower is better.
///
/// 0: the title starts with the first word. 1: every word is in the title.
/// 2: every word is somewhere in the title, artist or album. 3: the words only
/// match the file name, folder, genre or composer.
int searchScore(AudioTrack track, List<String> terms) {
  if (terms.isEmpty) return 0;
  final title = track.title.toLowerCase();
  final shown = [
    title,
    track.tags.artist,
    track.tags.album,
  ].whereType<String>().join(' | ').toLowerCase();
  // Only words found in what the row shows can make a track a good match.
  if (!terms.every(shown.contains)) return 3;
  if (title.startsWith(terms.first)) return 0;
  if (terms.every(title.contains)) return 1;
  return 2;
}

/// Orders [tracks] best match first. Tracks that fit equally well keep the
/// order they came in.
List<AudioTrack> rankSearchResults(List<AudioTrack> tracks, String query) {
  final terms = searchTerms(query);
  final scored = [
    for (var i = 0; i < tracks.length; i++)
      (tracks[i], searchScore(tracks[i], terms), i),
  ]..sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3));
  return [for (final entry in scored) entry.$1];
}

/// Says where a track matched when the title, artist and album do not show
/// it, for example "In folder Gospel" or "File name: track07.mp3". Null when
/// what the person sees on the row already explains the match.
String? searchMatchNote(AudioTrack track, List<String> terms) {
  if (terms.isEmpty || searchScore(track, terms) < 3) return null;
  bool hits(String? value) =>
      value != null && terms.any((term) => value.toLowerCase().contains(term));
  if (hits(track.filename)) return 'File name: ${track.filename}';
  if (hits(track.tags.albumArtist)) {
    return 'Album artist: ${track.tags.albumArtist}';
  }
  if (hits(track.tags.composer)) return 'Composer: ${track.tags.composer}';
  if (hits(track.tags.genre)) return 'Genre: ${track.tags.genre}';
  final folder = track.folder;
  if (hits(folder)) {
    final name = folder!.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty);
    return 'In folder ${name.isEmpty ? folder : name.last}';
  }
  return null;
}
