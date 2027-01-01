/// A title and artist read from a file name, for a song whose tags lack them:
/// `07 - Ada - The Song.mp3`. Only ever a suggestion the listener checks.
({String title, String artist}) songNameFromFile(String fileName) {
  var name = fileName;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  name = name.replaceAll('_', ' ').replaceAll(_spaces, ' ').trim();
  final parts = [
    for (final part in name.replaceFirst(_trackNumber, '').split(_dash))
      if (part.trim().isNotEmpty) part.trim(),
  ];
  if (parts.isEmpty) return (title: name, artist: '');
  // "Artist - Album - 03 - Title": the artist leads and the title ends it.
  return (
    title: parts.last.replaceFirst(_trackNumber, ''),
    artist: parts.length > 1 ? parts.first : '',
  );
}

final _spaces = RegExp(r'\s+');
final _dash = RegExp(r'\s+[-–—]\s+');

/// A leading track number, as "07 ", "3. " or "1-07 - ". A number that may be
/// part of a name, as in "99 Luftballons" or "7 Years", is left alone.
final _trackNumber = RegExp(
  r'^(\d{1,2}-)?(\d{1,3}\s*[.)]\s+|\d{1,3}\s+-\s+|0\d[\s-]+)',
);
