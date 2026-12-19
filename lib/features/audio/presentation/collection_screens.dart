import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../data/audio_library.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import 'mini_player.dart';
import 'album_screens.dart';
import 'artist_genre_screens.dart';

export 'album_screens.dart';
export 'artist_genre_screens.dart';
export 'collection_detail_screens.dart';
export 'playlist_screens.dart';

/// A page inside Audio with the shared mini-player at the bottom.
class AudioPage extends StatelessWidget {
  const AudioPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  final String title;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: body,
        ),
      ),
    ),
    bottomNavigationBar: const MiniPlayer(),
  );
}

/// Rebuilds when tags, Favorites or stored audio data change.
Widget libraryBuilder(
  BuildContext context,
  Widget Function(BuildContext context, AudioLibrary library) builder,
) {
  final audio = AudioScope.of(context);
  final library = audio.loadedLibrary!;
  return ListenableBuilder(
    listenable: Listenable.merge([library, audio.store, library.library]),
    builder: (context, _) => builder(context, library),
  );
}

void openAlbum(BuildContext context, AlbumGroup album) => Navigator.of(context)
    .push<void>(
      MaterialPageRoute(builder: (_) => AlbumScreen(albumKey: album.key)),
    );

void openArtist(BuildContext context, String name) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => ArtistScreen(name: name)));

/// Navigates from a track to its album.
void openAlbumOf(BuildContext context, AudioTrack track) {
  final library = AudioScope.of(context).loadedLibrary;
  final album = library?.albums
      .where(
        (album) =>
            album.tracks.any((item) => item.reference == track.reference),
      )
      .firstOrNull;
  if (album != null) openAlbum(context, album);
}

void openArtistOf(BuildContext context, AudioTrack track) {
  final names = splitTagValues(track.tags.artist);
  if (names.isNotEmpty) openArtist(context, names.first);
}

// Albums ---------------------------------------------------------------------
