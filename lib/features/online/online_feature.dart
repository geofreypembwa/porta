/// The things PORTA can do online. Every one is opt-in and goes through
/// `NetworkGateway`, which only talks to the hosts listed here.
///
/// A feature with `built: false` has its place and its allowed hosts reserved
/// so the rules are decided before the code arrives, but nothing uses it yet
/// and Settings does not show it.
enum OnlineFeature {
  updates(
    label: 'Update check',
    summary: 'Asks GitHub for the newest PORTA release and downloads it.',
    sends: 'PORTA’s name and version number only',
    hosts: [
      'api.github.com',
      'github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
    ],
    built: true,
  ),
  lyrics(
    label: 'Lyrics download',
    summary: 'Finds lyrics for songs, albums and playlists you choose.',
    sends: 'the song’s title, artist, album and length',
    hosts: ['lrclib.net'],
    built: true,
  ),
  covers(
    label: 'Cover art download',
    summary: 'Finds a cover picture for an album you choose.',
    sends: 'the album and artist names',
    hosts: ['musicbrainz.org', 'coverartarchive.org', '.archive.org'],
    built: false,
  ),
  filmDetails(
    label: 'Film and series details',
    summary: 'Finds a cover and description for one film or series you choose.',
    sends: 'the title you confirm, with your TMDB key',
    hosts: ['api.themoviedb.org', 'image.tmdb.org'],
    built: true,
  ),
  subtitles(
    label: 'Subtitle download',
    summary: 'Finds subtitles for a video you choose.',
    sends: 'the video’s title and length',
    hosts: [],
    built: false,
  );

  const OnlineFeature({
    required this.label,
    required this.summary,
    required this.sends,
    required this.hosts,
    required this.built,
  });

  final String label;
  final String summary;

  /// What a request carries about the user's files, in plain words. Never a
  /// file name or a path.
  final String sends;

  /// Hosts this feature may reach. An entry that starts with a dot allows that
  /// domain and everything under it.
  final List<String> hosts;
  final bool built;

  bool allowsHost(String host) {
    final name = host.toLowerCase();
    for (final allowed in hosts) {
      if (allowed.startsWith('.')) {
        if (name.endsWith(allowed)) return true;
      } else if (name == allowed) {
        return true;
      }
    }
    return false;
  }
}
