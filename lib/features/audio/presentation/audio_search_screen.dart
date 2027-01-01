import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/sort_sheet.dart';
import '../../../shared/highlighted_text.dart';
import '../../../shared/porta_page_route.dart';

import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics_search.dart';
import '../domain/search_rank.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import 'mini_player.dart';
import 'track_list_view.dart' show TrackSort, sortTracks;
import '../../../shared/scroll_peek.dart';

Future<void> openAudioSearch(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const AudioSearchScreen()));

/// Searches the whole local audio library, not just a loaded page. Matching
/// is case-insensitive and partial, on titles, filenames, artists, albums,
/// genres, composers, folders and lines of lyrics.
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
  _Scope _scope = _Scope.all;

  int _shown = 50;

  /// The songs found by their lyrics, and what was searched for them.
  List<(AudioTrack, String)> _lines = const [];
  String _linesFor = '';
  int _lineSearch = 0;

  void _setQuery(String query) {
    setState(() {
      _query = query;
      _shown = 50;
    });
    unawaited(_findLines(query));
  }

  Future<void> _findLines(String query) async {
    final search = ++_lineSearch;
    final library = AudioScope.of(context).loadedLibrary;
    if (library == null) return;
    final found = await library.searchLyrics(
      query,
      cancelled: () => !mounted || search != _lineSearch,
    );
    if (!mounted || search != _lineSearch) return;
    setState(() {
      _lines = found;
      _linesFor = query;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _setQuery(value.trim());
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
            _setQuery(value.trim());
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
          ? const ListNotice('Open Audio to load your library first.')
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

  void _useSearch(AudioServices audio, String search) {
    _debounce?.cancel();
    _field.value = TextEditingValue(
      text: search,
      selection: TextSelection.collapsed(offset: search.length),
    );
    _setQuery(search);
    _remember(audio);
  }

  Widget _history(AudioServices audio) {
    final searches = audio.recentSearches;
    final colors = Theme.of(context).colorScheme;
    if (searches.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search, size: 40, color: colors.onSurfaceVariant),
              const SizedBox(height: 12),
              const Text(
                'Search your local audio.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'Try a title, artist, album, genre, composer, folder or a '
                'line of the lyrics. Nothing leaves your device.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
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
            child: const Text('Clear all'),
          ),
        ),
        for (final search in searches.toList())
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(search, maxLines: 1, overflow: TextOverflow.ellipsis),
            // Tapping runs the search again with the cursor at the end of the
            // text, so it can be changed straight away.
            onTap: () => _useSearch(audio, search),
            trailing: IconButton(
              tooltip: 'Remove "$search" from recent searches',
              icon: const Icon(Icons.close, size: 20),
              onPressed: () => setState(() => searches.remove(search)),
            ),
          ),
      ],
    );
  }

  Widget _results(BuildContext context, AudioServices audio) {
    final library = audio.loadedLibrary!;
    final folded = _query.toLowerCase();
    final terms = searchTerms(_query);
    final all = library.search(_query);
    final formats = {for (final track in all) ?track.format}.toList()..sort();
    final byFormat = _format == null
        ? all
        : [
            for (final track in all)
              if (track.format == _format) track,
          ];
    // Kept across visits; best match first until another order is chosen.
    final saved = audio.store.sortFor('search');
    final sort = _SearchSort.values.asNameMap()[saved?.$1] ?? _SearchSort.best;
    final descending = saved?.$2 ?? false;
    final tracks = sortTracks(
      sort == _SearchSort.best ? rankSearchResults(byFormat, _query) : byFormat,
      sort.track,
      descending: descending,
      audio: audio,
    );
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
    final genres = [
      for (final genre in library.genres)
        if (!genre.unknown && genre.name.toLowerCase().contains(folded)) genre,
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

    final current = _linesFor == _query;
    final lines = current ? _lines : const <(AudioTrack, String)>[];
    final searchingLines = !current && canSearchLyrics(_query);
    final counts = {
      _Scope.lyrics: lines.length,
      _Scope.tracks: all.length,
      _Scope.albums: albums.length,
      _Scope.artists: artists.length,
      _Scope.genres: genres.length,
    };
    // A scope with nothing in it is left out, so every chip leads somewhere.
    final scopes = [
      _Scope.all,
      for (final scope in _Scope.values)
        if (scope != _Scope.all && counts[scope]! > 0) scope,
    ];
    final scope = scopes.contains(_scope) ? _scope : _Scope.all;
    final showTracks = scope == _Scope.all || scope == _Scope.tracks;
    final limit = scope == _Scope.all ? 5 : 200;
    final nothing =
        all.isEmpty &&
        albums.isEmpty &&
        artists.isEmpty &&
        genres.isEmpty &&
        lines.isEmpty;

    Widget more(String label, _Scope target) => Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: TextButton(
          onPressed: () => setState(() => _scope = target),
          child: Text(label),
        ),
      ),
    );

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
        if (!nothing && scopes.length > 2)
          ScrollPeek(
            peekId: 'audio search scopes',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  for (final item in scopes)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(
                          item == _Scope.all
                              ? 'All'
                              : '${item.label} ${counts[item]}',
                        ),
                        selected: scope == item,
                        onSelected: (_) => setState(() {
                          _scope = item;
                          _shown = 50;
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (showTracks && formats.length > 1)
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
                        onSelected: (_) => setState(() {
                          _format = format;
                          _shown = 50;
                        }),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (nothing && searchingLines)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Text('Searching lyrics…', textAlign: TextAlign.center),
          ),
        if (nothing && !searchingLines)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                Text(
                  'No audio matches “$_query”.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                Text(
                  'Check the spelling, or try fewer words.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        if (!nothing &&
            showTracks &&
            tracks.isEmpty &&
            byFormat.isEmpty &&
            _format != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Row(
              children: [
                Expanded(child: Text('No $_format tracks match.')),
                TextButton(
                  onPressed: () => setState(() => _format = null),
                  child: const Text('Show all formats'),
                ),
              ],
            ),
          ),
        if ((scope == _Scope.all || scope == _Scope.artists) &&
            artists.isNotEmpty) ...[
          _heading(context, 'Artists'),
          for (final artist in artists.take(limit))
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: HighlightedText(artist.name, terms: terms),
              subtitle: Text(countLabel(artist.tracks.length, 'track')),
              onTap: () {
                _remember(audio);
                openArtist(context, artist.name);
              },
            ),
          if (scope == _Scope.all && artists.length > limit)
            more('See all ${artists.length} artists', _Scope.artists),
        ],
        if ((scope == _Scope.all || scope == _Scope.albums) &&
            albums.isNotEmpty) ...[
          _heading(context, 'Albums'),
          for (final album in albums.take(limit))
            ListTile(
              leading: AudioArtwork(
                albumKey: album.key,
                track: album.artworkTrack,
              ),
              title: HighlightedText(album.title, terms: terms),
              subtitle: HighlightedText(album.artist, terms: terms),
              onTap: () {
                _remember(audio);
                openAlbum(context, album);
              },
            ),
          if (scope == _Scope.all && albums.length > limit)
            more('See all ${albums.length} albums', _Scope.albums),
        ],
        if ((scope == _Scope.all || scope == _Scope.genres) &&
            genres.isNotEmpty) ...[
          _heading(context, 'Genres'),
          for (final genre in genres.take(limit))
            ListTile(
              leading: const Icon(Icons.category_outlined),
              title: HighlightedText(genre.name, terms: terms),
              subtitle: Text(countLabel(genre.tracks.length, 'track')),
              onTap: () {
                _remember(audio);
                unawaited(
                  Navigator.of(context).push<void>(
                    PortaPageRoute(
                      builder: (_) => GenreScreen(name: genre.name),
                    ),
                  ),
                );
              },
            ),
          if (scope == _Scope.all && genres.length > limit)
            more('See all ${genres.length} genres', _Scope.genres),
        ],
        if (showTracks && tracks.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    countLabel(tracks.length, 'track'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                SortButton(
                  options: _SearchSort.values,
                  sort: sort,
                  descending: descending,
                  changed: sort != _SearchSort.best || descending,
                  onChanged: (sort, descending) => unawaited(
                    audio.store.setSort('search', sort.name, descending),
                  ),
                ),
              ],
            ),
          ),
          for (final track in tracks.take(_shown))
            TrackTile(
              track: track,
              detail: searchMatchNote(track, terms),
              highlight: terms,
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
        if ((scope == _Scope.all || scope == _Scope.lyrics) &&
            lines.isNotEmpty) ...[
          _heading(context, 'Lyrics'),
          for (final (track, line) in lines.take(limit))
            TrackTile(
              track: track,
              detail: '“$line”',
              highlight: terms,
              onTap: () {
                _remember(audio);
                final found = [for (final (track, _) in lines) track];
                unawaited(
                  audio.controller.playTracks(
                    found,
                    start: found.indexOf(track),
                    sourceLabel: 'Search results',
                  ),
                );
              },
              onMenu: () => showTrackActions(
                context,
                track,
                onOpenAlbum: (track) => openAlbumOf(context, track),
                onOpenArtist: (track) => openArtistOf(context, track),
              ),
            ),
          if (scope == _Scope.all && lines.length > limit)
            more('See all ${lines.length} lyric matches', _Scope.lyrics),
        ],
      ],
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

enum _Scope {
  all('All'),
  tracks('Tracks'),
  albums('Albums'),
  artists('Artists'),
  genres('Genres'),
  lyrics('Lyrics');

  const _Scope(this.label);
  final String label;
}

/// The orders offered for results. Null is best match first.
/// The orders for search results: as found, or as in any song list.
enum _SearchSort implements SortChoice {
  best(TrackSort.original),
  title(TrackSort.title),
  artist(TrackSort.artist),
  album(TrackSort.album),
  duration(TrackSort.duration),
  added(TrackSort.added);

  const _SearchSort(this.track);
  final TrackSort track;

  @override
  String get label => this == best ? 'Best match' : track.label;
  @override
  SortWords get words => track.words;
}
