import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../continue/continue_actions.dart';
import '../../continue/continue_card.dart';
import '../../continue/continue_entries.dart';
import '../../../shared/dock_insets.dart';

import '../../audio/domain/m3u.dart' show formatVideoM3u, parseM3u;
import '../../files/file_details.dart';
import '../../files/system_file_picker.dart';
import '../../library/local_library.dart';
import '../data/video_library.dart';
import '../data/video_store.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'smart_lists.dart';
import 'video_common.dart';
import 'video_tools.dart';
import 'video_workspace.dart' show locateVideoFolder;
import 'video_list_view.dart';
import 'video_mini_player.dart';
import '../../../shared/messages.dart';

/// A page inside Video with the floating player at the bottom.
class VideoPage extends StatelessWidget {
  const VideoPage({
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
          constraints: const BoxConstraints(maxWidth: 1200),
          child: body,
        ),
      ),
    ),
    bottomNavigationBar: const VideoMiniPlayer(),
  );
}

/// Rebuilds when the library, stored data or Favorites change.
Widget videoLibraryBuilder(
  BuildContext context,
  Widget Function(BuildContext context, VideoLibrary library) builder,
) {
  final video = VideoScope.of(context);
  final library = video.loadedLibrary!;
  return ListenableBuilder(
    listenable: Listenable.merge([library, video.store, library.library]),
    builder: (context, _) => builder(context, library),
  );
}

/// A video for a stored reference, even when it is not in the library.
VideoItem videoFor(VideoLibrary library, Uri reference, {String? name}) =>
    library.item(reference) ??
    library.resolveFile(
      LibraryFile(
        reference,
        FileDetails(name: name ?? reference.pathSegments.lastOrNull ?? 'Video'),
      ),
    );

enum VideoCollection {
  continueWatching(
    'Continue watching',
    Icons.play_circle_outline,
    'Videos you stopped part-way through. Tap to continue where you left off.',
  ),
  recentlyAdded(
    'Recently added',
    Icons.new_releases_outlined,
    'In the order PORTA first found them, newest first.',
  ),
  recentlyWatched(
    'Recently watched',
    Icons.history,
    'Videos watched for at least 30 seconds, or half their length.',
  ),
  mostWatched(
    'Most watched',
    Icons.trending_up,
    'A view counts after 30 seconds of watching, or half the video if it is shorter.',
  ),
  favorites(
    'Favorites',
    Icons.star_outline_rounded,
    'Videos you marked as favorites in PORTA.',
  );

  const VideoCollection(this.label, this.icon, this.description);
  final String label;
  final IconData icon;
  final String description;
}

List<VideoItem> collectionItems(
  VideoCollection collection,
  VideoServices video,
  VideoLibrary library,
) {
  final store = video.store;
  switch (collection) {
    case VideoCollection.continueWatching:
      final entries = store.positions.entries.toList()
        ..sort((a, b) => b.value.savedAt.compareTo(a.value.savedAt));
      return [for (final entry in entries) videoFor(library, entry.key)];
    case VideoCollection.recentlyAdded:
      final items = [...library.items]
        ..sort(
          (a, b) => (store.record(b.reference)?.seen ?? DateTime(0)).compareTo(
            store.record(a.reference)?.seen ?? DateTime(0),
          ),
        );
      return items.take(200).toList();
    case VideoCollection.recentlyWatched:
      return [
        for (final entry in store.history) library.resolveFile(entry.file),
      ];
    case VideoCollection.mostWatched:
      final items =
          [
            for (final item in library.items)
              if ((store.record(item.reference)?.views ?? 0) > 0) item,
          ]..sort(
            (a, b) => store
                .record(b.reference)!
                .views
                .compareTo(store.record(a.reference)!.views),
          );
      return items.take(100).toList();
    case VideoCollection.favorites:
      return [
        for (final file in library.library.favorites)
          if (file.details.category == FileCategory.videos)
            library.resolveFile(file),
      ];
  }
}

void openVideoCollection(BuildContext context, VideoCollection collection) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VideoCollectionScreen(collection: collection),
      ),
    );

class VideoCollectionScreen extends StatelessWidget {
  const VideoCollectionScreen({super.key, required this.collection});

  final VideoCollection collection;

  @override
  Widget build(BuildContext context) => videoLibraryBuilder(context, (
    context,
    library,
  ) {
    final video = VideoScope.of(context);
    final store = video.store;
    final items = collectionItems(collection, video, library);
    final ordered = collection != VideoCollection.favorites;
    return VideoPage(
      title: collection.label,
      actions: [
        if (collection == VideoCollection.recentlyWatched)
          TextButton(
            onPressed: store.history.isEmpty
                ? null
                : () async {
                    if (await confirmVideoAction(
                          context,
                          title: 'Clear watch history?',
                          message: 'Recently watched is cleared. Videos, Favorites, playlists, bookmarks and PORTA’s Recent files are not changed.',
                          confirm: 'Clear',
                        ) &&
                        context.mounted) {
                      await runVideoAction(context, store.clearHistory);
                    }
                  },
            child: const Text('Clear'),
          ),
      ],
      body: VideoListView(
        listKey: 'collection:${collection.name}',
        items: items,
        resumeOnTap: collection == VideoCollection.continueWatching,
        defaultSort: ordered ? VideoSort.original : VideoSort.title,
        sorts: [if (ordered) VideoSort.original, ...VideoSort.values.skip(1)],
        emptyMessage: switch (collection) {
          VideoCollection.continueWatching =>
            store.settings.savePositions
                ? 'Videos you stop part-way through appear here.'
                : 'Saving playback positions is off. Turn it on in Video settings.',
          VideoCollection.recentlyAdded => 'No videos found yet.',
          VideoCollection.recentlyWatched =>
            store.settings.recordHistory
                ? 'Nothing watched yet.'
                : 'Watch history is off. Turn it on in Video settings.',
          VideoCollection.mostWatched =>
            'View counts appear after you watch a few videos.',
          VideoCollection.favorites =>
            'No video favorites yet. Use a video’s menu to add one.',
        },
        header: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Text(
            collection.description,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        menuActions: collection == VideoCollection.recentlyWatched
            ? (item, _) => [
                VideoMenuAction(
                  Icons.history_toggle_off,
                  'Remove from Recently watched',
                  () => runVideoAction(
                    context,
                    () => store.removeHistory(item.reference),
                  ),
                ),
              ]
            : null,
      ),
    );
  });
}

/// Videos' own Continue row. Hidden when nothing is in progress.
class ContinueWatchingStrip extends StatelessWidget {
  const ContinueWatchingStrip({super.key, this.only});

  /// Shows only these, such as films on the Movies tab.
  final bool Function(VideoItem item)? only;

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary;
    if (library == null) return const SizedBox.shrink();
    VideoItem itemFor(LibraryFile file) => videoFor(library, file.reference);
    return ListenableBuilder(
      listenable: video.store,
      builder: (context, _) => !video.store.settings.continueRow
          ? const SizedBox.shrink()
          : ContinueSection(
              kind: ContinueKind.watching,
              only: only == null ? null : (entry) => only!(itemFor(entry.file)),
              actions: ContinueActions(
                source: ContinueSource(video: video),
                open: (file) => playVideos(context, [itemFor(file)]),
                locate: (file) {
                  if (itemFor(file).folder case final folder?) {
                    locateVideoFolder(context, folder);
                  }
                },
              ),
            ),
    );
  }
}

class VideoCollectionsView extends StatelessWidget {
  const VideoCollectionsView({super.key});

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    return ListView(
      key: const PageStorageKey('video-collections'),
      padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
      children: [
        for (final collection in VideoCollection.values)
          ListTile(
            leading: Icon(collection.icon),
            title: Text(collection.label),
            subtitle: Text(
              plural(
                collectionItems(collection, video, library).length,
                'video',
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openVideoCollection(context, collection),
          ),
        for (final playlist in video.store.playlists)
          if (playlist.pinned) _PlaylistTile(playlist: playlist),
        for (final list in video.store.smartLists)
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: Text(list.name),
            subtitle: Text(
              plural(
                smartListItems(list, video.store, library).length,
                'video',
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => SmartListScreen(id: list.id)),
            ),
          ),
        ...videoToolTiles(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              icon: const Icon(Icons.add),
              label: const Text('New smart list'),
              onPressed: () async {
                final list = await editSmartList(context);
                if (list != null && context.mounted) {
                  await runVideoAction(
                    context,
                    () => video.store.saveSmartList(list),
                  );
                }
              },
            ),
          ),
        ),
      ],
    );
  }
}

// Playlists ----------------------------------------------------------------------

class VideoPlaylistsView extends StatelessWidget {
  const VideoPlaylistsView({super.key});

  @override
  Widget build(BuildContext context) {
    final store = VideoScope.of(context).store;
    return ListView(
      key: const PageStorageKey('video-playlists'),
      padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Wrap(
            spacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.add),
                label: const Text('New playlist'),
                onPressed: () async {
                  final name = await askVideoText(
                    context,
                    title: 'New playlist',
                    label: 'Playlist name',
                    action: 'Create',
                  );
                  if (name != null && context.mounted) {
                    await runVideoAction(
                      context,
                      () => store.createPlaylist(name),
                    );
                  }
                },
              ),
              if (!Platform.isIOS)
                OutlinedButton.icon(
                  icon: const Icon(Icons.file_open_outlined),
                  label: const Text('Import M3U'),
                  onPressed: () => importVideoPlaylist(context),
                ),
            ],
          ),
        ),
        if (store.playlists.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Create a playlist, then add videos from their menu or by selecting several.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final playlist in store.playlists)
          _PlaylistTile(playlist: playlist),
      ],
    );
  }
}

/// A playlist in a list, with its first video's picture for a cover.
class _PlaylistTile extends StatelessWidget {
  const _PlaylistTile({required this.playlist});

  final VideoPlaylist playlist;

  @override
  Widget build(BuildContext context) {
    final library = VideoScope.of(context).loadedLibrary;
    final entries = VideoScope.of(context).store.shownEntries(playlist);
    final first = entries.firstOrNull;
    return ListTile(
      leading: first == null || library == null
          ? const Icon(Icons.video_library_outlined)
          : VideoThumbnail(
              item: videoFor(library, first.reference),
              width: 72,
              showDuration: false,
            ),
      title: Text(playlist.name),
      subtitle: Text(
        [
          plural(entries.length, 'video'),
          if (playlist.description.isNotEmpty) playlist.description,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => VideoPlaylistScreen(playlistId: playlist.id),
        ),
      ),
    );
  }
}

/// Imports a local M3U or M3U8 file. Remote entries are skipped, never fetched.
Future<void> importVideoPlaylist(BuildContext context) async {
  final video = VideoScope.of(context);
  final ({String name, String text, String? playlistPath})? file;
  try {
    file = await pickPlaylistTextFile();
  } on Exception {
    if (context.mounted) {
      showMessage(
        context,
        'PORTA couldn’t read this playlist. M3U8 files must be UTF-8.',
      );
    }
    return;
  }
  if (file == null || !context.mounted) return;
  final parsed = parseM3u(file.text, playlistPath: file.playlistPath);
  final library = video.loadedLibrary;
  final files = [
    for (final reference in parsed.references.take(
      VideoStore.maxPlaylistEntries,
    ))
      library?.item(reference)?.libraryFile ??
          LibraryFile(
            reference,
            FileDetails(name: reference.pathSegments.lastOrNull ?? 'Video'),
          ),
  ];
  final dot = file.name.lastIndexOf('.');
  final name = dot > 0 ? file.name.substring(0, dot) : file.name;
  if (!context.mounted) return;
  final notes = <String>[
    if (parsed.skippedRemote > 0)
      '${plural(parsed.skippedRemote, 'web address', 'web addresses')} skipped; PORTA doesn’t fetch online entries.',
    if (parsed.skippedRelative > 0)
      '${plural(parsed.skippedRelative, 'relative entry', 'relative entries')} skipped without a folder path.',
  ];
  await runVideoAction(
    context,
    () async {
      var candidate = name;
      for (var attempt = 2; ; attempt++) {
        try {
          await video.store.createPlaylist(candidate, files: files);
          return;
        } on VideoStoreLimit {
          if (attempt > 20) rethrow;
          candidate = '$name ($attempt)';
        }
      }
    },
    success: notes.isEmpty
        ? 'Playlist imported.'
        : 'Playlist imported. ${notes.join(' ')}',
  );
}

class VideoPlaylistScreen extends StatefulWidget {
  const VideoPlaylistScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  State<VideoPlaylistScreen> createState() => _VideoPlaylistScreenState();
}

class _VideoPlaylistScreenState extends State<VideoPlaylistScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) =>
      videoLibraryBuilder(context, (context, library) {
        final video = VideoScope.of(context);
        final store = video.store;
        final playlist = store.playlist(widget.playlistId);
        if (playlist == null) {
          return const VideoPage(
            title: 'Playlist',
            body: ListNotice('This playlist was deleted.'),
          );
        }
        // Where each shown entry sits in the playlist: the ones in the bin or
        // Haven are left out of the screen, not out of the list.
        final places = [
          for (var i = 0; i < playlist.entries.length; i++)
            if (!store.isAway(playlist.entries[i].reference)) i,
        ];
        final items = [
          for (final i in places) library.resolveFile(playlist.entries[i]),
        ];
        // A file reference is unavailable when the loaded library does not have
        // it. Android picker references are not indexed and stay available.
        bool unavailable(VideoItem item) =>
            library.loaded &&
            item.reference.scheme == 'file' &&
            library.item(item.reference) == null &&
            !(library.source == VideoLibrarySource.videoFolders &&
                File.fromUri(item.reference).existsSync());
        final playable = [
          for (final item in items)
            if (!unavailable(item)) item,
        ];
        final filtering = _query.trim().isNotEmpty;
        final colors = Theme.of(context).colorScheme;
        final header = Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (playlist.description.isNotEmpty) Text(playlist.description),
              Text(
                plural(items.length, 'video'),
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: playable.isEmpty
                        ? null
                        : () => playVideos(context, playable, continuous: true),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Play'),
                  ),
                  OutlinedButton.icon(
                    onPressed: playable.isEmpty
                        ? null
                        : () => playVideos(
                            context,
                            playable,
                            continuous: true,
                            shuffle: true,
                          ),
                    icon: const Icon(Icons.shuffle),
                    label: const Text('Shuffle'),
                  ),
                  OutlinedButton.icon(
                    onPressed: playable.isEmpty
                        ? null
                        : () {
                            unawaited(video.playback.addToQueue(playable));
                            showMessage(context, 'Added to queue.');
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
        );
        final shown = filtering ? library.search(_query, within: items) : items;
        return VideoPage(
          title: playlist.name,
          actions: [_menu(context, video, playlist, items)],
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: header),
              if (items.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'This playlist is empty. Add videos from their menu in Videos.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else
                SliverReorderableList(
                  itemCount: shown.length,
                  onReorderItem: (from, to) {
                    if (filtering) return;
                    unawaited(
                      runVideoAction(
                        context,
                        () => store.movePlaylistEntry(
                          playlist.id,
                          places[from],
                          places[to],
                        ),
                      ),
                    );
                  },
                  itemBuilder: (context, index) {
                    final item = shown[index];
                    final position = filtering ? items.indexOf(item) : index;
                    final missing = unavailable(item);
                    return Material(
                      key: ValueKey('${playlist.id}:$index:${item.reference}'),
                      type: MaterialType.transparency,
                      child: ListTile(
                        leading: VideoThumbnail(item: item, width: 104),
                        title: Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: missing
                              ? TextStyle(color: colors.onSurfaceVariant)
                              : null,
                        ),
                        subtitle: Text(
                          missing ? 'Unavailable' : videoTime(item.duration),
                        ),
                        onTap: missing
                            ? () => _missing(
                                context,
                                video,
                                playlist,
                                places[position],
                              )
                            : () => playVideos(
                                context,
                                playable,
                                start: playable.indexOf(item),
                                continuous: true,
                              ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'More options for ${item.title}',
                              icon: const Icon(Icons.more_vert),
                              onPressed: () => showVideoActions(
                                context,
                                item,
                                extra: [
                                  VideoMenuAction(
                                    Icons.playlist_remove,
                                    'Remove from playlist',
                                    () => runVideoAction(
                                      context,
                                      () => store.removeFromPlaylist(
                                        playlist.id,
                                        places[position],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!filtering)
                              ReorderableDragStartListener(
                                index: index,
                                child: Semantics(
                                  label: 'Reorder ${item.title}',
                                  child: const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: Icon(Icons.drag_handle),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        );
      });

  Future<void> _missing(
    BuildContext context,
    VideoServices video,
    VideoPlaylist playlist,
    int index,
  ) async {
    final choice = await showVideoSheet<String>(
      context,
      title: 'This video is no longer available',
      children: (sheet) => [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            'It may have been moved or deleted, or it is on storage that isn’t connected. The playlist keeps it so it works again if the file returns.',
          ),
        ),
        ListTile(
          leading: const Icon(Icons.refresh),
          title: const Text('Retry'),
          subtitle: const Text('Refresh the library and check again.'),
          onTap: () => Navigator.pop(sheet, 'retry'),
        ),
        ListTile(
          leading: const Icon(Icons.playlist_remove),
          title: const Text('Remove from playlist'),
          onTap: () => Navigator.pop(sheet, 'remove'),
        ),
      ],
    );
    if (!context.mounted) return;
    if (choice == 'retry') {
      await video.loadedLibrary?.reload();
    } else if (choice == 'remove') {
      await runVideoAction(
        context,
        () => video.store.removeFromPlaylist(playlist.id, index),
      );
    }
  }

  Widget _menu(
    BuildContext context,
    VideoServices video,
    VideoPlaylist playlist,
    List<VideoItem> items,
  ) {
    final store = video.store;
    return PopupMenuButton<String>(
      tooltip: 'Playlist options',
      onSelected: (value) async {
        switch (value) {
          case 'rename':
            final name = await askVideoText(
              context,
              title: 'Rename playlist',
              label: 'Playlist name',
              action: 'Rename',
              initial: playlist.name,
            );
            if (name != null && context.mounted) {
              await runVideoAction(
                context,
                () => store.renamePlaylist(playlist.id, name),
              );
            }
          case 'describe':
            final text = await askVideoText(
              context,
              title: 'Playlist description',
              label: 'Description',
              action: 'Save',
              initial: playlist.description,
              maxLength: 500,
              maxLines: 4,
            );
            if (text != null && context.mounted) {
              await runVideoAction(
                context,
                () => store.describePlaylist(playlist.id, text),
              );
            }
          case 'pin':
            await runVideoAction(
              context,
              () => store.pinPlaylist(playlist.id, !playlist.pinned),
            );
          case 'export':
            await _export(context, playlist, items);
          case 'delete':
            if (await confirmVideoAction(
                  context,
                  title: 'Delete “${playlist.name}”?',
                  message: 'Only the playlist is deleted. The videos stay on your device.',
                  confirm: 'Delete playlist',
                ) &&
                context.mounted) {
              final deleted = await runVideoAction(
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
        PopupMenuItem(
          value: 'pin',
          child: Text(
            playlist.pinned ? 'Remove from Collections' : 'Show in Collections',
          ),
        ),
        if (!Platform.isIOS)
          const PopupMenuItem(value: 'export', child: Text('Export as M3U8')),
        const PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
      ],
    );
  }

  Future<void> _export(
    BuildContext context,
    VideoPlaylist playlist,
    List<VideoItem> items,
  ) async {
    final safe = playlist.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final (text, skipped) = formatVideoM3u(items);
    try {
      final saved = await saveTextDocument(
        suggestedName: '$safe.m3u8',
        extensions: const ['m3u8'],
        mimeType: 'application/vnd.apple.mpegurl',
        contents: text,
      );
      if (!saved || !context.mounted) return;
      showMessage(
        context,
        skipped == 0
            ? 'Playlist exported.'
            : 'Playlist exported. ${plural(skipped, 'entry', 'entries')} without a local path left out.',
      );
    } on FileSystemException {
      if (context.mounted) {
        showMessage(context, 'PORTA couldn’t write the playlist file.');
      }
    } on PlatformException {
      if (context.mounted) {
        showMessage(context, 'PORTA couldn’t write the playlist file.');
      }
    }
  }
}
