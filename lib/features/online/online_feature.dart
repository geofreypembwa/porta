/// The things PORTA can do online. Every one is opt-in and goes through
/// `NetworkGateway`, which only talks to the hosts listed here, except
/// [streams].
///
/// A feature with `built: false` has its place and its allowed hosts reserved
/// so the rules are decided before the code arrives, but nothing uses it yet
/// and Settings does not show it.
enum OnlineFeature {
  updates(
    label: 'Update check',
    summary: 'Gets new PORTA releases from GitHub.',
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
    summary: 'Looks up lyrics on lrclib.net when you ask.',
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
    summary: 'Gets a cover and description from TMDB when you ask.',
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
  ),

  /// Devices and servers on the home network, reached through `HomeGate`
  /// (ADR-020). No hosts are listed, so `NetworkGateway` refuses every request
  /// for it. Not built until something in PORTA uses it.
  homeNetwork(
    label: 'Home network',
    summary: 'Reaches devices and servers you pick on your Wi-Fi.',
    sends: 'searches, and requests to the one you pick',
    hosts: [],
    built: false,
  ),

  /// The player fetches a typed address itself (ADR-021), so no hosts are
  /// listed and `NetworkGateway` still refuses every request for it.
  streams(
    label: 'Stream addresses',
    summary: 'Plays a web or network address you type.',
    sends: 'a request to the server in the address',
    hosts: [],
    built: true,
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
