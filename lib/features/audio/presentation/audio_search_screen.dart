import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/porta_page_route.dart';

import '../audio_services.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import 'mini_player.dart';
import '../../../shared/scroll_peek.dart';

Future<void> openAudioSearch(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const AudioSearchScreen()));

/// Searches the whole local audio library, not just a loaded page. Matching
/// is case-insensitive and partial, on titles, filenames, artists, albums,
/// genres, composers and folders.
class AudioSearchScreen extends StatefulWidget {
  const AudioSearchScreen({super.key});

  @override
  State<AudioSearchScreen> createState() => _AudioSearchScreenState();
}

class _AudioSearchScreenState extends State<AudioSearchScreen> {
  final _field = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String? _format;
  int _shown = 50;

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _shown = 50;
      });
    });
  }

  void _remember(AudioServices audio) {
    final query = _query;
    if (query.isEmpty) return;
    audio.recentSearches
      ..remove(query)
      ..insert(0, query);
    if (audio.recentSearches.length > 10) audio.recentSearches.removeLast();
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _field,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search tracks, artists, albums, folders',
            border: InputBorder.none,
            filled: false,
          ),
          onChanged: _changed,
          onSubmitted: (value) {
            _debounce?.cancel();
            setState(() => _query = value.trim());
            _remember(audio);
          },
        ),
        actions: [
          if (_field.text.isNotEmpty)
            IconButton(
              tooltip: 'Clear search',
              icon: const Icon(Icons.close),
              onPressed: () {
                _field.clear();
                _changed('');
              },
            ),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
      body: library == null
          ? const Center(child: Text('Open Audio to load your library first.'))
          : ListenableBuilder(
              listenable: Listenable.merge([
                library,
                audio.store,
                library.library,
              ]),
              builder: (context, _) =>
                  _query.isEmpty ? _history(audio) : _results(context, audio),
            ),
    );
  }

  Widget _history(AudioServices audio) {
    final searches = audio.recentSearches;
    if (searches.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Search your local audio. Nothing leaves your device.'),
        ),
      );
    }
    return ListView(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        ListTile(
          title: const Text('Recent searches'),
          trailing: TextButton(
            onPressed: () => setState(searches.clear),
            child: const Text('Clear'),
          ),
        ),
        for (final search in searches)
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(search),
            onTap: () {
              _field.text = search;
              setState(() => _query = search);
            },
          ),
      ],
    );
  }

  Widget _results(BuildContext context, AudioServices audio) {
    final library = audio.loadedLibrary!;
    final folded = _query.toLowerCase();
    final all = library.search(_query);
    final formats = {for (final track in all) ?track.format}.toList()..sort();
    final tracks = _format == null
        ? all
        : [
            for (final track in all)
              if (track.format == _format) track,
          ];
    final albums = [
      for (final album in library.albums)
        if (!album.unknown &&
            (album.title.toLowerCase().contains(folded) ||
                album.artist.toLowerCase().contains(folded)))
          album,
    ];
    final artists = [
      for (final artist in library.artists)
        if (!artist.unknown && artist.name.toLowerCase().contains(folded))
          artist,
    ];
    final incomplete =
        library.loading ||
        library.readingTags ||
        (library.device?.running ?? false);
    final colors = Theme.of(context).colorScheme;
    void play(AudioTrack track) {
      _remember(audio);
      unawaited(
        audio.controller.playTracks(
          tracks,
          start: tracks.indexOf(track),
          sourceLabel: 'Search results',
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        if (incomplete)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'Your library is still being indexed. Results may be incomplete.',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ),
        if (formats.length > 1)
          ScrollPeek(
            peekId: 'audio search formats',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  for (final format in [null, ...formats])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(format ?? 'All formats'),
                        selected: _format == format,
                        onSelected: (_) => setState(() => _format = format),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (tracks.isEmpty && albums.isEmpty && artists.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              'No audio matches “$_query”.',
              textAlign: TextAlign.center,
            ),
          ),
        if (artists.isNotEmpty) ...[
          _heading(context, 'Artists'),
          for (final artist in artists.take(5))
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(artist.name),
              subtitle: Text(countLabel(artist.tracks.length, 'track')),
              onTap: () {
                _remember(audio);
                openArtist(context, artist.name);
              },
            ),
        ],
        if (albums.isNotEmpty) ...[
          _heading(context, 'Albums'),
          for (final album in albums.take(5))
            ListTile(
              leading: AudioArtwork(
                albumKey: album.key,
                track: album.artworkTrack,
              ),
              title: Text(album.title),
              subtitle: Text(album.artist),
              onTap: () {
                _remember(audio);
                openAlbum(context, album);
              },
            ),
        ],
        if (tracks.isNotEmpty) ...[
          _heading(context, countLabel(tracks.length, 'track')),
          for (final track in tracks.take(_shown))
            TrackTile(
              track: track,
              onTap: () => play(track),
              onMenu: () => showTrackActions(
                context,
                track,
                onOpenAlbum: (track) => openAlbumOf(context, track),
                onOpenArtist: (track) => openArtistOf(context, track),
              ),
            ),
          if (tracks.length > _shown)
            Center(
              child: TextButton(
                onPressed: () => setState(() => _shown += 50),
                child: Text('Show more (${tracks.length - _shown} remaining)'),
              ),
            ),
        ],
      ],
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}
