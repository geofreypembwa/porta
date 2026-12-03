import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/brisk_artwork.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/bottom_chrome.dart';
import '../../../shared/collapsing_header.dart';
import '../../../shared/storage_folders.dart';
import '../../device_library/device_library.dart';
import '../../media/folder_tree.dart';
import '../data/video_library.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_collections.dart';
import 'video_common.dart';
import 'video_list_view.dart';
import 'video_mini_player.dart';
import 'video_search_screen.dart';
import 'video_settings_screen.dart';

/// Opens the Videos workspace. [workspace], when given, is the view it
/// opens on; Home passes [VideoWorkspace.player] so Videos always starts in
/// Library.
Future<void> openVideoWorkspace(
  BuildContext context, {
  VoidCallback? onDeviceSettings,
  Widget Function(Widget)? wrap,
  VideoWorkspace? workspace,
}) {
  if (workspace != null) VideoScope.of(context).workspace = workspace;
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) {
        final screen = VideoWorkspaceScreen(onDeviceSettings: onDeviceSettings);
        return wrap?.call(screen) ?? screen;
      },
    ),
  );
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
    with SingleTickerProviderStateMixin {
  bool _started = false;
  // Library hides its banner, tabs and chips with the scroll, top first,
  // as Audio does.
  late final _header = CollapsingHeaderController(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(VideoScope.of(context).loadedLibrary?.ensureLoaded());
    }
  }

  @override
  void dispose() {
    _header.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    // A partly hidden header settles on the nearer end when the drag ends.
    if (notification is UserScrollNotification &&
        notification.metrics.axis == Axis.vertical &&
        notification.direction == ScrollDirection.idle) {
      _header.settle();
    }
    return false;
  }

  void _switch(VideoServices video, VideoWorkspace workspace) {
    _header.show();
    setState(() => video.workspace = workspace);
  }

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary;
    if (library == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return CallbackShortcuts(
      bindings: {
        for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.keyK])
          SingleActivator(key, control: true): () => openVideoSearch(context),
      },
      child: Focus(
        autofocus: true,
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
                      await library.reload();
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
                          header: _header,
                          chrome: BottomChromeHost.hosted(context)
                              ? BottomChromeScope.maybeOf(context)
                              : null,
                          status: _VideoLibraryStatus(
                            library: library,
                            onDeviceSettings: widget.onDeviceSettings,
                          ),
                        ),
                        _ExploreView(
                          active: video.workspace == VideoWorkspace.explore,
                          // Back from the top of Explore returns to Library.
                          onExit: () => _switch(video, VideoWorkspace.player),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Inside PORTA's phone shell the shared bottom chrome already
          // shows the video mini-player above the dock.
          bottomNavigationBar: BottomChromeHost.hosted(context)
              ? null
              : const VideoMiniPlayer(),
        ),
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
        if (device != null && device.running) {
          messages.add(
            Text('Finding files on your device… ${device.count} found'),
          );
        }
        if (library.loading) {
          messages.add(const Text('Loading your videos…'));
        } else if (library.readingDetails) {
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
        if (messages.isEmpty) return const SizedBox.shrink();
        return Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (library.loading || (device?.running ?? false))
                const LinearProgressIndicator(minHeight: 2),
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
    required this.header,
    required this.chrome,
    required this.status,
  });

  final CollapsingHeaderController header;

  /// The shared bottom chrome when PORTA's phone shell shows it.
  final BottomChromeController? chrome;
  final Widget status;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView>
    with SingleTickerProviderStateMixin {
  static const _tabs = ['Videos', 'Playlists', 'Collections', 'Folders'];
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
    final behavior = ScrollConfiguration.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([library, video.store, library.library]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Scrolling down hides, in order: the title banner, the tabs, then
          // the collection chips and status line. The lists below only
          // scroll once the header is gone.
          CollapsingHeader(
            controller: widget.header,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BriskLibraryHeader(
                  title: 'Videos',
                  artwork: BriskArtwork.videos,
                  detail:
                      "${library.items.length} ${library.items.length == 1 ? 'video' : 'videos'}",
                  controller: _controller,
                  tabs: _tabs,
                  collections: [
                    for (final collection in VideoCollection.values)
                      ActionChip(
                        label: Text(collection.label),
                        onPressed: () =>
                            openVideoCollection(context, collection),
                      ),
                  ],
                ),
                if (MediaQuery.sizeOf(context).height >= 480) widget.status,
              ],
            ),
          ),
          Expanded(
            child: ScrollConfiguration(
              behavior: behavior.copyWith(
                physics: CollapsingHeaderPhysics(
                  header: widget.header,
                  chrome: widget.chrome,
                  parent: behavior.getScrollPhysics(context),
                ),
              ),
              child: TabBarView(
                controller: _controller,
                children: [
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
                  const VideoPlaylistsView(),
                  const VideoCollectionsView(),
                  // Grouped by storage; folders open inside Library.
                  StorageGroupedFolders(
                    storageKey: 'video-library-folders',
                    volumes: library.device?.volumeLocations ?? const {},
                    loaded: library.loaded,
                    emptyText: 'No video folders found yet.',
                    entries: [
                      for (final root in library.folders)
                        for (final folder in root.withItems)
                          (
                            name: folderNameOf(
                              folder.path,
                              fallback: folder.name,
                            ),
                            path: folder.path,
                            volume: folder.volume,
                            detail: plural(folder.items.length, 'video'),
                            open: () => _openFolder(context, folder.path),
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A folder from Library's Folders tab, as a video list inside Library.
/// Back returns to the Folders tab.
Future<void> _openFolder(BuildContext context, String path) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => _LibraryFolderPage(path: path)));

class _LibraryFolderPage extends StatelessWidget {
  const _LibraryFolderPage({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final library = VideoScope.of(context).loadedLibrary!;
    // Looked up on every change, so a refresh shows new files and a removed
    // folder (for example on an ejected SD card) says so.
    return ListenableBuilder(
      listenable: Listenable.merge([library, library.store]),
      builder: (context, _) {
        MediaFolder<VideoItem>? folder;
        for (final root in library.folders) {
          folder = root.find(path)?.last;
          if (folder != null) break;
        }
        return VideoPage(
          title: folder == null
              ? 'Folder'
              : folderNameOf(path, fallback: folder.name),
          body: folder == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('This folder is no longer available.'),
                  ),
                )
              : VideoListView(
                  key: ValueKey(path),
                  listKey: 'library-folder',
                  items: folder.items,
                  defaultSort: VideoSort.title,
                  emptyMessage: 'No videos in this folder.',
                  header: StorageFolderCaption(
                    path: path,
                    location: storageOf(
                      volume: folder.volume,
                      path: path,
                      volumes: library.device?.volumeLocations ?? const {},
                    ),
                  ),
                ),
        );
      },
    );
  }
}

// Explore -------------------------------------------------------------------------

const _allVideos = '\u0000all';

class _ExploreView extends StatefulWidget {
  const _ExploreView({required this.active, required this.onExit});

  /// Whether Explore is the visible view. A hidden Explore stays mounted in
  /// the IndexedStack, so it must not catch Back for Library.
  final bool active;

  /// Called by Back at the top of Explore.
  final VoidCallback onExit;

  @override
  State<_ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<_ExploreView> {
  String _query = '';
  bool _everywhere = false;
  bool _grid = false;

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
      listenable: Listenable.merge([library, video.store, library.library]),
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
        // Back moves up one folder at a time, then from the top of Explore
        // to Library. Only Back in Library leaves Videos.
        return PopScope(
          canPop: !widget.active,
          onPopInvokedWithResult: (popped, _) {
            if (popped) return;
            if (path == null || missing) {
              widget.onExit();
            } else {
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
              storageOf(
                volume: root.volume,
                path: root.path,
                volumes: library.device?.volumeLocations ?? const {},
              ).icon,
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
                    IconButton(
                      tooltip: _grid
                          ? 'Show folders as a list'
                          : 'Show folders as a grid',
                      icon: Icon(_grid ? Icons.view_list : Icons.grid_view),
                      onPressed: () => setState(() => _grid = !_grid),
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
                        width: 150,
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
                                  Icon(
                                    Icons.folder,
                                    color: colors.primary,
                                    size: 36,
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
                ListTile(
                  leading: Icon(Icons.folder, color: colors.primary),
                  title: Text(child.name),
                  subtitle: Text(plural(child.totalItems, 'video')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(video, child.path),
                ),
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
