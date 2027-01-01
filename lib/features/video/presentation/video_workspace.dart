import 'dart:async';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/busy_line.dart';
import '../../../shared/back_steps.dart';
import '../../../shared/brisk_artwork.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/grid_toggle.dart';
import '../../../shared/list_notice.dart';
import '../../device_library/device_library.dart';
import '../../files/file_action_list.dart';
import '../../media/folder_tree.dart';
import '../data/video_library.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'clips_view.dart';
import 'movies_view.dart';
import 'music_view.dart';
import 'series_view.dart';
import 'video_collections.dart';
import 'video_common.dart';
import 'video_drop.dart';
import 'video_list_view.dart';
import 'video_mini_player.dart';
import 'video_search_screen.dart';
import 'video_settings_screen.dart';

const videoWorkspaceRoute = '/video';

Future<void> openVideoWorkspace(
  BuildContext context, {
  VoidCallback? onDeviceSettings,
  Widget Function(Widget)? wrap,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    settings: const RouteSettings(name: videoWorkspaceRoute),
    builder: (_) {
      final screen = VideoWorkspaceScreen(onDeviceSettings: onDeviceSettings);
      return wrap?.call(screen) ?? screen;
    },
  ),
);

/// Shows [folder] in Explore, returning to the open Video workspace or
/// opening one.
void locateVideoFolder(BuildContext context, String folder) {
  final video = VideoScope.of(context);
  video
    ..workspace = VideoWorkspace.explore
    ..exploreFolder = folder;
  var found = false;
  Navigator.of(context).popUntil((route) {
    found = route.settings.name == videoWorkspaceRoute;
    return found || route.isFirst;
  });
  if (found) {
    video.workspaceChanges.value++;
  } else {
    unawaited(openVideoWorkspace(context));
  }
}

/// Video: Player for viewing-oriented browsing and Explore for folders. Both
/// share one library and one playback session.
class VideoWorkspaceScreen extends StatefulWidget {
  const VideoWorkspaceScreen({super.key, this.onDeviceSettings});

  final VoidCallback? onDeviceSettings;

  @override
  State<VideoWorkspaceScreen> createState() => _VideoWorkspaceScreenState();
}

class _VideoWorkspaceScreenState extends State<VideoWorkspaceScreen>
    with WidgetsBindingObserver {
  /// Videos arrive all the time, so an older scan is not shown for long.
  static const _scanAge = Duration(minutes: 1);

  bool _started = false;
  final _collapse = ScrollCollapseTracker();
  ValueNotifier<int>? _changes;

  void _external() => setState(_collapse.reset);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// Back from the camera or another app, there may be new videos.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _lookForNew();
  }

  void _lookForNew() => unawaited(
    VideoScope.of(context).loadedLibrary?.device?.refreshIfOlder(_scanAge),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes?.removeListener(_external);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      final video = VideoScope.of(context);
      _changes = video.workspaceChanges..addListener(_external);
      unawaited(video.loadedLibrary?.ensureLoaded());
      _lookForNew();
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (_collapse.handle(notification, minExtent: 160)) setState(() {});
    return false;
  }

  void _switch(VideoServices video, VideoWorkspace workspace) => setState(() {
    video.workspace = workspace;
    _collapse.reset();
  });

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary;
    if (library == null) {
      return const Scaffold(body: ListNotice.loading());
    }
    return CallbackShortcuts(
      bindings: {
        for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.keyK])
          SingleActivator(key, control: true): () => openVideoSearch(context),
      },
      child: Focus(
        autofocus: true,
        child: VideoDropArea(
          child: Scaffold(
            appBar: briskLibraryBar(
              context,
              title: 'Videos',
              exploring: video.workspace == VideoWorkspace.explore,
              onSearch: () => openVideoSearch(context),
              onSwitch: () => _switch(
                video,
                video.workspace == VideoWorkspace.player
                    ? VideoWorkspace.explore
                    : VideoWorkspace.player,
              ),
              onSettings: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => VideoSettingsScreen(
                    onDeviceSettings: widget.onDeviceSettings,
                  ),
                ),
              ),
              actions: [
                PopupMenuButton<String>(
                  tooltip: 'More options',
                  onSelected: (value) async {
                    switch (value) {
                      case 'refresh':
                        await library.refresh();
                      case 'folder':
                        await addVideoFolder(context);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'refresh',
                      child: Text('Refresh library'),
                    ),
                    if (library.source == VideoLibrarySource.videoFolders)
                      const PopupMenuItem(
                        value: 'folder',
                        child: Text('Add video folder'),
                      ),
                  ],
                ),
              ],
            ),
            body: SafeArea(
              bottom: false,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (video.workspace == VideoWorkspace.explore)
                      _VideoLibraryStatus(
                        library: library,
                        onDeviceSettings: widget.onDeviceSettings,
                      ),
                    Expanded(
                      child: IndexedStack(
                        index: video.workspace.index,
                        children: [
                          _PlayerView(
                            active: video.workspace == VideoWorkspace.player,
                            compact: _collapse.collapsed,
                            status: _VideoLibraryStatus(
                              library: library,
                              onDeviceSettings: widget.onDeviceSettings,
                            ),
                            onFolder: (path) {
                              video.exploreFolder = path;
                              _switch(video, VideoWorkspace.explore);
                            },
                          ),
                          BackSteps(
                            enabled: video.workspace == VideoWorkspace.explore,
                            child: _PullToRefresh(
                              library: library,
                              child: const _ExploreView(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: const VideoMiniPlayer(),
          ),
        ),
      ),
    );
  }
}

/// Pulling the list inside [child] down looks for new videos, however short
/// the list is.
class _PullToRefresh extends StatelessWidget {
  const _PullToRefresh({required this.library, required this.child});

  final VideoLibrary library;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return RefreshIndicator(
      onRefresh: library.refresh,
      child: ScrollConfiguration(
        behavior: behavior.copyWith(
          physics: AlwaysScrollableScrollPhysics(
            parent: behavior.getScrollPhysics(context),
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Asks for a folder to include in the desktop video library.
Future<void> addVideoFolder(BuildContext context) async {
  final video = VideoScope.of(context);
  final path = await getDirectoryPath(confirmButtonText: 'Add folder');
  if (path == null || !context.mounted) return;
  if (await runVideoAction(context, () => video.store.addVideoFolder(path))) {
    await video.loadedLibrary?.reload();
  }
}

class _VideoLibraryStatus extends StatelessWidget {
  const _VideoLibraryStatus({required this.library, this.onDeviceSettings});

  final VideoLibrary library;
  final VoidCallback? onDeviceSettings;

  @override
  Widget build(BuildContext context) {
    final device = library.device;
    return ListenableBuilder(
      listenable: Listenable.merge([library, ?device, library.store]),
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        final messages = <Widget>[];
        final noAccess =
            library.source == VideoLibrarySource.deviceIndex &&
            device?.access != DeviceAccess.granted;
        final noFolders =
            library.source == VideoLibrarySource.videoFolders &&
            library.store.videoFolders.isEmpty;
        if (noAccess || noFolders) {
          messages.add(
            Card(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      noAccess
                          ? device?.access == DeviceAccess.unavailable
                                ? 'Automatic video discovery isn’t available in this build. Videos you open or save in PORTA appear here.'
                                : 'Allow shared storage access so PORTA can find your videos automatically. Videos you open or save in PORTA still appear here.'
                          : 'Add a video folder so PORTA can find your videos. Files you open in PORTA also appear here.',
                    ),
                    const SizedBox(height: 8),
                    if (noFolders)
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.create_new_folder_outlined),
                        label: const Text('Add video folder'),
                        onPressed: () => addVideoFolder(context),
                      )
                    else if (onDeviceSettings != null &&
                        device?.access == DeviceAccess.limited)
                      FilledButton.tonalIcon(
                        icon: const Icon(Icons.folder_open_outlined),
                        label: const Text('Library & storage'),
                        onPressed: onDeviceSettings,
                      ),
                  ],
                ),
              ),
            ),
          );
        }
        final empty = library.items.isEmpty;
        if (empty && device != null && device.running) {
          messages.add(
            Text('Finding files on your device… ${device.count} found'),
          );
        }
        if (empty && library.loading) {
          messages.add(const Text('Loading your videos…'));
        } else if (empty && library.readingDetails) {
          messages.add(
            Text(
              'Reading video details · ${plural(library.pendingDetails, 'file')} left',
            ),
          );
        }
        if (library.truncated) {
          messages.add(
            Text('Showing the first ${VideoLibrary.maxVideos} videos.'),
          );
        }
        return Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BusyLine(busy: library.loading || (device?.running ?? false)),
              for (final message in messages)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: colors.onSurfaceVariant),
                    child: message,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

// Player --------------------------------------------------------------------------

class _PlayerView extends StatefulWidget {
  const _PlayerView({
    required this.active,
    required this.compact,
    required this.status,
    required this.onFolder,
  });

  final bool compact;
  final Widget status;
  final ValueChanged<String> onFolder;

  /// Whether this is the part of Videos on screen.
  final bool active;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView>
    with SingleTickerProviderStateMixin {
  static const _tabs = [
    'Videos',
    'Clips',
    'Movies',
    'Series',
    'Music',
    'Playlists',
    'Collections',
    'Folders',
  ];
  late final TabController _controller = TabController(
    length: _tabs.length,
    vsync: this,
  );
  bool _restored = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restored) return;
    _restored = true;
    final video = VideoScope.of(context);
    _controller.index = video.playerTab.clamp(0, _tabs.length - 1);
    _controller.addListener(() => video.playerTab = _controller.index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    return BackSteps(
      enabled: widget.active,
      tabs: _controller,
      child: ListenableBuilder(
        listenable: Listenable.merge([library, video.store, library.library]),
        builder: (context, _) {
          final pages = TabBarView(
            controller: _controller,
            children: [
              for (final view in [
                VideoListView(
                  listKey: 'all',
                  items: library.items,
                  defaultSort: VideoSort.added,
                  defaultDescending: true,
                  header: const ContinueWatchingStrip(),
                  emptyMessage: library.loaded
                      ? 'No videos found yet.'
                      : 'Loading your videos…',
                ),
                const ClipsView(),
                const MoviesView(),
                const SeriesView(),
                const MusicVideosView(),
                const VideoPlaylistsView(),
                const VideoCollectionsView(),
                BriskLibraryFolders(
                  folders: [
                    for (final folder in library.folders)
                      (
                        name: folder.name,
                        count: folder.totalItems,
                        open: () => widget.onFolder(folder.path),
                      ),
                  ],
                ),
              ])
                _PullToRefresh(library: library, child: view),
            ],
          );
          // On a wide computer window the sections stand in a sidebar.
          if (!video.platform.android &&
              MediaQuery.sizeOf(context).width >= 1100) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  // Wider with larger text, so a section's name stays whole.
                  width: math.min(
                    280,
                    math.max(180, MediaQuery.textScalerOf(context).scale(180)),
                  ),
                  child: ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) => ListView(
                      children: [
                        for (final (index, name) in _tabs.indexed)
                          ListTile(
                            title: Text(name),
                            selected: _controller.index == index,
                            onTap: () => _controller.animateTo(index),
                          ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: pages),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BriskLibraryHeader(
                title: 'Videos',
                artwork: BriskArtwork.videos,
                detail:
                    "${library.items.length} ${library.items.length == 1 ? 'video' : 'videos'}",
                controller: _controller,
                tabs: _tabs,
                compact: widget.compact,
                collections: [
                  for (final collection in VideoCollection.values)
                    ActionChip(
                      label: Text(collection.label),
                      onPressed: () => openVideoCollection(context, collection),
                    ),
                ],
              ),
              if (!widget.compact &&
                  MediaQuery.sizeOf(context).height >= briskTallScreenHeight)
                widget.status,
              Expanded(child: pages),
            ],
          );
        },
      ),
    );
  }
}

// Explore -------------------------------------------------------------------------

const _allVideos = '\u0000all';

class _ExploreView extends StatefulWidget {
  const _ExploreView();

  @override
  State<_ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<_ExploreView> {
  String _query = '';
  bool _everywhere = false;
  bool get _grid => VideoScope.of(context).store.gridFor('folders') ?? false;

  void _open(VideoServices video, String? path) => setState(() {
    video.exploreFolder = path;
    _query = '';
    _everywhere = false;
  });

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    return ListenableBuilder(
      listenable: Listenable.merge([
        library,
        video.store,
        library.library,
        video.workspaceChanges,
      ]),
      builder: (context, _) {
        final roots = library.folders;
        final path = video.exploreFolder;
        List<MediaFolder<VideoItem>> chain = const [];
        if (path != null && path != _allVideos) {
          for (final root in roots) {
            final found = root.find(path);
            if (found != null) {
              chain = found;
              break;
            }
          }
        }
        // A folder that disappeared, such as on a removed SD card, returns
        // Explore to its start.
        final missing = path != null && path != _allVideos && chain.isEmpty;
        return PopScope(
          canPop:
              video.workspace != VideoWorkspace.explore ||
              path == null ||
              missing,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && !backStepFirst(context)) {
              _open(
                video,
                chain.length > 1 ? chain[chain.length - 2].path : null,
              );
            }
          },
          child: path == null || missing
              ? _home(context, video, library, roots)
              : path == _allVideos
              ? _all(context, video, library)
              : _folder(context, video, library, chain),
        );
      },
    );
  }

  Widget _home(
    BuildContext context,
    VideoServices video,
    VideoLibrary library,
    List<MediaFolder<VideoItem>> roots,
  ) {
    final saved = library.items.where((item) => item.folder == null).toList();
    return ListView(
      key: const PageStorageKey('video-explore-home'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const BriskExploreHeading(title: 'videos'),
        for (final pinned in video.store.settings.pinnedFolders)
          if (_findFolder(roots, pinned) case final folder?)
            _folderTile(context, video, library, folder, pinned: true),
        ListTile(
          leading: const Icon(Icons.video_library_outlined),
          title: const Text('All video files'),
          subtitle: Text(plural(library.items.length, 'file')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(video, _allVideos),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Text(
            'Storage',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (roots.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              library.loaded
                  ? 'No video folders found yet.'
                  : 'Loading your videos…',
            ),
          ),
        for (final root in roots)
          ListTile(
            leading: Icon(
              root.volume?.toLowerCase().contains('sd') ?? false
                  ? Icons.sd_card_outlined
                  : Icons.phone_android_outlined,
            ),
            title: Text(root.name),
            subtitle: Text(
              '${plural(root.totalItems, 'video')} · ${root.path}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(video, root.path),
          ),
        if (saved.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: const Text('Saved in PORTA'),
            subtitle: Text(
              '${plural(saved.length, 'video')} opened or saved without a folder',
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => VideoPage(
                  title: 'Saved in PORTA',
                  body: VideoListView(
                    listKey: 'explore:saved',
                    items: saved,
                    filenames: true,
                    defaultSort: VideoSort.filename,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  static MediaFolder<VideoItem>? _findFolder(
    List<MediaFolder<VideoItem>> roots,
    String path,
  ) {
    for (final root in roots) {
      if (root.find(path) case final chain?) return chain.last;
    }
    return null;
  }

  /// A folder's cover is the picture of its first video.
  Widget _cover(MediaFolder<VideoItem> folder, double width) {
    final first = folder.descendants.firstOrNull;
    return first == null
        ? Icon(Icons.folder, size: width / 2)
        : VideoThumbnail(item: first, width: width, showDuration: false);
  }

  Widget _folderTile(
    BuildContext context,
    VideoServices video,
    VideoLibrary library,
    MediaFolder<VideoItem> folder, {
    bool pinned = false,
  }) => ListTile(
    leading: _cover(folder, 72),
    title: Text(folder.name),
    subtitle: Text(
      [if (pinned) 'Pinned', plural(folder.totalItems, 'video')].join(' · '),
    ),
    trailing: _folderMenu(context, video, library, folder),
    onTap: () => _open(video, folder.path),
  );

  Widget _folderMenu(
    BuildContext context,
    VideoServices video,
    VideoLibrary library,
    MediaFolder<VideoItem> folder,
  ) {
    final store = video.store;
    final pinned = store.settings.pinnedFolders.contains(folder.path);
    List<VideoItem> all() => folder.descendants.toList();
    return PopupMenuButton<Future<void> Function()>(
      tooltip: 'Options for ${folder.name}',
      onSelected: (action) => unawaited(action()),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: () async {
            await playVideos(context, all(), continuous: true);
          },
          child: const Text('Play all'),
        ),
        PopupMenuItem(
          value: () => addVideosToPlaylist(context, all()),
          child: const Text('Add to playlist'),
        ),
        if (videoFileActions(context, all(), selection: true)[FileAction.move]
            case final move?)
          PopupMenuItem(
            value: () async {
              await move();
            },
            child: const Text('Move its videos…'),
          ),
        PopupMenuItem(
          value: () async {
            await runVideoAction(
              context,
              () => store.setFolderPinned(folder.path, !pinned),
            );
          },
          child: Text(pinned ? 'Unpin' : 'Pin to top'),
        ),
        PopupMenuItem(
          value: () async {
            await runVideoAction(
              context,
              () => store.setKidsFolder(folder.path, true),
              success: 'Added to Kids view.',
            );
          },
          child: const Text('Add to Kids view'),
        ),
        PopupMenuItem(
          value: () async {
            await runVideoAction(
              context,
              () => store.setFolderHidden(folder.path, true),
              success: 'Hidden. Video settings can bring it back.',
            );
            await library.reload();
          },
          child: const Text('Hide from Videos'),
        ),
      ],
    );
  }

  static const _fileSorts = [
    VideoSort.filename,
    VideoSort.modified,
    VideoSort.size,
    VideoSort.duration,
    VideoSort.format,
    VideoSort.resolution,
    VideoSort.title,
  ];

  Widget _all(
    BuildContext context,
    VideoServices video,
    VideoLibrary library,
  ) => VideoListView(
    listKey: 'explore:all',
    items: _query.trim().isEmpty ? library.items : library.search(_query),
    filenames: true,
    sorts: _fileSorts,
    defaultSort: VideoSort.filename,
    header: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _breadcrumbs(context, video, const [], label: 'All video files'),
        _search('Search all videos'),
      ],
    ),
  );

  Widget _folder(
    BuildContext context,
    VideoServices video,
    VideoLibrary library,
    List<MediaFolder<VideoItem>> chain,
  ) {
    final folder = chain.last;
    final searching = _query.trim().isNotEmpty;
    final items = searching
        ? library.search(
            _query,
            within: _everywhere ? null : folder.descendants,
          )
        : folder.items;
    final colors = Theme.of(context).colorScheme;
    return VideoListView(
      key: ValueKey(folder.path),
      // Every folder shares one saved sort so the choice carries across.
      listKey: 'explore:folder',
      items: items,
      filenames: true,
      sorts: _fileSorts,
      defaultSort: VideoSort.filename,
      emptyMessage: searching
          ? 'No videos match your search.'
          : 'No videos directly in this folder.',
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _breadcrumbs(context, video, chain),
          if (folder.volume case final volume?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                volume,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
          _search('Search in ${folder.name}'),
          if (searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _everywhere
                        ? 'Searching every indexed video.'
                        : 'Searching this folder and its subfolders.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                  FilterChip(
                    label: const Text('All videos'),
                    selected: _everywhere,
                    onSelected: (value) => setState(() => _everywhere = value),
                  ),
                ],
              ),
            ),
          if (!searching) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        if (folder.folders.isNotEmpty)
                          plural(folder.folders.length, 'folder'),
                        plural(folder.items.length, 'video'),
                      ].join(' · '),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                  if (folder.folders.isNotEmpty)
                    GridToggle(
                      folders: true,
                      grid: _grid,
                      onChanged: (next) => runVideoAction(
                        context,
                        () => video.store.setGrid('folders', next),
                      ),
                    ),
                ],
              ),
            ),
            if (_grid)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final child in folder.folders)
                      SizedBox(
                        width: 160,
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _open(video, child.path),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _cover(child, 84),
                                      const Spacer(),
                                      _folderMenu(
                                        context,
                                        video,
                                        library,
                                        child,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    child.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    plural(child.totalItems, 'video'),
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              )
            else
              for (final child in folder.folders)
                _folderTile(context, video, library, child),
          ],
        ],
      ),
    );
  }

  Widget _search(String hint) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: TextField(
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: hint,
      ),
      onChanged: (value) => setState(() => _query = value),
    ),
  );

  Widget _breadcrumbs(
    BuildContext context,
    VideoServices video,
    List<MediaFolder<VideoItem>> chain, {
    String? label,
  }) {
    final colors = Theme.of(context).colorScheme;
    final crumbs = <(String, String?)>[
      ('Explore', null),
      for (final folder in chain) (folder.name, folder.path),
      if (label != null) (label, _allVideos),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          for (final (index, (name, path)) in crumbs.indexed) ...[
            if (index > 0)
              Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            TextButton(
              onPressed: index == crumbs.length - 1
                  ? null
                  : () => _open(video, path),
              child: Text(name),
            ),
          ],
        ],
      ),
    );
  }
}
