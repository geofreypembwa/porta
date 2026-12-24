import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../../../shared/library_floating_header.dart';
import '../../../shared/sticky_hero_scroll_view.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_groups.dart';
import 'audio_common.dart';
import 'track_list_view.dart';
import 'collection_screens.dart';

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
    final header = Material(
      color: Theme.of(context).colorScheme.surface,
      child: _GroupHeader(
        count: countLabel(artists.length, 'artist'),
        button: const GroupSortButton(
          storeKey: 'artists',
          options: [GroupSort.name, GroupSort.tracks],
          fallback: GroupSort.name,
        ),
      ),
    );
    return CustomScrollView(
      key: const PageStorageKey('artists'),
      slivers: [
        if (inFloatingLibrary(context))
          LibraryTabTop(row: header)
        else
          SliverFloatingHeader(
            animationStyle: animate
                ? const AnimationStyle(duration: Duration(milliseconds: 200))
                : AnimationStyle.noAnimation,
            child: header,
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
    final header = Material(
      color: Theme.of(context).colorScheme.surface,
      child: _GroupHeader(
        count: countLabel(genres.length, 'genre'),
        button: const GroupSortButton(
          storeKey: 'genres',
          options: [GroupSort.name, GroupSort.tracks],
          fallback: GroupSort.name,
        ),
      ),
    );
    return CustomScrollView(
      key: const PageStorageKey('genres'),
      slivers: [
        if (inFloatingLibrary(context))
          LibraryTabTop(row: header)
        else
          SliverFloatingHeader(
            animationStyle: animate
                ? const AnimationStyle(duration: Duration(milliseconds: 200))
                : AnimationStyle.noAnimation,
            child: header,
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
