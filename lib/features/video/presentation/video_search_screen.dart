import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../data/subtitle_search.dart';
import '../data/video_library.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_collections.dart';
import 'video_common.dart';
import 'video_list_view.dart';
import 'video_mini_player.dart';

Future<void> openVideoSearch(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const VideoSearchScreen()));

/// Searches the whole local video library: titles, filenames, extensions,
/// folders and playlist names. Results use the shared list, so they can be
/// sorted, filtered (format, watched state, length, orientation, Favorites)
/// and selected.
class VideoSearchScreen extends StatefulWidget {
  const VideoSearchScreen({super.key});

  @override
  State<VideoSearchScreen> createState() => _VideoSearchScreenState();
}

class _VideoSearchScreenState extends State<VideoSearchScreen> {
  final _field = TextEditingController();
  Timer? _debounce;
  String _query = '';

  /// The words whose lines were asked for, and what was found.
  String? _subtitleQuery;
  Future<List<SubtitleHit>>? _lines;

  void _searchLines(VideoLibrary library) => setState(() {
    final query = _subtitleQuery = _query;
    _lines = searchSubtitles(
      library.items,
      query,
      cancelled: () => !mounted || _subtitleQuery != query,
    );
  });

  @override
  void dispose() {
    _debounce?.cancel();
    _field.dispose();
    super.dispose();
  }

  void _changed(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  void _remember(VideoServices video, String query) {
    if (query.isEmpty) return;
    video.recentSearches
      ..remove(query)
      ..insert(0, query);
    if (video.recentSearches.length > 10) video.recentSearches.removeLast();
  }

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _field,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search videos, folders, playlists',
            border: InputBorder.none,
            filled: false,
          ),
          onChanged: _changed,
          onSubmitted: (value) {
            _debounce?.cancel();
            setState(() => _query = value.trim());
            _remember(video, _query);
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
      bottomNavigationBar: const VideoMiniPlayer(),
      body: library == null
          ? const ListNotice('Open Videos to load your library first.')
          : ListenableBuilder(
              listenable: Listenable.merge([
                library,
                video.store,
                library.library,
              ]),
              builder: (context, _) =>
                  _query.isEmpty ? _history(video) : _results(context, video),
            ),
    );
  }

  Widget _history(VideoServices video) {
    final searches = video.recentSearches;
    if (searches.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Search your local videos. Nothing leaves your device.'),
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

  Widget _results(BuildContext context, VideoServices video) {
    final library = video.loadedLibrary!;
    final folded = _query.toLowerCase();
    final playlists = [
      for (final playlist in video.store.playlists)
        if (playlist.name.toLowerCase().contains(folded)) playlist,
    ];
    final List<VideoItem> items = library.search(_query);
    final incomplete =
        library.loading ||
        library.readingDetails ||
        (library.device?.running ?? false);
    return VideoListView(
      listKey: 'search',
      items: items,
      // Best match first until the person picks another order.
      defaultSort: VideoSort.original,
      sorts: VideoSort.values,
      highlight: [
        for (final word in folded.split(RegExp(r'\s+')))
          if (word.isNotEmpty) word,
      ],
      emptyMessage: 'No video names match “$_query”.',
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_query.length >= 2 && _subtitleQuery != _query)
            ListTile(
              leading: const Icon(Icons.subtitles_outlined),
              title: const Text('Search inside subtitle files'),
              onTap: () => _searchLines(library),
            ),
          if (_subtitleQuery == _query)
            FutureBuilder<List<SubtitleHit>>(
              future: _lines,
              builder: (context, snapshot) {
                final hits = snapshot.data;
                if (snapshot.connectionState != ConnectionState.done) {
                  return const ListTile(title: Text('Reading subtitles…'));
                }
                if (hits == null || hits.isEmpty) {
                  return const ListTile(
                    title: Text('No subtitle line holds these words.'),
                  );
                }
                return Column(
                  children: [
                    for (final hit in hits)
                      ListTile(
                        leading: const Icon(Icons.subtitles_outlined),
                        title: Text(
                          hit.line,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${videoTime(hit.at)} · ${hit.item.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () {
                          _remember(video, _query);
                          unawaited(
                            playVideos(context, [hit.item], startAt: hit.at),
                          );
                        },
                      ),
                  ],
                );
              },
            ),
          if (incomplete)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Your library is still being indexed. Results may be incomplete.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          for (final playlist in playlists.take(5))
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: Text(playlist.name),
              subtitle: const Text('Playlist'),
              onTap: () {
                _remember(video, _query);
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        VideoPlaylistScreen(playlistId: playlist.id),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
