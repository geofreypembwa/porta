import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/sort_sheet.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/library_floating_header.dart';
import '../../../shared/sticky_hero_scroll_view.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_groups.dart';
import 'album_cover_actions.dart';
import 'audio_common.dart';
import 'track_list_view.dart';
import 'collection_screens.dart';
import '../../../shared/messages.dart';
import '../../online/online_services.dart';
import 'album_lyrics_screen.dart';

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
                  albumKey: album.key,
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

enum AlbumSort implements SortChoice {
  name('Name'),
  artist('Artist'),
  year('Release year'),
  added('Date added'),
  tracks('Number of tracks');

  const AlbumSort(this.label);

  @override
  final String label;

  @override
  SortWords get words => switch (this) {
    name || artist => SortWords.text,
    year || added => SortWords.date,
    tracks => SortWords.count,
  };
}

/// The saved order of the Albums tab. What is kept is whether it was turned
/// around from its usual direction, so a choice saved before it could be turned
/// still means the same.
(AlbumSort, bool descending) savedAlbumOrder(AudioStore store) {
  final saved = store.sortFor('albums');
  final sort = AlbumSort.values.asNameMap()[saved?.$1] ?? AlbumSort.name;
  return (sort, sort.words.bigEndFirst != (saved?.$2 ?? false));
}

Future<void> saveAlbumOrder(
  AudioStore store,
  AlbumSort sort,
  bool descending,
) => store.setSort('albums', sort.name, descending != sort.words.bigEndFirst);

/// Sorts [albums]. Ties fall back to the title, and Unknown album stays last.
List<AlbumGroup> sortAlbums(
  List<AlbumGroup> albums,
  AlbumSort sort,
  AudioStore store, {
  required bool descending,
}) {
  DateTime? added(AlbumGroup album) => album.tracks
      .map((track) => store.entry(track.reference)?.seen)
      .whereType<DateTime>()
      .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
  int titles(AlbumGroup a, AlbumGroup b) => compareText(a.title, b.title);
  return [...albums]..sort((a, b) {
    if (a.unknown != b.unknown) return a.unknown ? 1 : -1;
    final sign = descending ? -1 : 1;
    final result = switch (sort) {
      AlbumSort.name => sign * titles(a, b),
      AlbumSort.artist => sign * compareText(a.artist, b.artist),
      AlbumSort.year => compareKnown<num>(
        a.year,
        b.year,
        descending: descending,
      ),
      AlbumSort.added => compareKnown(
        added(a),
        added(b),
        descending: descending,
      ),
      AlbumSort.tracks => sign * a.tracks.length.compareTo(b.tracks.length),
    };
    return result != 0 ? result : titles(a, b);
  });
}

class AlbumGrid extends StatelessWidget {
  const AlbumGrid({
    super.key,
    required this.albums,
    this.storageKey,
    this.header,
  });

  final List<AlbumGroup> albums;
  final String? storageKey;

  /// The count and sort row. In the Library it floats with the tabs; on its
  /// own screen it comes back on scrolling the other way.
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final dockInset = bottomOverlayClearance(context);
    final animate = !MediaQuery.disableAnimationsOf(context);
    return CustomScrollView(
      key: storageKey == null ? null : PageStorageKey(storageKey),
      slivers: [
        if (inFloatingLibrary(context))
          LibraryTabTop(row: header)
        else if (header case final header?)
          SliverFloatingHeader(
            animationStyle: animate
                ? const AnimationStyle(duration: Duration(milliseconds: 200))
                : AnimationStyle.noAnimation,
            child: header,
          ),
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
  Widget build(BuildContext context) =>
      libraryBuilder(context, (context, library) {
        final album = library.albums
            .where((album) => album.key == albumKey)
            .firstOrNull;
        if (album == null) {
          return const AudioPage(
            title: 'Album',
            body: ListNotice('This album is no longer in your library.'),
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
                showMessage(context, 'Added to queue.');
              },
            ),
            IconButton(
              tooltip: 'Add album to playlist',
              icon: const Icon(Icons.playlist_add),
              onPressed: () => addToPlaylist(context, album.tracks),
            ),
            PopupMenuButton<String>(
              tooltip: 'More options',
              onSelected: (value) {
                switch (value) {
                  case 'choose':
                    chooseAlbumCover(context, album.key);
                  case 'reset':
                    resetAlbumCover(context, album.key);
                  case 'lyrics':
                    openBatchLyrics(
                      context,
                      title: album.title,
                      tracks: album.tracks,
                    );
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'choose',
                  child: Text('Choose cover image'),
                ),
                if (AudioScope.of(context).store.hasAlbumCover(album.key))
                  const PopupMenuItem(
                    value: 'reset',
                    child: Text('Use cover from audio files'),
                  ),
                if (OnlineScope.read(context) != null)
                  const PopupMenuItem(
                    value: 'lyrics',
                    child: Text('Find lyrics for all songs'),
                  ),
              ],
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
                  AudioArtwork(
                    albumKey: album.key,
                    track: album.artworkTrack,
                    size: 180,
                    radius: 18,
                  ),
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
