import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/sticky_hero_scroll_view.dart';
import '../../files/file_details.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../data/audio_store.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';
import 'track_list_view.dart';
import 'collection_screens.dart';

enum ListeningCollection {
  favorites(
    'Favorites',
    Icons.star_outline_rounded,
    'Audio you marked as a favorite in PORTA.',
  ),
  recent(
    'Recently played',
    Icons.history,
    'Tracks you listened to for at least 10 seconds, newest first.',
  ),
  mostPlayed(
    'Most played',
    Icons.trending_up,
    'A play counts after 30 seconds of listening, or half of a shorter track. Seeking does not count.',
  ),
  neverPlayed(
    'Never played',
    Icons.visibility_off_outlined,
    'Audio PORTA found that you have not listened to yet. A play counts after 30 seconds, and only while Count plays is on.',
  ),
  added(
    'Recently added',
    Icons.new_releases_outlined,
    'Audio in the order PORTA first found it, newest first.',
  ),
  withLyrics(
    'With Lyrics',
    Icons.lyrics_outlined,
    'Tracks with offline lyrics added in PORTA, a sibling .lrc file, or embedded lyrics.',
  );

  const ListeningCollection(this.label, this.icon, this.description);
  final String label;
  final IconData icon;
  final String description;
}

void openCollection(BuildContext context, ListeningCollection collection) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CollectionScreen(collection: collection),
      ),
    );

class CollectionScreen extends StatelessWidget {
  const CollectionScreen({super.key, required this.collection});

  final ListeningCollection collection;

  @override
  Widget build(BuildContext context) {
    if (collection == ListeningCollection.withLyrics) {
      return const WithLyricsScreen();
    }
    return libraryBuilder(context, (context, library) {
      final audio = AudioScope.of(context);
      final store = audio.store;
      final List<AudioTrack> tracks;
      switch (collection) {
        case ListeningCollection.favorites:
          tracks = [
            for (final file in library.library.favorites)
              if (file.details.category == FileCategory.audio)
                library.resolveFile(file),
          ];
        case ListeningCollection.recent:
          tracks = [
            for (final entry in store.history) library.resolveFile(entry.file),
          ];
        case ListeningCollection.mostPlayed:
          tracks = [
            for (final track in library.tracks)
              if ((store.entry(track.reference)?.plays ?? 0) > 0) track,
          ];
          tracks.sort(
            (a, b) => store
                .entry(b.reference)!
                .plays
                .compareTo(store.entry(a.reference)!.plays),
          );
          if (tracks.length > 100) tracks.removeRange(100, tracks.length);
        case ListeningCollection.neverPlayed:
          tracks = [
            for (final track in library.tracks)
              if ((store.entry(track.reference)?.plays ?? 0) == 0) track,
          ];
          tracks.sort((a, b) {
            final seenA = store.entry(a.reference)?.seen ?? DateTime(0);
            final seenB = store.entry(b.reference)?.seen ?? DateTime(0);
            return seenB.compareTo(seenA);
          });
          if (tracks.length > 500) tracks.removeRange(500, tracks.length);
        case ListeningCollection.added:
          tracks = [...library.tracks]
            ..sort((a, b) {
              final seenA = store.entry(a.reference)?.seen ?? DateTime(0);
              final seenB = store.entry(b.reference)?.seen ?? DateTime(0);
              return seenB.compareTo(seenA);
            });
          if (tracks.length > 200) tracks.removeRange(200, tracks.length);
        case ListeningCollection.withLyrics:
          tracks = const [];
      }
      // Defaults: Recently played newest first, Most played highest count
      // first, Recently added newest first, Favorites by title. Each
      // collection remembers the listener's own choice separately.
      final (defaultSort, defaultDescending) = switch (collection) {
        ListeningCollection.recent => (TrackSort.original, false),
        ListeningCollection.mostPlayed => (TrackSort.plays, true),
        ListeningCollection.neverPlayed => (TrackSort.added, true),
        ListeningCollection.added => (TrackSort.added, true),
        ListeningCollection.favorites => (TrackSort.title, false),
        ListeningCollection.withLyrics => (TrackSort.title, false),
      };
      final ranks = {
        for (final (index, track) in tracks.indexed) track.reference: index + 1,
      };
      return AudioPage(
        title: collection.label,
        actions: [
          if (collection == ListeningCollection.recent)
            TextButton(
              onPressed: store.history.isEmpty
                  ? null
                  : () async {
                      if (await confirmAudioAction(
                            context,
                            title: 'Clear listening history?',
                            message: 'This clears Recently played in Audio. Your files, playlists and PORTA’s Recent files are not changed.',
                            confirm: 'Clear',
                          ) &&
                          context.mounted) {
                        await runAudioAction(context, store.clearHistory);
                      }
                    },
              child: const Text('Clear'),
            ),
        ],
        body: StickyHeroScrollView(
          hero: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Text(
              collection.description,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          body: TrackListView(
            storageKey: 'collection:${collection.name}',
            sortKey: 'collection:${collection.name}',
            queueSourceLabel: collection.label,
            detailOf: collection == ListeningCollection.mostPlayed
                ? (track) {
                    final plays = store.entry(track.reference)?.plays ?? 0;
                    return '#${ranks[track.reference]} · ${countLabel(plays, 'play')}';
                  }
                : null,
            tracks: tracks,
            initialSort: defaultSort,
            initialDescending: defaultDescending,
            sorts: [
              if (collection == ListeningCollection.recent) TrackSort.original,
              ...TrackSort.values.skip(1),
            ],
            emptyMessage: switch (collection) {
              ListeningCollection.favorites =>
                'No audio favorites yet. Use a track’s menu to add one.',
              ListeningCollection.recent =>
                store.rememberHistory
                    ? 'Nothing played yet.'
                    : 'Listening history is off. Turn it on in Audio settings.',
              ListeningCollection.mostPlayed =>
                'Play counts appear after you listen to a few tracks.',
              ListeningCollection.neverPlayed =>
                library.tracks.isEmpty
                    ? 'No audio found yet.'
                    : 'Every track has been played.',
              ListeningCollection.added => 'No audio found yet.',
              ListeningCollection.withLyrics => 'No tracks with lyrics found.',
            },
            trackActions: collection == ListeningCollection.recent
                ? (track, _) => [
                    TrackAction(
                      Icons.history_toggle_off,
                      'Remove from history',
                      () => runAudioAction(
                        context,
                        () => store.removeHistory(track.reference),
                      ),
                    ),
                  ]
                : null,
            onOpenAlbum: (track) => openAlbumOf(context, track),
            onOpenArtist: (track) => openArtistOf(context, track),
            usePrimaryScroll: true,
          ),
        ),
      );
    });
  }
}

class WithLyricsScreen extends StatefulWidget {
  const WithLyricsScreen({super.key});

  @override
  State<WithLyricsScreen> createState() => _WithLyricsScreenState();
}

class _WithLyricsScreenState extends State<WithLyricsScreen> {
  AudioLibrary? _library;
  AudioStore? _store;
  Future<List<AudioTrack>>? _tracks;
  List<AudioTrack>? _lastTracks;
  bool _loading = false;
  bool _dirty = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary;
    if (library == null) return;
    if (!identical(library, _library) || !identical(audio.store, _store)) {
      _library?.removeListener(_recheck);
      _store?.removeListener(_recheck);
      _library = library..addListener(_recheck);
      _store = audio.store..addListener(_recheck);
      _startLoad(library);
    }
  }

  @override
  void dispose() {
    _library?.removeListener(_recheck);
    _store?.removeListener(_recheck);
    super.dispose();
  }

  void _startLoad(AudioLibrary library, {bool refresh = false}) {
    if (_loading) {
      _dirty = true;
      return;
    }
    _loading = true;
    _tracks = library.lyricsTracks(refresh: refresh).then((tracks) {
      _lastTracks = tracks;
      _loading = false;
      if (_dirty && mounted) {
        _dirty = false;
        setState(() => _startLoad(library));
      }
      return tracks;
    });
  }

  void _recheck() {
    final library = _library;
    if (!mounted || library == null) return;
    if (_loading) {
      _dirty = true;
      return;
    }
    setState(() => _startLoad(library));
  }

  void _refresh() {
    final library = _library;
    if (library == null) return;
    setState(() {
      _loading = false;
      _dirty = false;
      _startLoad(library, refresh: true);
    });
  }

  @override
  Widget build(BuildContext context) => libraryBuilder(
    context,
    (context, library) => AudioPage(
      title: ListeningCollection.withLyrics.label,
      actions: [
        IconButton(
          tooltip: 'Check for lyrics again',
          icon: const Icon(Icons.refresh),
          onPressed: _refresh,
        ),
      ],
      body: FutureBuilder<List<AudioTrack>>(
        future: _tracks,
        builder: (context, snapshot) {
          final tracks = snapshot.data ?? _lastTracks;
          if (snapshot.connectionState != ConnectionState.done &&
              tracks == null) {
            return const Center(
              child: CircularProgressIndicator(
                semanticsLabel: 'Finding tracks with lyrics',
              ),
            );
          }
          return StickyHeroScrollView(
            hero: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                ListeningCollection.withLyrics.description,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            body: TrackListView(
              storageKey: 'collection:withLyrics',
              sortKey: 'collection:withLyrics',
              queueSourceLabel: ListeningCollection.withLyrics.label,
              tracks: tracks ?? const [],
              emptyMessage: 'No tracks with offline lyrics yet. Add a .lrc file from any track menu or Lyrics view.',
              onOpenAlbum: (track) => openAlbumOf(context, track),
              onOpenArtist: (track) => openArtistOf(context, track),
              usePrimaryScroll: true,
            ),
          );
        },
      ),
    ),
  );
}

// Library Folders ------------------------------------------------------------

void openAudioFolder(
  BuildContext context,
  AudioMusicFolder folder, {
  required String storageLabel,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => AudioFolderScreen(
      folderPath: folder.path,
      title: folder.name,
      storageLabel: storageLabel,
      relativePath: folder.relativePath,
    ),
  ),
);

class AudioFolderScreen extends StatelessWidget {
  const AudioFolderScreen({
    super.key,
    required this.folderPath,
    required this.title,
    required this.storageLabel,
    required this.relativePath,
  });

  final String folderPath;
  final String title;
  final String storageLabel;
  final String relativePath;

  @override
  Widget build(BuildContext context) =>
      libraryBuilder(context, (context, library) {
        AudioMusicFolder? match;
        String sectionName = storageLabel;
        for (final section in library.storageFolders) {
          for (final folder in section.folders) {
            if (folder.path == folderPath) {
              match = folder;
              sectionName = section.label;
              break;
            }
          }
          if (match != null) break;
        }
        final tracks = match?.tracks ?? const <AudioTrack>[];
        final colors = Theme.of(context).colorScheme;
        return AudioPage(
          title: match?.name ?? title,
          actions: [
            IconButton(
              tooltip: 'Add folder to queue',
              icon: const Icon(Icons.queue_music),
              onPressed: tracks.isEmpty
                  ? null
                  : () {
                      unawaited(
                        AudioScope.of(context).controller.addToQueue(tracks),
                      );
                      showAudioMessage(context, 'Added to queue.');
                    },
            ),
            IconButton(
              tooltip: 'Add folder to playlist',
              icon: const Icon(Icons.playlist_add),
              onPressed: tracks.isEmpty
                  ? null
                  : () => addToPlaylist(context, tracks),
            ),
          ],
          body: TrackListView(
            storageKey: 'folder:$folderPath',
            sortKey: 'folder-detail',
            queueSourceLabel: match?.name ?? title,
            tracks: tracks,
            emptyMessage: 'No music files remain in this folder.',
            header: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                '$sectionName · ${match?.relativePath ?? relativePath}',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
            onOpenAlbum: (track) => openAlbumOf(context, track),
            onOpenArtist: (track) => openArtistOf(context, track),
          ),
        );
      });
}

// Playlists ------------------------------------------------------------------
