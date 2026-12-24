import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/brisk_library.dart';
import '../../../shared/dock_insets.dart';
import '../../bin/delete_files.dart';
import '../../files/file_operations.dart';
import '../../haven/haven_scope.dart';
import '../../haven/move_to_haven.dart';
import '../data/video_store.dart';
import '../domain/clips.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_common.dart';
import 'video_player_screen.dart';
import 'video_sheets.dart' show showVideoInfo;
import 'video_tint.dart';
import '../../../shared/messages.dart';
import '../../../shared/file_labels.dart';

enum VideoSort {
  original('Default order'),
  title('Title'),
  filename('Filename'),
  duration('Duration'),
  size('File size'),
  added('Date added'),
  modified('Date modified'),
  resolution('Resolution'),
  format('File format'),
  lastWatched('Last watched'),
  views('Views'),
  progress('Progress');

  const VideoSort(this.label);
  final String label;
}

/// Sorts [items]. Missing values sort last in either direction, and ties
/// fall back to the title and then the reference, so order is stable.
List<VideoItem> sortVideos(
  List<VideoItem> items,
  VideoSort sort, {
  bool descending = false,
  required VideoStore store,
}) {
  if (sort == VideoSort.original) {
    return descending ? items.reversed.toList() : [...items];
  }
  int nullable<T extends Comparable<Object>>(T? a, T? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return descending ? b.compareTo(a) : a.compareTo(b);
  }

  int text(String a, String b) {
    final result = a.toLowerCase().compareTo(b.toLowerCase());
    return descending ? -result : result;
  }

  int? pixels(VideoItem item) {
    final width = item.info.displayWidth;
    final height = item.info.displayHeight;
    return width == null || height == null ? null : width * height;
  }

  final Comparator<VideoItem> compare = switch (sort) {
    VideoSort.original => (a, b) => 0,
    VideoSort.title => (a, b) => text(a.title, b.title),
    VideoSort.filename => (a, b) => text(a.filename, b.filename),
    VideoSort.duration => (a, b) => nullable(a.duration, b.duration),
    VideoSort.size => (a, b) => nullable(
      a.details.byteLength,
      b.details.byteLength,
    ),
    VideoSort.added => (a, b) => nullable(
      store.record(a.reference)?.seen,
      store.record(b.reference)?.seen,
    ),
    VideoSort.modified => (a, b) => nullable(a.modified, b.modified),
    VideoSort.resolution => (a, b) => nullable(pixels(a), pixels(b)),
    VideoSort.format => (a, b) => nullable(a.format, b.format),
    VideoSort.lastWatched => (a, b) => nullable(
      store.record(a.reference)?.lastWatched,
      store.record(b.reference)?.lastWatched,
    ),
    VideoSort.views => (a, b) => nullable(
      store.record(a.reference)?.views,
      store.record(b.reference)?.views,
    ),
    VideoSort.progress => (a, b) => nullable(
      store.position(a.reference)?.progress,
      store.position(b.reference)?.progress,
    ),
  };
  return [...items]..sort((a, b) {
    final result = compare(a, b);
    if (result != 0) return result;
    final title = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return title != 0
        ? title
        : a.reference.toString().compareTo(b.reference.toString());
  });
}

class VideoFilter {
  const VideoFilter({
    this.formats = const {},
    this.favorites = false,
    this.watch,
    this.orientation,
    this.length,
  });

  final Set<String> formats;
  final bool favorites;
  final WatchState? watch;

  /// True for portrait, false for landscape, null for any.
  final bool? orientation;

  /// 'short' (under 5 minutes), 'long' (over 30 minutes), or null.
  final String? length;

  bool get active =>
      formats.isNotEmpty ||
      favorites ||
      watch != null ||
      orientation != null ||
      length != null;

  bool accepts(VideoItem item, VideoServices video) {
    if (formats.isNotEmpty && !formats.contains(item.format)) return false;
    if (favorites && !isVideoFavorite(video, item)) return false;
    if (watch != null && video.store.watchState(item.reference) != watch) {
      return false;
    }
    if (orientation != null && item.portrait != orientation) return false;
    final duration = item.duration;
    if (length == 'short' &&
        (duration == null || duration >= const Duration(minutes: 5))) {
      return false;
    }
    if (length == 'long' &&
        (duration == null || duration <= const Duration(minutes: 30))) {
      return false;
    }
    return true;
  }
}

class VideoBatchAction {
  const VideoBatchAction(this.icon, this.label, this.onSelected);

  final IconData icon;
  final String label;
  final Future<void> Function(List<VideoItem> items) onSelected;
}

class VideoMenuAction {
  const VideoMenuAction(this.icon, this.label, this.onSelected);

  final IconData icon;
  final String label;
  final VoidCallback onSelected;
}

/// Starts [items] at [index] and opens the player.
Future<void> playVideos(
  BuildContext context,
  List<VideoItem> items, {
  int? start,
  bool continuous = false,
  bool shuffle = false,
  Duration? startAt,
}) async {
  final playback = VideoScope.of(context).playback;
  unawaited(
    playback.playItems(
      items,
      start: start,
      continuous: continuous,
      shuffle: shuffle,
      startAt: startAt,
    ),
  );
  await openVideoPlayer(context);
}

/// Asks how to delete [items]: to PORTA's bin, with an Undo, or for good.
/// Returns whether they are gone.
Future<bool> deleteVideos(BuildContext context, List<VideoItem> items) {
  final video = VideoScope.of(context);
  return confirmAndDelete(
    context,
    bin: video.bin,
    library: video.localLibrary,
    files: [
      for (final item in items)
        FileToDelete(
          item.reference,
          label: item.title,
          bytes: item.details.byteLength,
        ),
    ],
    noun: 'video',
    onChanged: () => unawaited(video.loadedLibrary?.reload()),
  );
}

/// Asks, then moves [items] into Haven. Returns whether any moved.
Future<bool> moveVideosToHaven(
  BuildContext context,
  List<VideoItem> items,
) async {
  final haven = HavenScope.read(context);
  if (haven == null) return false;
  final video = VideoScope.of(context);
  return moveToHaven(
    context,
    haven: haven,
    files: [for (final item in items) item.libraryFile],
    library: video.localLibrary,
    onChanged: () => unawaited(video.loadedLibrary?.reload()),
  );
}

/// The shared overflow menu for a video.
Future<void> showVideoActions(
  BuildContext context,
  VideoItem item, {
  List<VideoMenuAction> extra = const [],
}) {
  final video = VideoScope.of(context);
  final store = video.store;
  final favorite = isVideoFavorite(video, item);
  final saved = store.position(item.reference);
  final watched = store.watchState(item.reference) == WatchState.watched;
  final clip = clipsAmong(
    [item],
    chosen: (reference) => store.record(reference)?.clip,
    camera: store.settings.cameraClips,
  ).isNotEmpty;
  return showVideoSheet<void>(
    context,
    title: item.title,
    children: (sheet) {
      void act(VoidCallback action) {
        Navigator.pop(sheet);
        action();
      }

      return [
        if (saved != null)
          ListTile(
            leading: const Icon(Icons.play_circle_outline),
            title: Text('Resume from ${videoTime(saved.position)}'),
            onTap: () =>
                act(() => playVideos(context, [item], startAt: saved.position)),
          ),
        ListTile(
          leading: const Icon(Icons.replay),
          title: Text(saved == null ? 'Play' : 'Start over'),
          onTap: () => act(() async {
            if (saved != null) await store.clearPosition(item.reference);
            if (context.mounted) await playVideos(context, [item]);
          }),
        ),
        ListTile(
          leading: const Icon(Icons.queue_play_next),
          title: const Text('Play next'),
          onTap: () => act(() {
            unawaited(video.playback.playNext([item]));
            showMessage(context, 'Playing next.');
          }),
        ),
        ListTile(
          leading: const Icon(Icons.add_to_queue),
          title: const Text('Add to queue'),
          onTap: () => act(() {
            unawaited(video.playback.addToQueue([item]));
            showMessage(context, 'Added to queue.');
          }),
        ),
        if (isLibraryVideo(item)) ...[
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('Add to playlist'),
            onTap: () => act(() => addVideosToPlaylist(context, [item])),
          ),
          ListTile(
            leading: Icon(
              favorite ? Icons.star_rounded : Icons.star_outline_rounded,
            ),
            title: Text(
              favorite ? 'Remove from Favorites' : 'Add to Favorites',
            ),
            onTap: () => act(
              () => setVideoFavorite(context, [item], favorite: !favorite),
            ),
          ),
          ListTile(
            leading: Icon(watched ? Icons.remove_done : Icons.done_all),
            title: Text(watched ? 'Mark as unwatched' : 'Mark as watched'),
            onTap: () => act(
              () => runVideoAction(
                context,
                () => store.setWatched([item.reference], !watched),
              ),
            ),
          ),
          if (saved != null)
            ListTile(
              leading: const Icon(Icons.history_toggle_off),
              title: const Text('Remove from Continue watching'),
              subtitle: const Text('The video stays on your device.'),
              onTap: () => act(
                () => runVideoAction(
                  context,
                  () => store.clearPosition(item.reference),
                ),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.swipe_vertical_outlined),
            title: Text(clip ? 'Not a clip' : 'Show in Clips'),
            onTap: () => act(() => store.setClip(item.reference, !clip)),
          ),
          ListTile(
            leading: const Icon(Icons.drive_file_rename_outline),
            title: const Text('Edit display title'),
            subtitle: const Text(
              'Shown in PORTA only. The file is not renamed.',
            ),
            onTap: () => act(() async {
              final title = await askVideoText(
                context,
                title: 'Display title',
                label: 'Title (empty restores the original)',
                action: 'Save',
                initial: item.customTitle ?? '',
                maxLength: 200,
              );
              if (title != null) {
                video.loadedLibrary?.rename(item.reference, title);
              }
            }),
          ),
        ],
        for (final action in extra)
          ListTile(
            leading: Icon(action.icon),
            title: Text(action.label),
            onTap: () => act(action.onSelected),
          ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('Video information'),
          onTap: () => act(() => showVideoInfo(context, item)),
        ),
        if (HavenScope.read(context) != null &&
            FileOperations.canModify(item.reference))
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Move to Haven'),
            onTap: () =>
                act(() => unawaited(moveVideosToHaven(context, [item]))),
          ),
        if (FileOperations.canModify(item.reference))
          ListTile(
            leading: Icon(
              Icons.delete_outline,
              color: Theme.of(context).colorScheme.error,
            ),
            title: const Text('Delete…'),
            subtitle: const Text('Move to the bin, or delete for good.'),
            onTap: () => act(() => unawaited(deleteVideos(context, [item]))),
          ),
      ];
    },
  );
}

/// A lazily built list or grid of videos with Play all, Shuffle, sorting,
/// filtering and multi-selection. Sort order and view mode are saved per list.
class VideoListView extends StatefulWidget {
  const VideoListView({
    super.key,
    required this.items,
    required this.listKey,
    this.header,
    this.emptyMessage = 'No videos here yet.',
    this.sorts = const [
      VideoSort.title,
      VideoSort.filename,
      VideoSort.added,
      VideoSort.modified,
      VideoSort.duration,
      VideoSort.size,
      VideoSort.resolution,
      VideoSort.format,
      VideoSort.lastWatched,
      VideoSort.views,
      VideoSort.progress,
    ],
    this.defaultSort = VideoSort.title,
    this.defaultDescending = false,
    this.filenames = false,
    this.continuous = false,
    this.resumeOnTap = false,
    this.menuActions,
    this.batchActions = const [],
    this.trailing,
  });

  final List<VideoItem> items;

  /// Names this list for its saved sort, view mode and scroll position.
  final String listKey;
  final Widget? header;
  final String emptyMessage;
  final List<VideoSort> sorts;
  final VideoSort defaultSort;
  final bool defaultDescending;

  /// Show original filenames, as Explore does.
  final bool filenames;

  /// Play the following videos after the chosen one, as playlists do.
  final bool continuous;

  /// Tapping continues from the saved position, as Continue watching does.
  final bool resumeOnTap;
  final List<VideoMenuAction> Function(VideoItem item, int index)? menuActions;
  final List<VideoBatchAction> batchActions;
  final Widget? trailing;

  @override
  State<VideoListView> createState() => _VideoListViewState();
}

class _VideoListViewState extends State<VideoListView> {
  VideoFilter _filter = const VideoFilter();
  final _selected = <Uri>{};
  bool _selecting = false;
  ScrollController? _scroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scroll == null) {
      final memory = VideoScope.of(context).scrollOffsets;
      final scroll = _scroll = ScrollController(
        initialScrollOffset: memory[widget.listKey] ?? 0,
      );
      scroll.addListener(() {
        if (scroll.hasClients) memory[widget.listKey] = scroll.offset;
      });
    }
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  (VideoSort, bool) _sort(VideoStore store) {
    final saved = store.sortFor(widget.listKey);
    final sort = VideoSort.values.asNameMap()[saved?.$1];
    if (sort == null ||
        !(widget.sorts.contains(sort) || sort == VideoSort.original)) {
      return (widget.defaultSort, widget.defaultDescending);
    }
    return (sort, saved!.$2);
  }

  void _end() => setState(() {
    _selected.clear();
    _selecting = false;
  });

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final store = video.store;
    final (sort, descending) = _sort(store);
    final grid = store.gridFor(widget.listKey) ?? false;
    final filtered = _filter.active
        ? widget.items.where((item) => _filter.accepts(item, video)).toList()
        : widget.items;
    final visible = sortVideos(
      filtered,
      sort,
      descending: descending,
      store: store,
    );
    // Selections of videos that disappeared after a refresh are dropped.
    _selected.removeWhere(
      (reference) => !visible.any((item) => item.reference == reference),
    );
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selecting) _end();
      },
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          if (widget.header case final header?)
            SliverToBoxAdapter(child: header),
          SliverToBoxAdapter(
            child: _selecting
                ? _selectionBar(context, video, visible)
                : _actions(context, video, visible, sort, descending, grid),
          ),
          if (visible.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  children: [
                    Text(
                      _filter.active
                          ? 'No videos match these filters.'
                          : widget.emptyMessage,
                      textAlign: TextAlign.center,
                    ),
                    if (_filter.active)
                      TextButton(
                        onPressed: () =>
                            setState(() => _filter = const VideoFilter()),
                        child: const Text('Clear filters'),
                      ),
                  ],
                ),
              ),
            )
          else if (grid)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 260,
                  mainAxisExtent: 200,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 4,
                ),
                itemCount: visible.length,
                itemBuilder: (context, index) =>
                    _card(context, video, visible, index),
              ),
            )
          else
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (context, index) =>
                  _row(context, video, visible, index),
            ),
          ?widget.trailing,
          SliverToBoxAdapter(
            child: SizedBox(height: 24 + bottomOverlayClearance(context)),
          ),
        ],
      ),
    );
  }

  void _activate(BuildContext context, List<VideoItem> visible, int index) {
    if (_selecting) {
      setState(() {
        final reference = visible[index].reference;
        if (!_selected.remove(reference)) _selected.add(reference);
        if (_selected.isEmpty) _selecting = false;
      });
      return;
    }
    // Elsewhere a saved position is offered by the player according to the
    // resume setting, so the list only chooses the queue.
    final saved = widget.resumeOnTap
        ? VideoScope.of(context).store.position(visible[index].reference)
        : null;
    unawaited(
      playVideos(
        context,
        visible,
        start: index,
        continuous: widget.continuous,
        startAt: saved?.position,
      ),
    );
  }

  void _select(VideoItem item) => setState(() {
    _selecting = true;
    _selected.add(item.reference);
  });

  void _menu(BuildContext context, VideoItem item, int index) =>
      showVideoActions(
        context,
        item,
        extra: widget.menuActions?.call(item, index) ?? const [],
      );

  String _subtitle(VideoServices video, VideoItem item) {
    final saved = video.store.position(item.reference);
    final views = video.store.record(item.reference)?.views ?? 0;
    return [
      if (saved != null) '${videoTime(saved.remaining)} left',
      if (widget.filenames) ...[
        ?item.format,
        item.details.sizeLabel,
        if (item.modified case final date?) dateLabel(date),
      ] else ...[
        ?item.resolutionLabel,
        ?item.format,
      ],
      if (widget.listKey == 'collection:mostWatched') plural(views, 'view'),
    ].join(' · ');
  }

  Widget _row(
    BuildContext context,
    VideoServices video,
    List<VideoItem> visible,
    int index,
  ) {
    final item = visible[index];
    final saved = video.store.position(item.reference);
    final watched =
        video.store.watchState(item.reference) == WatchState.watched;
    final favorite = isVideoFavorite(video, item);
    final selected = _selected.contains(item.reference);
    // Each row takes its colour from its own thumbnail.
    return VideoTintedTile(
      item: item,
      builder: (context, onTint) => ListTile(
        selected: selected,
        contentPadding: const EdgeInsetsDirectional.only(start: 8, end: 0),
        leading: _selecting
            ? Checkbox(
                value: selected,
                onChanged: (_) => _activate(context, visible, index),
              )
            : VideoThumbnail(
                item: item,
                width: 112,
                progress: saved?.progress,
                watched: watched,
                onTint: onTint,
              ),
        title: Text(
          widget.filenames ? item.filename : item.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            if (watched) 'Watched',
            _subtitle(video, item),
          ].where((part) => part.isNotEmpty).join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (favorite)
              Icon(
                Icons.star_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
                semanticLabel: 'Favorite',
              ),
            if (!_selecting)
              IconButton(
                tooltip: 'More options for ${item.title}',
                icon: const Icon(Icons.more_vert),
                onPressed: () => _menu(context, item, index),
              ),
          ],
        ),
        onTap: () => _activate(context, visible, index),
        onLongPress: () => _select(item),
      ),
    );
  }

  Widget _card(
    BuildContext context,
    VideoServices video,
    List<VideoItem> visible,
    int index,
  ) {
    final item = visible[index];
    final saved = video.store.position(item.reference);
    final watched =
        video.store.watchState(item.reference) == WatchState.watched;
    final selected = _selected.contains(item.reference);
    final colors = Theme.of(context).colorScheme;
    return VideoTintedTile(
      item: item,
      margin: const EdgeInsets.all(2),
      builder: (context, onTint) => Semantics(
        button: true,
        selected: selected,
        label: '${item.title}${watched ? ', watched' : ''}',
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _activate(context, visible, index),
          onLongPress: () => _select(item),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: LayoutBuilder(
              builder: (context, bounds) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      VideoThumbnail(
                        item: item,
                        width: bounds.maxWidth,
                        progress: saved?.progress,
                        watched: watched,
                        onTint: onTint,
                      ),
                      if (_selecting)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Icon(
                            selected
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            color: selected ? colors.primary : Colors.white,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          widget.filenames ? item.filename : item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (!_selecting)
                        SizedBox.square(
                          dimension: 32,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            iconSize: 20,
                            tooltip: 'More options for ${item.title}',
                            icon: const Icon(Icons.more_vert),
                            onPressed: () => _menu(context, item, index),
                          ),
                        ),
                    ],
                  ),
                  Text(
                    _subtitle(video, item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _actions(
    BuildContext context,
    VideoServices video,
    List<VideoItem> visible,
    VideoSort sort,
    bool descending,
    bool grid,
  ) {
    final colors = Theme.of(context).colorScheme;
    void playAll() => playVideos(context, visible, continuous: true);
    // Six controls only fit on one line of a phone when Play all drops its
    // label; tap targets stay full size.
    final narrow = MediaQuery.sizeOf(context).width < 440;
    return BriskLibraryListControls(
      title: plural(visible.length, 'video'),
      actions: [
        if (narrow)
          IconButton.filled(
            tooltip: 'Play all',
            onPressed: visible.isEmpty ? null : playAll,
            icon: const Icon(Icons.play_arrow_rounded),
          )
        else ...[
          FilledButton.icon(
            onPressed: visible.isEmpty ? null : playAll,
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Play all'),
          ),
          const SizedBox(width: 4),
        ],
        IconButton(
          tooltip: 'Shuffle',
          onPressed: visible.isEmpty
              ? null
              : () => playVideos(
                  context,
                  visible,
                  continuous: true,
                  shuffle: true,
                ),
          icon: const Icon(Icons.shuffle),
        ),
        IconButton(
          tooltip: 'Sort: ${sort.label}${descending ? ', descending' : ''}',
          icon: const Icon(Icons.sort),
          onPressed: () => _chooseSort(context, video, sort, descending),
        ),
        IconButton(
          tooltip: _filter.active ? 'Filters on' : 'Filter',
          isSelected: _filter.active,
          icon: const Icon(Icons.filter_list),
          selectedIcon: Icon(Icons.filter_list_alt, color: colors.primary),
          onPressed: () => _chooseFilter(context),
        ),
        IconButton(
          tooltip: grid ? 'Show as list' : 'Show as grid',
          icon: Icon(grid ? Icons.view_list : Icons.grid_view),
          onPressed: () => runVideoAction(
            context,
            () => video.store.setGrid(widget.listKey, !grid),
          ),
        ),
        IconButton(
          tooltip: 'Select videos',
          icon: const Icon(Icons.checklist),
          onPressed: visible.isEmpty
              ? null
              : () => setState(() => _selecting = true),
        ),
      ],
    );
  }

  Widget _selectionBar(
    BuildContext context,
    VideoServices video,
    List<VideoItem> visible,
  ) {
    final selection = [
      for (final item in visible)
        if (_selected.contains(item.reference)) item,
    ];
    final allSelected = selection.length == visible.length;
    final store = video.store;
    final actions = <VideoBatchAction>[
      VideoBatchAction(
        Icons.play_arrow_rounded,
        'Play selected',
        (items) => playVideos(context, items, continuous: true),
      ),
      VideoBatchAction(
        Icons.shuffle,
        'Shuffle selected',
        (items) => playVideos(context, items, continuous: true, shuffle: true),
      ),
      VideoBatchAction(Icons.queue_play_next, 'Play next', (items) async {
        await video.playback.playNext(items);
        if (context.mounted) showMessage(context, 'Playing next.');
      }),
      VideoBatchAction(Icons.add_to_queue, 'Add to queue', (items) async {
        await video.playback.addToQueue(items);
        if (context.mounted) showMessage(context, 'Added to queue.');
      }),
      VideoBatchAction(
        Icons.playlist_add,
        'Add to playlist',
        (items) => addVideosToPlaylist(context, items),
      ),
      VideoBatchAction(
        Icons.star_outline_rounded,
        'Add to Favorites',
        (items) => setVideoFavorite(context, items, favorite: true),
      ),
      VideoBatchAction(
        Icons.star_border_purple500_outlined,
        'Remove from Favorites',
        (items) => setVideoFavorite(context, items, favorite: false),
      ),
      VideoBatchAction(
        Icons.done_all,
        'Mark as watched',
        (items) => runVideoAction(
          context,
          () => store.setWatched([
            for (final item in items)
              if (isLibraryVideo(item)) item.reference,
          ], true),
        ),
      ),
      VideoBatchAction(
        Icons.remove_done,
        'Mark as unwatched',
        (items) => runVideoAction(
          context,
          () => store.setWatched([
            for (final item in items)
              if (isLibraryVideo(item)) item.reference,
          ], false),
        ),
      ),
      ...widget.batchActions,
      if (HavenScope.read(context) != null)
        VideoBatchAction(
          Icons.lock_outline,
          'Move to Haven',
          (items) => moveVideosToHaven(context, items),
        ),
      VideoBatchAction(
        Icons.delete_outline,
        'Delete…',
        (items) => deleteVideos(context, items),
      ),
    ];
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              icon: const Icon(Icons.close),
              onPressed: _end,
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '${selection.length} selected',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                if (allSelected) {
                  _selected.clear();
                } else {
                  _selected.addAll(visible.map((item) => item.reference));
                }
              }),
              // The scope is every video this list shows, after its filters.
              child: Text(
                allSelected ? 'Deselect all' : 'Select all ${visible.length}',
              ),
            ),
            PopupMenuButton<VideoBatchAction>(
              tooltip: 'Actions for selected videos',
              enabled: selection.isNotEmpty,
              icon: const Icon(Icons.more_vert),
              onSelected: (action) async {
                await action.onSelected(selection);
                if (mounted) _end();
              },
              itemBuilder: (_) => [
                for (final action in actions)
                  PopupMenuItem(
                    value: action,
                    child: Row(
                      children: [
                        Icon(action.icon),
                        const SizedBox(width: 12),
                        Text(action.label),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseSort(
    BuildContext context,
    VideoServices video,
    VideoSort sort,
    bool descending,
  ) async {
    final result = await showVideoSheet<(VideoSort, bool)>(
      context,
      title: 'Sort by',
      children: (sheet) => [
        for (final option in widget.sorts)
          ListTile(
            leading: Icon(
              option == sort
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: Text(option.label),
            selected: option == sort,
            onTap: () => Navigator.pop(sheet, (option, descending)),
          ),
        const Divider(),
        SwitchListTile(
          title: const Text('Descending'),
          value: descending,
          onChanged: (value) => Navigator.pop(sheet, (sort, value)),
        ),
      ],
    );
    if (result == null || !context.mounted) return;
    await runVideoAction(
      context,
      () => video.store.setSort(widget.listKey, result.$1.name, result.$2),
    );
  }

  Future<void> _chooseFilter(BuildContext context) async {
    final formats = {for (final item in widget.items) ?item.format}.toList()
      ..sort();
    var draft = _filter;
    VideoFilter copy({
      Set<String>? formats,
      bool? favorites,
      Object? watch = _keep,
      Object? orientation = _keep,
      Object? length = _keep,
    }) => VideoFilter(
      formats: formats ?? draft.formats,
      favorites: favorites ?? draft.favorites,
      watch: identical(watch, _keep) ? draft.watch : watch as WatchState?,
      orientation: identical(orientation, _keep)
          ? draft.orientation
          : orientation as bool?,
      length: identical(length, _keep) ? draft.length : length as String?,
    );
    final result = await showModalBottomSheet<VideoFilter>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                Text('Filter', style: Theme.of(sheet).textTheme.titleMedium),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Favorites only'),
                  value: draft.favorites,
                  onChanged: (value) =>
                      setSheet(() => draft = copy(favorites: value)),
                ),
                const SizedBox(height: 8),
                const Text('Watched'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, value) in [
                      ('Any', null),
                      ('Unwatched', WatchState.unwatched),
                      ('In progress', WatchState.inProgress),
                      ('Watched', WatchState.watched),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: draft.watch == value,
                        onSelected: (_) =>
                            setSheet(() => draft = copy(watch: value)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('Length'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, value) in [
                      ('Any', null),
                      ('Under 5 minutes', 'short'),
                      ('Over 30 minutes', 'long'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: draft.length == value,
                        onSelected: (_) =>
                            setSheet(() => draft = copy(length: value)),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('Orientation'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, value) in [
                      ('Any', null),
                      ('Landscape', false),
                      ('Portrait', true),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: draft.orientation == value,
                        onSelected: (_) =>
                            setSheet(() => draft = copy(orientation: value)),
                      ),
                  ],
                ),
                if (formats.length > 1) ...[
                  const SizedBox(height: 8),
                  const Text('Formats'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final format in formats)
                        FilterChip(
                          label: Text(format),
                          selected: draft.formats.contains(format),
                          onSelected: (selected) => setSheet(() {
                            final next = {...draft.formats};
                            selected ? next.add(format) : next.remove(format);
                            draft = copy(formats: next);
                          }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(sheet, const VideoFilter()),
                      child: const Text('Clear'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.pop(sheet, draft),
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (result != null && mounted) setState(() => _filter = result);
  }
}

const _keep = Object();
