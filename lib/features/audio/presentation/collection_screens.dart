import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../../../shared/sticky_hero_scroll_view.dart';
import '../../files/file_details.dart';
import '../../files/system_file_picker.dart';
import '../../library/local_library.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../data/audio_store.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import '../domain/m3u.dart';
import 'audio_common.dart';
import 'mini_player.dart';
import 'track_list_view.dart';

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

class AlbumCard extends StatelessWidget {
  const AlbumCard({super.key, required this.album, required this.onTap});

  final AlbumGroup album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final details = [
      album.artist,
      if (album.year case final year?) '$year',
    ].join(' · ');
    return Semantics(
      button: true,
      label:
          '${album.title}, $details, ${countLabel(album.tracks.length, 'track')}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: LayoutBuilder(
            builder: (context, bounds) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AudioArtwork(
                  track: album.artworkTrack,
                  size: bounds.maxWidth,
                  radius: 14,
                ),
                const SizedBox(height: 8),
                Text(
                  album.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  details,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum AlbumSort {
  name('Album name'),
  artist('Artist'),
  year('Release year'),
  added('Date added'),
  tracks('Track count');

  const AlbumSort(this.label);
  final String label;
}

List<AlbumGroup> sortAlbums(
  List<AlbumGroup> albums,
  AlbumSort sort,
  AudioStore store,
) {
  DateTime? added(AlbumGroup album) => album.tracks
      .map((track) => store.entry(track.reference)?.seen)
      .whereType<DateTime>()
      .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
  int titles(AlbumGroup a, AlbumGroup b) => compareText(a.title, b.title);
  return [...albums]..sort((a, b) {
    if (a.unknown != b.unknown) return a.unknown ? 1 : -1;
    final result = switch (sort) {
      AlbumSort.name => titles(a, b),
      AlbumSort.artist => compareText(a.artist, b.artist),
      AlbumSort.year => (b.year ?? 0).compareTo(a.year ?? 0),
      AlbumSort.added => (added(b) ?? DateTime(0)).compareTo(
        added(a) ?? DateTime(0),
      ),
      AlbumSort.tracks => b.tracks.length.compareTo(a.tracks.length),
    };
    return result != 0 ? result : titles(a, b);
  });
}

class AlbumGrid extends StatelessWidget {
  const AlbumGrid({
    super.key,
    required this.albums,
    this.storageKey,
    this.headerSliver,
  });

  final List<AlbumGroup> albums;
  final String? storageKey;
  final Widget? headerSliver;

  @override
  Widget build(BuildContext context) {
    final dockInset = bottomOverlayClearance(context);
    return CustomScrollView(
      key: storageKey == null ? null : PageStorageKey(storageKey),
      slivers: [
        ?headerSliver,
        SliverPadding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, 24 + dockInset),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisExtent: 250,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
            ),
            itemCount: albums.length,
            itemBuilder: (context, index) => AlbumCard(
              album: albums[index],
              onTap: () => openAlbum(context, albums[index]),
            ),
          ),
        ),
      ],
    );
  }
}

class AlbumScreen extends StatelessWidget {
  const AlbumScreen({super.key, required this.albumKey});

  final String albumKey;

  @override
  Widget build(BuildContext context) => libraryBuilder(context, (
    context,
    library,
  ) {
    final album = library.albums
        .where((album) => album.key == albumKey)
        .firstOrNull;
    if (album == null) {
      return const AudioPage(
        title: 'Album',
        body: Center(child: Text('This album is no longer in your library.')),
      );
    }
    final multiDisc = album.discs.length > 1;
    final theme = Theme.of(context);
    final facts = [
      if (album.year case final year?) '$year',
      countLabel(album.tracks.length, 'track'),
      if (album.duration case final duration?) totalLabel(duration),
    ].join(' · ');
    return AudioPage(
      title: album.title,
      actions: [
        IconButton(
          tooltip: 'Add album to queue',
          icon: const Icon(Icons.queue_music),
          onPressed: () {
            unawaited(
              AudioScope.of(context).controller.addToQueue(album.tracks),
            );
            showAudioMessage(context, 'Added to queue.');
          },
        ),
        IconButton(
          tooltip: 'Add album to playlist',
          icon: const Icon(Icons.playlist_add),
          onPressed: () => addToPlaylist(context, album.tracks),
        ),
      ],
      body: StickyHeroScrollView(
        hero: Padding(
          padding: const EdgeInsets.all(20),
          child: Wrap(
            spacing: 20,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              AudioArtwork(track: album.artworkTrack, size: 180, radius: 18),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        album.title,
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: album.artist == 'Various artists'
                          ? null
                          : () => openArtist(context, album.artist),
                      child: Text(
                        album.artist,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      facts,
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        body: TrackListView(
          storageKey: 'album:$albumKey',
          sortKey: 'album-detail',
          queueSourceLabel: album.title,
          tracks: album.tracks,
          initialSort: TrackSort.trackNumber,
          sorts: const [
            TrackSort.trackNumber,
            TrackSort.title,
            TrackSort.duration,
          ],
          numbered: true,
          showAlbum: false,
          sectionOf: multiDisc
              ? (track) => 'Disc ${track.tags.disc ?? 1}'
              : null,
          onOpenArtist: (track) => openArtistOf(context, track),
          usePrimaryScroll: true,
        ),
      ),
    );
  });
}

// Artists --------------------------------------------------------------------

class ArtistScreen extends StatelessWidget {
  const ArtistScreen({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) => libraryBuilder(context, (
    context,
    library,
  ) {
    final folded = name.toLowerCase();
    final artist = library.artists
        .where((artist) => artist.name.toLowerCase() == folded)
        .firstOrNull;
    if (artist == null) {
      return AudioPage(
        title: name,
        body: const Center(child: Text('No tracks by this artist remain.')),
      );
    }
    final albums = groupAlbums(artist.tracks)
        .where((album) => !album.unknown)
        .toList();
    return AudioPage(
      title: artist.name,
      body: StickyHeroScrollView(
        hero: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 36,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primaryContainer,
                    child: Icon(
                      Icons.person_outline,
                      size: 36,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            artist.name,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                        Text(
                          '${countLabel(artist.tracks.length, 'track')} · ${countLabel(albums.length, 'album')}',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (albums.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text(
                  'Albums',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              SizedBox(
                height: 230,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: albums.length,
                  itemBuilder: (context, index) => SizedBox(
                    width: 160,
                    child: AlbumCard(
                      album: albums[index],
                      onTap: () =>
                          openAlbumOf(context, albums[index].tracks.first),
                    ),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(
                'Tracks',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
        ),
        body: TrackListView(
          storageKey: 'artist:$folded',
          sortKey: 'artist-detail',
          queueSourceLabel: artist.name,
          tracks: artist.tracks,
          onOpenAlbum: (track) => openAlbumOf(context, track),
          usePrimaryScroll: true,
        ),
      ),
    );
  });
}

/// How Artists, Genres and Playlists are ordered. Saved per list.
enum GroupSort {
  created('Date created'),
  name('Name'),
  tracks('Number of tracks');

  const GroupSort(this.label);
  final String label;
}

(GroupSort, bool) groupSortFor(
  AudioStore store,
  String key,
  GroupSort fallback,
) {
  final saved = store.sortFor(key);
  final sort = GroupSort.values.asNameMap()[saved?.$1];
  return sort == null ? (fallback, false) : (sort, saved!.$2);
}

/// Sorts [items]. Ties fall back to the name, and [last] items (such as
/// Unknown artist) stay at the end in either direction.
List<T> sortGroups<T>(
  List<T> items,
  GroupSort sort,
  bool descending, {
  required String Function(T item) name,
  required int Function(T item) count,
  bool Function(T item)? last,
}) {
  if (sort == GroupSort.created) {
    return descending ? items.reversed.toList() : List.of(items);
  }
  int byName(T a, T b) =>
      name(a).toLowerCase().compareTo(name(b).toLowerCase());
  final sorted = List.of(items)
    ..sort((a, b) {
      final lastA = last?.call(a) ?? false;
      final lastB = last?.call(b) ?? false;
      if (lastA != lastB) return lastA ? 1 : -1;
      final order = sort == GroupSort.tracks
          ? count(a).compareTo(count(b))
          : byName(a, b);
      if (order != 0) return descending ? -order : order;
      return byName(a, b);
    });
  return sorted;
}

/// A sort menu for a group list, saved under [storeKey].
class GroupSortButton extends StatelessWidget {
  const GroupSortButton({
    super.key,
    required this.storeKey,
    required this.options,
    required this.fallback,
  });

  final String storeKey;
  final List<GroupSort> options;
  final GroupSort fallback;

  @override
  Widget build(BuildContext context) {
    final store = AudioScope.of(context).store;
    final (sort, descending) = groupSortFor(store, storeKey, fallback);
    return PopupMenuButton<GroupSort>(
      tooltip: 'Sort: ${sort.label}${descending ? ', descending' : ''}',
      onSelected: (chosen) => runAudioAction(
        context,
        () => store.setSort(
          storeKey,
          chosen.name,
          chosen == sort ? !descending : chosen == GroupSort.tracks,
        ),
      ),
      itemBuilder: (_) => [
        for (final option in options)
          CheckedPopupMenuItem(
            value: option,
            checked: option == sort,
            child: Text(
              option == sort
                  ? '${option.label} (${descending ? 'descending' : 'ascending'})'
                  : option.label,
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              descending ? Icons.arrow_downward : Icons.arrow_upward,
              size: 18,
            ),
            const SizedBox(width: 4),
            Text(sort.label),
          ],
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.count, required this.button});

  final String count;
  final Widget button;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(count, style: Theme.of(context).textTheme.labelLarge),
        ),
        button,
      ],
    ),
  );
}

class ArtistList extends StatelessWidget {
  const ArtistList({super.key, required this.artists});

  final List<ArtistGroup> artists;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AudioScope.of(context).store,
    builder: (context, _) {
      final (sort, descending) = groupSortFor(
        AudioScope.of(context).store,
        'artists',
        GroupSort.name,
      );
      final sorted = sortGroups(
        artists,
        sort,
        descending,
        name: (artist) => artist.name,
        count: (artist) => artist.tracks.length,
        last: (artist) => artist.unknown,
      );
      return _artistList(context, sorted);
    },
  );

  Widget _artistList(BuildContext context, List<ArtistGroup> artists) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    final dockInset = bottomOverlayClearance(context);
    return CustomScrollView(
      key: const PageStorageKey('artists'),
      slivers: [
        SliverFloatingHeader(
          animationStyle: animate
              ? const AnimationStyle(duration: Duration(milliseconds: 200))
              : AnimationStyle.noAnimation,
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            child: _GroupHeader(
              count: countLabel(artists.length, 'artist'),
              button: const GroupSortButton(
                storeKey: 'artists',
                options: [GroupSort.name, GroupSort.tracks],
                fallback: GroupSort.name,
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: 24 + dockInset),
          sliver: SliverList.builder(
            itemCount: artists.length,
            itemBuilder: (context, index) {
              final artist = artists[index];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .primaryContainer,
                  child: Text(
                    artist.unknown
                        ? '?'
                        : artist.name.characters.first.toUpperCase(),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                title: Text(
                  artist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${countLabel(artist.tracks.length, 'track')} · ${countLabel(artist.albumCount, 'album')}',
                ),
                onTap: () => openArtist(context, artist.name),
              );
            },
          ),
        ),
      ],
    );
  }
}

// Genres ---------------------------------------------------------------------

class GenreList extends StatelessWidget {
  const GenreList({super.key, required this.genres});

  final List<GenreGroup> genres;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AudioScope.of(context).store,
    builder: (context, _) {
      final (sort, descending) = groupSortFor(
        AudioScope.of(context).store,
        'genres',
        GroupSort.name,
      );
      return _genreList(
        context,
        sortGroups(
          genres,
          sort,
          descending,
          name: (genre) => genre.name,
          count: (genre) => genre.tracks.length,
          last: (genre) => genre.unknown,
        ),
      );
    },
  );

  Widget _genreList(BuildContext context, List<GenreGroup> genres) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    final dockInset = bottomOverlayClearance(context);
    return CustomScrollView(
      key: const PageStorageKey('genres'),
      slivers: [
        SliverFloatingHeader(
          animationStyle: animate
              ? const AnimationStyle(duration: Duration(milliseconds: 200))
              : AnimationStyle.noAnimation,
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            child: _GroupHeader(
              count: countLabel(genres.length, 'genre'),
              button: const GroupSortButton(
                storeKey: 'genres',
                options: [GroupSort.name, GroupSort.tracks],
                fallback: GroupSort.name,
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.only(bottom: 24 + dockInset),
          sliver: SliverList.builder(
            itemCount: genres.length,
            itemBuilder: (context, index) {
              final genre = genres[index];
              return ListTile(
                leading: const Icon(Icons.category_outlined),
                title: Text(genre.name),
                subtitle: Text(countLabel(genre.tracks.length, 'track')),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => GenreScreen(name: genre.name),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class GenreScreen extends StatelessWidget {
  const GenreScreen({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) =>
      libraryBuilder(context, (context, library) {
        final genre = library.genres
            .where((genre) => genre.name.toLowerCase() == name.toLowerCase())
            .firstOrNull;
        return AudioPage(
          title: name,
          body: TrackListView(
            storageKey: 'genre:$name',
            sortKey: 'genre-detail',
            queueSourceLabel: name,
            tracks: genre?.tracks ?? const [],
            emptyMessage: 'No tracks have this genre any more.',
            onOpenAlbum: (track) => openAlbumOf(context, track),
            onOpenArtist: (track) => openArtistOf(context, track),
          ),
        );
      });
}

// Listening collections ------------------------------------------------------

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

class PlaylistsView extends StatelessWidget {
  const PlaylistsView({super.key});

  @override
  Widget build(BuildContext context) => libraryBuilder(context, (
    context,
    library,
  ) {
    final store = AudioScope.of(context).store;
    final dockInset = bottomOverlayClearance(context);
    return CustomScrollView(
      key: const PageStorageKey('playlists'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(bottom: 24 + dockInset),
          sliver: SliverList.list(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text(
                  'Listening collections',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final collection in ListeningCollection.values)
                ListTile(
                  leading: Icon(collection.icon),
                  title: Text(collection.label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openCollection(context, collection),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your playlists',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!Platform.isIOS)
                          TextButton.icon(
                            icon: const Icon(Icons.file_open_outlined),
                            label: const Text('Import'),
                            onPressed: () => importPlaylist(context),
                          ),
                        const GroupSortButton(
                          storeKey: 'playlists',
                          options: [
                            GroupSort.created,
                            GroupSort.name,
                            GroupSort.tracks,
                          ],
                          fallback: GroupSort.created,
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.add),
                          label: const Text('New playlist'),
                          onPressed: () async {
                            final name = await askForText(
                              context,
                              title: 'New playlist',
                              label: 'Playlist name',
                              action: 'Create',
                            );
                            if (name != null && context.mounted) {
                              await runAudioAction(
                                context,
                                () => store.createPlaylist(name),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (store.playlists.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Create a playlist, then add tracks from their menu or by selecting several.',
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final playlist in (() {
                final (sort, descending) = groupSortFor(
                  store,
                  'playlists',
                  GroupSort.created,
                );
                return sortGroups(
                  store.playlists,
                  sort,
                  descending,
                  name: (playlist) => playlist.name,
                  count: (playlist) => playlist.entries.length,
                );
              })())
                ListTile(
                  leading: const Icon(Icons.queue_music_outlined),
                  title: Text(playlist.name),
                  subtitle: Text(
                    playlist.description.isEmpty
                        ? countLabel(playlist.entries.length, 'track')
                        : '${countLabel(playlist.entries.length, 'track')} · ${playlist.description}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => PlaylistScreen(playlistId: playlist.id),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  });
}

/// Imports an M3U or M3U8 file chosen by the listener.
Future<void> importPlaylist(BuildContext context) async {
  final audio = AudioScope.of(context);
  final ({String name, String text, String? playlistPath})? file;
  try {
    file = await pickPlaylistTextFile();
  } on FormatException {
    if (context.mounted) {
      showAudioMessage(
        context,
        'PORTA couldn’t read this playlist file. M3U8 files must be UTF-8.',
      );
    }
    return;
  } on Exception {
    if (context.mounted) {
      showAudioMessage(
        context,
        'PORTA couldn’t read this playlist file. M3U8 files must be UTF-8.',
      );
    }
    return;
  }
  if (file == null || !context.mounted) return;
  final parsed = parseM3u(file.text, playlistPath: file.playlistPath);
  final files = [
    for (final reference in parsed.references.take(
      AudioStore.maxPlaylistEntries,
    ))
      audio.loadedLibrary?.track(reference)?.libraryFile ??
          LibraryFile(
            reference,
            FileDetails(
              name: reference.pathSegments.lastOrNull ?? 'Unnamed file',
            ),
          ),
  ];
  final dot = file.name.lastIndexOf('.');
  final name = dot > 0 ? file.name.substring(0, dot) : file.name;
  if (!context.mounted) return;
  final notes = <String>[
    if (parsed.skippedRemote > 0)
      '${countLabel(parsed.skippedRemote, 'web address', 'web addresses')} skipped; PORTA doesn’t fetch online entries.',
    if (parsed.skippedRelative > 0)
      '${countLabel(parsed.skippedRelative, 'relative entry', 'relative entries')} skipped without a folder path.',
  ];
  await runAudioAction(
    context,
    () async {
      var candidate = name;
      for (var attempt = 2; ; attempt++) {
        try {
          await audio.store.createPlaylist(candidate, files: files);
          return;
        } on AudioStoreLimit {
          if (attempt > 20 ||
              audio.store.playlists.length >= AudioStore.maxPlaylists) {
            rethrow;
          }
          candidate = '$name ($attempt)';
        }
      }
    },
    success: notes.isEmpty
        ? 'Playlist imported.'
        : 'Playlist imported. ${notes.join(' ')}',
  );
}

class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) => libraryBuilder(context, (
    context,
    library,
  ) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    final playlist = store.playlist(widget.playlistId);
    if (playlist == null) {
      return const AudioPage(
        title: 'Playlist',
        body: Center(child: Text('This playlist was deleted.')),
      );
    }
    final tracks = [
      for (final entry in playlist.entries) library.resolveFile(entry),
    ];
    // A reference is unavailable when the library has loaded without it.
    // Android content references are not in the index and stay available.
    bool unavailable(AudioTrack track) =>
        library.loaded &&
        track.reference.scheme == 'file' &&
        library.track(track.reference) == null &&
        !(library.source == AudioLibrarySource.musicFolders &&
            File.fromUri(track.reference).existsSync());
    final filtering = _query.trim().isNotEmpty;
    final shown = filtering ? library.search(_query, within: tracks) : tracks;
    final playable = [
      for (final track in tracks)
        if (!unavailable(track)) track,
    ];
    final colors = Theme.of(context).colorScheme;
    return AudioPage(
      title: playlist.name,
      actions: [_menu(context, audio, playlist, tracks)],
      body: StickyHeroScrollView(
        hero: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (playlist.description.isNotEmpty) Text(playlist.description),
              Text(
                [
                  countLabel(playlist.entries.length, 'track'),
                  if (knownDuration(tracks) case final total?)
                    totalLabel(total),
                ].join(' · '),
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        body: CustomScrollView(
          primary: true,
          slivers: [
            SliverFloatingHeader(
              child: Material(
                color: colors.surface,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(),
                            onPressed: playable.isEmpty
                                ? null
                                : () => audio.controller.playTracks(
                                    playable,
                                    sourceLabel: playlist.name,
                                  ),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Play'),
                          ),
                          OutlinedButton.icon(
                            onPressed: playable.isEmpty
                                ? null
                                : () => audio.controller.playTracks(
                                    playable,
                                    shuffle: true,
                                    sourceLabel: playlist.name,
                                  ),
                            icon: const Icon(Icons.shuffle),
                            label: const Text('Shuffle'),
                          ),
                          OutlinedButton.icon(
                            onPressed: playable.isEmpty
                                ? null
                                : () {
                                    unawaited(
                                      audio.controller.addToQueue(playable),
                                    );
                                    showAudioMessage(
                                      context,
                                      'Added to queue.',
                                    );
                                  },
                            icon: const Icon(Icons.queue_music),
                            label: const Text('Add to queue'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search in this playlist',
                        ),
                        onChanged: (value) => setState(() => _query = value),
                      ),
                      if (filtering)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Reordering is available when the search is empty.',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (tracks.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'This playlist is empty. Add tracks from their menu in Audio.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else if (filtering)
              SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (context, index) => TrackTile(
                  track: shown[index],
                  unavailable: unavailable(shown[index]),
                  onTap: () => audio.controller.playTracks(
                    shown,
                    start: index,
                    sourceLabel: playlist.name,
                  ),
                ),
              )
            else
              SliverReorderableList(
                itemCount: tracks.length,
                onReorderItem: (from, to) => runAudioAction(
                  context,
                  () => store.movePlaylistEntry(playlist.id, from, to),
                ),
                itemBuilder: (context, index) {
                  final track = tracks[index];
                  final missing = unavailable(track);
                  return Material(
                    key: ValueKey('${playlist.id}:$index:${track.reference}'),
                    type: MaterialType.transparency,
                    child: Row(
                      children: [
                        Expanded(
                          child: TrackTile(
                            track: track,
                            unavailable: missing,
                            onTap: missing
                                ? () => _missing(context, playlist, index)
                                : () => audio.controller.playTracks(
                                    playable,
                                    start: playable.indexOf(track),
                                    sourceLabel: playlist.name,
                                  ),
                            onMenu: () => showTrackActions(
                              context,
                              track,
                              extra: [
                                TrackAction(
                                  Icons.playlist_remove,
                                  'Remove from playlist',
                                  () => runAudioAction(
                                    context,
                                    () => store.removeFromPlaylist(
                                      playlist.id,
                                      index,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: index,
                          child: Semantics(
                            label: 'Reorder ${track.title}',
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  });

  Future<void> _missing(
    BuildContext context,
    Playlist playlist,
    int index,
  ) async {
    final remove = await confirmAudioAction(
      context,
      title: 'File unavailable',
      message: 'This file was moved, deleted, or is on storage that isn’t available. The playlist keeps the reference so it works again if the file returns.',
      confirm: 'Remove from playlist',
    );
    if (remove && context.mounted) {
      await runAudioAction(
        context,
        () =>
            AudioScope.of(context).store.removeFromPlaylist(playlist.id, index),
      );
    }
  }

  Widget _menu(
    BuildContext context,
    AudioServices audio,
    Playlist playlist,
    List<AudioTrack> tracks,
  ) {
    final store = audio.store;
    return PopupMenuButton<String>(
      tooltip: 'Playlist options',
      onSelected: (value) async {
        switch (value) {
          case 'rename':
            final name = await askForText(
              context,
              title: 'Rename playlist',
              label: 'Playlist name',
              action: 'Rename',
              initial: playlist.name,
            );
            if (name != null && context.mounted) {
              await runAudioAction(
                context,
                () => store.renamePlaylist(playlist.id, name),
              );
            }
          case 'describe':
            final text = await askForText(
              context,
              title: 'Playlist description',
              label: 'Description',
              action: 'Save',
              initial: playlist.description,
              maxLength: 500,
              maxLines: 4,
            );
            if (text != null && context.mounted) {
              await runAudioAction(
                context,
                () => store.describePlaylist(playlist.id, text),
              );
            }
          case 'export':
            await _export(context, playlist, tracks);
          case 'delete':
            final confirmed = await confirmAudioAction(
              context,
              title: 'Delete “${playlist.name}”?',
              message: 'Only the playlist is deleted. The audio files stay on your device.',
              confirm: 'Delete playlist',
            );
            if (confirmed && context.mounted) {
              final deleted = await runAudioAction(
                context,
                () => store.deletePlaylist(playlist.id),
              );
              if (deleted && context.mounted) Navigator.maybePop(context);
            }
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        const PopupMenuItem(value: 'describe', child: Text('Edit description')),
        if (!Platform.isIOS)
          const PopupMenuItem(value: 'export', child: Text('Export as M3U8')),
        const PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
      ],
    );
  }

  Future<void> _export(
    BuildContext context,
    Playlist playlist,
    List<AudioTrack> tracks,
  ) async {
    final safeName = playlist.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final (text, skipped) = formatM3u(tracks);
    try {
      final saved = await saveTextDocument(
        suggestedName: '$safeName.m3u8',
        extensions: const ['m3u8'],
        mimeType: 'application/vnd.apple.mpegurl',
        contents: text,
      );
      if (!saved || !context.mounted) return;
      showAudioMessage(
        context,
        skipped == 0
            ? 'Playlist exported.'
            : 'Playlist exported. ${countLabel(skipped, 'entry', 'entries')} without a local path left out.',
      );
    } on FileSystemException {
      if (context.mounted) {
        showAudioMessage(context, 'PORTA couldn’t write the playlist file.');
      }
    } on PlatformException {
      if (context.mounted) {
        showAudioMessage(context, 'PORTA couldn’t write the playlist file.');
      }
    }
  }
}
