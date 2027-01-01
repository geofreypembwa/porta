import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../preview/preview_key.dart';
import '../../preview/preview.dart';
import '../../preview/video_preview.dart';
import '../../../shared/list_filter.dart';
import '../../../shared/back_steps.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/file_labels.dart';
import '../../../shared/grid_toggle.dart';
import '../../../shared/highlighted_text.dart';
import '../../../shared/list_notice.dart';
import '../../../shared/messages.dart';
import '../../../shared/selection_bar.dart';
import '../../../shared/sort_sheet.dart';
import '../../bin/delete_files.dart';
import '../../files/file_action_list.dart';
import '../../files/file_actions.dart';
import '../../files/file_operations.dart';
import '../../library/local_library.dart';
import '../data/video_store.dart';
import '../domain/clips.dart';
import '../domain/shows.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'movies_view.dart';
import 'trim_sheet.dart';
import 'video_common.dart';
import 'video_player_screen.dart';
import 'video_sheets.dart' show showVideoInfo;
import 'video_tint.dart';
import 'video_workspace.dart' show locateVideoFolder;

enum VideoSort implements SortChoice {
  original('Default order'),
  title('Title'),
  filename('Name'),
  duration('Duration'),
  size('Size'),
  added('Date added'),
  modified('Date modified'),
  resolution('Resolution'),
  format('File type'),
  lastWatched('Last watched'),
  views('Views'),
  progress('Progress');

  const VideoSort(this.label);

  @override
  final String label;

  @override
  SortWords get words => switch (this) {
    added || modified || lastWatched => SortWords.date,
    size || resolution => SortWords.size,
    duration => SortWords.length,
    views || progress => SortWords.count,
    original => SortWords.position,
    _ => SortWords.text,
  };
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
    this.minStars = 0,
    this.tag,
    this.hd = false,
  });

  /// Reads a remembered filter; anything unknown counts as not chosen.
  factory VideoFilter.decode(Map<String, Object?>? value) {
    if (value == null) return const VideoFilter();
    return VideoFilter(
      formats: {
        if (value['formats'] case final List<dynamic> saved)
          ...saved.whereType<String>(),
      },
      favorites: value['favorites'] == true,
      watch: WatchState.values.asNameMap()[value['watch']],
      orientation: value['portrait'] is bool ? value['portrait'] as bool : null,
      length: const {'short', 'long'}.contains(value['length'])
          ? value['length'] as String
          : null,
      minStars: switch (value['stars']) {
        final int stars when stars >= 1 && stars <= 5 => stars,
        _ => 0,
      },
      tag: value['tag'] is String ? value['tag'] as String : null,
      hd: value['hd'] == true,
    );
  }

  final int minStars;
  final String? tag;

  /// At least 720 lines on the shorter side.
  final bool hd;

  Map<String, Object?> toJson() => {
    if (formats.isNotEmpty) 'formats': [...formats],
    if (favorites) 'favorites': true,
    'watch': ?watch?.name,
    'portrait': ?orientation,
    'length': ?length,
    if (minStars > 0) 'stars': minStars,
    'tag': ?tag,
    if (hd) 'hd': true,
  };

  final Set<String> formats;
  final bool favorites;
  final WatchState? watch;

  /// True for portrait, false for landscape, null for any.
  final bool? orientation;

  /// 'short' (under 5 minutes), 'long' (over 30 minutes), or null.
  final String? length;

  /// How many separate filters are on.
  int get count => [
    formats.isNotEmpty,
    favorites,
    watch != null,
    orientation != null,
    length != null,
    minStars > 0,
    tag != null,
    hd,
  ].where((on) => on).length;

  bool get active =>
      formats.isNotEmpty ||
      favorites ||
      watch != null ||
      orientation != null ||
      length != null ||
      minStars > 0 ||
      tag != null ||
      hd;

  bool accepts(VideoItem item, VideoServices video) {
    if (formats.isNotEmpty && !formats.contains(item.format)) return false;
    if (favorites && !isVideoFavorite(video, item)) return false;
    if (watch != null && video.store.watchState(item.reference) != watch) {
      return false;
    }
    if (orientation != null && item.portrait != orientation) return false;
    if (minStars > 0 || tag != null) {
      final details = video.store.details(item.reference);
      if (details.stars < minStars) return false;
      if (tag != null && !details.tags.contains(tag)) return false;
    }
    if (hd) {
      final width = item.info.width, height = item.info.height;
      if (width == null || height == null) return false;
      if ((width < height ? width : height) < 720) return false;
    }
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
Future<bool> deleteVideos(
  BuildContext context,
  List<VideoItem> items, {
  bool binOnly = false,
}) {
  final video = VideoScope.of(context);
  return confirmAndDelete(
    context,
    bin: video.bin,
    binOnly: binOnly,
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

/// What the shared file actions need to know about Videos.
FileActionHost videoActionHost(
  BuildContext context,
  VideoServices video, {
  void Function(Uri from, LibraryFile to)? onMoved,
}) => FileActionHost(
  library: video.localLibrary,
  bin: video.bin,
  noun: 'video',
  keepsType: true,
  known: () => [
    for (final item in video.loadedLibrary?.items ?? const <VideoItem>[])
      item.libraryFile,
  ],
  onMoved: onMoved,
  onChanged: () => unawaited(video.loadedLibrary?.reload()),
);

/// The shared file actions for [items], with what Videos does its own way:
/// playlists instead of collections, and videos named by their title.
FileActions videoFileActions(
  BuildContext context,
  List<VideoItem> items, {
  bool selection = false,
  void Function(Uri from, LibraryFile to)? onMoved,
}) {
  final actions = fileActions(
    context,
    [for (final item in items) item.libraryFile],
    videoActionHost(context, VideoScope.of(context), onMoved: onMoved),
    selection: selection,
  )..remove(FileAction.collection);
  if (items.every(isLibraryVideo)) {
    actions[FileAction.playlist] = () async {
      await addVideosToPlaylist(context, items);
      return true;
    };
  }
  if (actions.containsKey(FileAction.delete)) {
    actions[FileAction.delete] = () => deleteVideos(context, [
      for (final item in items)
        if (FileOperations.canModify(item.reference)) item,
    ]);
  }
  if (selection) return actions;
  final item = items.single;
  if (actions.containsKey(FileAction.openWith)) {
    actions[FileAction.openWith] = () => openWithOrSay(
      context,
      item.reference,
      mimeType: item.details.mimeType ?? 'video/*',
    );
  }
  if (item.folder case final folder?) {
    actions[FileAction.locate] = () async {
      locateVideoFolder(context, folder);
      return true;
    };
  }
  actions[FileAction.info] = () async {
    await showVideoInfo(context, item);
    return true;
  };
  return actions;
}

/// The shared overflow menu for a video.
Future<void> showVideoActions(
  BuildContext context,
  VideoItem item, {
  List<VideoMenuAction> extra = const [],
}) {
  final video = VideoScope.of(context);
  final store = video.store;
  final saved = store.position(item.reference);
  final watched = store.watchState(item.reference) == WatchState.watched;
  final clip = clipsAmong(
    [item],
    chosen: (reference) => store.record(reference)?.clip,
    camera: store.settings.cameraClips,
  ).isNotEmpty;
  final movie = isMovieIn(video, item);
  final music = isMusicVideoIn(video, item);
  final removed = store.record(item.reference)?.series == false;
  final episode = !movie && !music && !removed && episodeOf(item) != null;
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
          leading: const Icon(Icons.playlist_play),
          title: const Text('Play next'),
          onTap: () => act(() {
            unawaited(video.playback.playNext([item]));
            showMessage(context, 'Playing next.');
          }),
        ),
        ListTile(
          leading: Icon(
            store.isWatchLater(item.reference)
                ? Icons.watch_later
                : Icons.watch_later_outlined,
          ),
          title: Text(
            store.isWatchLater(item.reference)
                ? 'Remove from Watch later'
                : 'Watch later',
          ),
          onTap: () => act(() {
            unawaited(
              runVideoAction(
                context,
                () => store.setWatchLater(
                  item.libraryFile,
                  !store.isWatchLater(item.reference),
                ),
              ),
            );
          }),
        ),
        if (video.platform.android &&
            item.reference.scheme == 'file' &&
            item.duration != null)
          ListTile(
            leading: const Icon(Icons.content_cut),
            title: const Text('Trim'),
            onTap: () => act(() => unawaited(showTrimSheet(context, item))),
          ),
        ListTile(
          leading: const Icon(Icons.child_care_outlined),
          title: Text(
            store.settings.kidsVideos.contains('${item.reference}')
                ? 'Take out of Kids view'
                : 'Add to Kids view',
          ),
          onTap: () => act(() {
            unawaited(
              runVideoAction(
                context,
                () => store.setKidsVideo(
                  '${item.reference}',
                  !store.settings.kidsVideos.contains('${item.reference}'),
                ),
              ),
            );
          }),
        ),
        ListTile(
          leading: const Icon(Icons.queue_music),
          title: const Text('Add to queue'),
          onTap: () => act(() {
            unawaited(video.playback.addToQueue([item]));
            showMessage(context, 'Added to queue.');
          }),
        ),
        if (isLibraryVideo(item)) ...[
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
            leading: const Icon(Icons.music_video_outlined),
            title: Text(music ? 'Not a music video' : 'Show in Music videos'),
            onTap: () => act(() => store.setMusic(item.reference, !music)),
          ),
          ListTile(
            leading: const Icon(Icons.local_movies_outlined),
            title: Text(movie ? 'Not a movie' : 'Show in Movies'),
            onTap: () => act(() => store.setMovie(item.reference, !movie)),
          ),
          if (episode || removed)
            ListTile(
              leading: const Icon(Icons.tv_outlined),
              title: Text(
                removed ? 'Put back in its series' : 'Not part of a series',
              ),
              onTap: () => act(
                () => store.setSeries(item.reference, removed ? null : false),
              ),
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
        ...fileActionTiles(
          sheet,
          videoFileActions(context, [item]),
          notes: {FileAction.locate: ?item.folder},
          close: () => Navigator.pop(sheet),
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
    this.highlight = const [],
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
  final Widget? trailing;

  /// Search words to mark in titles, in lower case.
  final List<String> highlight;

  @override
  State<VideoListView> createState() => _VideoListViewState();
}

class _VideoListViewState extends State<VideoListView> {
  /// Remembered by a list that is its own place. One key covers every show,
  /// smart list or folder, where a filter left on would hide videos somewhere
  /// else.
  bool get _remembered =>
      !const {'series', 'smart', 'explore:folder'}.contains(widget.listKey);
  VideoFilter _localFilter = const VideoFilter();
  VideoFilter get _filter => _remembered
      ? VideoFilter.decode(
          VideoScope.of(context).store.filterFor(widget.listKey),
        )
      : _localFilter;
  set _filter(VideoFilter filter) {
    if (!_remembered) {
      _localFilter = filter;
      return;
    }
    unawaited(
      runVideoAction(
        context,
        () =>
            VideoScope.of(context).store
                .setFilter(widget.listKey, filter.toJson()),
      ),
    );
  }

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
    return BackHold(
      active: _selecting,
      child: PopScope(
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
                child: ListNotice(
                  _filter.active
                      ? 'No videos match these filters.'
                      : widget.emptyMessage,
                  actions: [
                    if (_filter.active)
                      TextButton(
                        onPressed: () =>
                            setState(() => _filter = const VideoFilter()),
                        child: const Text('Clear filters'),
                      ),
                  ],
                ),
              )
            else if (grid)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    // Room for the two lines under the picture at any text
                    // size.
                    mainAxisExtent:
                        160 + MediaQuery.textScalerOf(context).scale(40),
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

  /// Holding looks inside; while selecting it picks, as before.
  void _hold(BuildContext context, List<VideoItem> visible, int index) {
    if (_selecting) {
      _select(visible[index]);
      return;
    }
    final platform = VideoScope.of(context).platform;
    unawaited(
      showFilePreview(
        context,
        count: visible.length,
        index: index,
        entry: (i) => videoPreviewEntry(
          visible[i],
          platform: platform,
          open: () => _activate(context, visible, i),
          select: () => _select(visible[i]),
          menu: () => _menu(context, visible[i], i),
        ),
      ),
    );
  }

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
      // Listed because the file is there, but there is nothing to play.
      if (item.details.byteLength == 0) 'Empty file',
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
      builder: (context, onTint) => PreviewKey(
        onPreview: () => _hold(context, visible, index),
        child: GestureDetector(
          // A right-click opens the same menu as the button.
          onSecondaryTap: _selecting ? null : () => _menu(context, item, index),
          child: ListTile(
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
            title: Text.rich(
              TextSpan(
                children: highlightSpans(
                  widget.filenames ? item.filename : item.title,
                  widget.highlight,
                  TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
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
            onLongPress: () => _hold(context, visible, index),
          ),
        ),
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
      builder: (context, onTint) => PreviewKey(
        onPreview: () => _hold(context, visible, index),
        child: Semantics(
          button: true,
          selected: selected,
          label: '${item.title}${watched ? ', watched' : ''}',
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => _activate(context, visible, index),
            onLongPress: () => _hold(context, visible, index),
            onSecondaryTap: _selecting
                ? null
                : () => _menu(context, item, index),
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
          tooltip: 'Shuffle all',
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
        SortButton(
          options: widget.sorts,
          sort: sort,
          descending: descending,
          changed:
              sort != widget.defaultSort ||
              descending != widget.defaultDescending,
          onChanged: (sort, descending) => unawaited(
            runVideoAction(
              context,
              () => video.store.setSort(widget.listKey, sort.name, descending),
            ),
          ),
        ),
        FilterButton(
          count: _filter.count,
          onPressed: () => _chooseFilter(context),
        ),
        GridToggle(
          grid: grid,
          onChanged: (next) => runVideoAction(
            context,
            () => video.store.setGrid(widget.listKey, next),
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
    return SelectionBar(
      count: selection.length,
      allSelected: allSelected,
      onCancel: _end,
      // Every video this list shows, after its filters.
      onToggleAll: () => setState(() {
        if (allSelected) {
          _selected.clear();
        } else {
          _selected.addAll(visible.map((item) => item.reference));
        }
      }),
      onActions: selection.isEmpty
          ? null
          : () => unawaited(_batch(context, video, selection)),
    );
  }

  Future<void> _batch(
    BuildContext context,
    VideoServices video,
    List<VideoItem> items,
  ) async {
    final watchable = [
      for (final item in items)
        if (isLibraryVideo(item)) item.reference,
    ];
    final done = await showBatchActions(
      context,
      [for (final item in items) item.libraryFile],
      videoActionHost(context, video),
      actions: videoFileActions(context, items, selection: true),
      own: [
        SelectionAction(Icons.play_arrow_rounded, 'Play selected', () async {
          await playVideos(context, items, continuous: true);
          return true;
        }),
        SelectionAction(Icons.shuffle, 'Shuffle selected', () async {
          await playVideos(context, items, continuous: true, shuffle: true);
          return true;
        }),
        SelectionAction(Icons.playlist_play, 'Play next', () async {
          await video.playback.playNext(items);
          if (context.mounted) showMessage(context, 'Playing next.');
          return true;
        }),
        SelectionAction(Icons.queue_music, 'Add to queue', () async {
          await video.playback.addToQueue(items);
          if (context.mounted) showMessage(context, 'Added to queue.');
          return true;
        }),
        for (final (icon, label, watched) in const [
          (Icons.done_all, 'Mark as watched', true),
          (Icons.remove_done, 'Mark as unwatched', false),
        ])
          SelectionAction(
            icon,
            label,
            () => runVideoAction(
              context,
              () => video.store.setWatched(watchable, watched),
            ),
          ),
      ],
    );
    if (done && mounted) _end();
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
      int? minStars,
      Object? tag = _keep,
      bool? hd,
    }) => VideoFilter(
      formats: formats ?? draft.formats,
      favorites: favorites ?? draft.favorites,
      watch: identical(watch, _keep) ? draft.watch : watch as WatchState?,
      orientation: identical(orientation, _keep)
          ? draft.orientation
          : orientation as bool?,
      length: identical(length, _keep) ? draft.length : length as String?,
      minStars: minStars ?? draft.minStars,
      tag: identical(tag, _keep) ? draft.tag : tag as String?,
      hd: hd ?? draft.hd,
    );
    final store = VideoScope.of(context).store;
    final tags = <String>{
      for (final item in widget.items) ...store.details(item.reference).tags,
      ?draft.tag,
    }.toList()..sort();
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('HD only (720p and up)'),
                  value: draft.hd,
                  onChanged: (value) => setSheet(() => draft = copy(hd: value)),
                ),
                const SizedBox(height: 8),
                const Text('Your stars'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, value) in const [
                      ('Any', 0),
                      ('3 or more', 3),
                      ('4 or more', 4),
                      ('5', 5),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: draft.minStars == value,
                        onSelected: (_) =>
                            setSheet(() => draft = copy(minStars: value)),
                      ),
                  ],
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Text('Tag'),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final tag in tags.take(30))
                        FilterChip(
                          label: Text(tag),
                          selected: draft.tag == tag,
                          onSelected: (on) => setSheet(
                            () => draft = copy(tag: on ? tag : null),
                          ),
                        ),
                    ],
                  ),
                ],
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
                FilterSheetActions(
                  matching: draft.active
                      ? plural(
                          widget.items
                              .where(
                                (item) =>
                                    draft.accepts(item, VideoScope.of(context)),
                              )
                              .length,
                          'video',
                        )
                      : null,
                  onClear: () => setSheet(() => draft = const VideoFilter()),
                  onShow: () => Navigator.pop(sheet, draft),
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
