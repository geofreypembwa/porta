import '../../../shared/brisk_artwork.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/bottom_chrome.dart';
import '../../../shared/collapsing_header.dart';

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../device_library/device_library.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';
import 'equalizer_screen.dart';
import 'audio_search_screen.dart';
import 'audio_settings_screen.dart';
import 'collection_screens.dart';
import 'mini_player.dart';
import 'now_playing_screen.dart';
import 'track_list_view.dart';

/// Opens the Audio workspace. [onDeviceSettings] opens PORTA's Library &
/// storage settings, where Android shared-storage access is managed.
const audioWorkspaceRoute = '/audio';

///
/// [workspace], when given, is the view Audio opens on. Home passes
/// [AudioWorkspace.player], so Audio always starts in the Library view.
Future<void> openAudioWorkspace(
  BuildContext context, {
  VoidCallback? onDeviceSettings,
  Widget Function(Widget)? wrap,
  AudioWorkspace? workspace,
}) {
  if (workspace != null) AudioScope.of(context).workspace = workspace;
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      settings: const RouteSettings(name: audioWorkspaceRoute),
      builder: (_) {
        final screen = AudioWorkspaceScreen(onDeviceSettings: onDeviceSettings);
        return wrap?.call(screen) ?? screen;
      },
    ),
  );
}

/// Shows [track]'s folder in Explore, returning to the open Audio workspace
/// or opening one.
void locateInExplore(BuildContext context, AudioTrack track) {
  final folder = track.folder;
  if (folder == null) return;
  final audio = AudioScope.of(context);
  audio
    ..workspace = AudioWorkspace.explore
    ..exploreFolder = folder;
  var found = false;
  Navigator.of(context).popUntil((route) {
    found = route.settings.name == audioWorkspaceRoute;
    return found || route.isFirst;
  });
  if (found) {
    audio.workspaceChanges.value++;
  } else {
    unawaited(openAudioWorkspace(context));
  }
}

/// Audio: Player for listening-oriented browsing and Explore for folders.
/// Both read the same library and drive the same controller, so switching
/// never interrupts playback.
class AudioWorkspaceScreen extends StatefulWidget {
  const AudioWorkspaceScreen({super.key, this.onDeviceSettings});

  final VoidCallback? onDeviceSettings;

  @override
  State<AudioWorkspaceScreen> createState() => _AudioWorkspaceScreenState();
}

class _AudioWorkspaceScreenState extends State<AudioWorkspaceScreen>
    with SingleTickerProviderStateMixin {
  bool _started = false;
  // Explore keeps the earlier binary collapse for its status line.
  final _collapse = ScrollCollapseTracker();
  // Player hides its banner, tabs and chips with the scroll, top first.
  late final _header = CollapsingHeaderController(this);

  AudioServices? _audio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _audio = AudioScope.of(context);
      _audio!.workspaceChanges.addListener(_external);
      unawaited(_audio!.loadedLibrary?.ensureLoaded());
    }
  }

  void _external() {
    if (!mounted) return;
    _header.show(animate: false);
    setState(_collapse.reset);
  }

  @override
  void dispose() {
    _audio?.workspaceChanges.removeListener(_external);
    _header.dispose();
    super.dispose();
  }

  void _select(AudioServices audio, AudioWorkspace workspace) {
    _header.show();
    setState(() {
      audio.workspace = workspace;
      _collapse.reset();
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (_audio?.workspace == AudioWorkspace.explore &&
        _collapse.handle(notification)) {
      setState(() {});
    }
    // A partly hidden header settles on the nearer end when the drag ends.
    if (notification is UserScrollNotification &&
        notification.metrics.axis == Axis.vertical &&
        notification.direction == ScrollDirection.idle) {
      _header.settle();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary;
    if (library == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final controller = audio.controller;
    return CallbackShortcuts(
      bindings: {
        for (final key in [LogicalKeyboardKey.keyF, LogicalKeyboardKey.keyK])
          SingleActivator(key, control: true): () => openAudioSearch(context),
        const SingleActivator(LogicalKeyboardKey.space, control: true): () =>
            unawaited(controller.togglePlay()),
        const SingleActivator(
          LogicalKeyboardKey.arrowRight,
          control: true,
        ): () =>
            unawaited(controller.next()),
        const SingleActivator(
          LogicalKeyboardKey.arrowLeft,
          control: true,
        ): () =>
            unawaited(controller.previous()),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final wide = bounds.maxWidth >= 1100;
            final animate = !MediaQuery.disableAnimationsOf(context);
            final duration = animate
                ? const Duration(milliseconds: 200)
                : Duration.zero;
            final content = NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedSize(
                    duration: duration,
                    alignment: Alignment.topCenter,
                    child:
                        _collapse.collapsed ||
                            audio.workspace == AudioWorkspace.player
                        ? const SizedBox(width: double.infinity)
                        : _LibraryStatus(
                            library: library,
                            onDeviceSettings: widget.onDeviceSettings,
                          ),
                  ),
                  Expanded(
                    child: IndexedStack(
                      index: audio.workspace.index,
                      children: [
                        _PlayerView(
                          header: _header,
                          chrome: BottomChromeHost.hosted(context)
                              ? BottomChromeScope.maybeOf(context)
                              : null,
                          status: _LibraryStatus(
                            library: library,
                            onDeviceSettings: widget.onDeviceSettings,
                          ),
                          onFolder: (path) {
                            audio.exploreFolder = path;
                            _select(audio, AudioWorkspace.explore);
                          },
                        ),
                        _ExploreView(
                          active: audio.workspace == AudioWorkspace.explore,
                          // Back from the top of Explore returns to Library.
                          onExit: () => _select(audio, AudioWorkspace.player),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            return Scaffold(
              appBar: briskLibraryBar(
                context,
                title: 'Audio',
                exploring: audio.workspace == AudioWorkspace.explore,
                onSearch: () => openAudioSearch(context),
                onSwitch: () => _select(
                  audio,
                  audio.workspace == AudioWorkspace.player
                      ? AudioWorkspace.explore
                      : AudioWorkspace.player,
                ),
                onSettings: () => _openSettings(context),
                actions: [_moreMenu(context, audio, library)],
              ),
              body: SafeArea(
                bottom: false,
                child: wide
                    ? ListenableBuilder(
                        listenable: audio.controller.current,
                        builder: (context, _) => Row(
                          children: [
                            Expanded(child: content),
                            if (controller.active) ...[
                              const VerticalDivider(width: 1),
                              const SizedBox(
                                width: 400,
                                child: NowPlayingScreen(embedded: true),
                              ),
                            ],
                          ],
                        ),
                      )
                    : content,
              ),
              // Inside PORTA's phone shell the shared bottom chrome already
              // shows the mini-player above the dock.
              bottomNavigationBar: wide || BottomChromeHost.hosted(context)
                  ? null
                  : const MiniPlayer(),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openSettings(BuildContext context) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              AudioSettingsScreen(onDeviceSettings: widget.onDeviceSettings),
        ),
      );

  Widget _moreMenu(
    BuildContext context,
    AudioServices audio,
    AudioLibrary library,
  ) => PopupMenuButton<String>(
    tooltip: 'More options',
    onSelected: (value) async {
      switch (value) {
        case 'equalizer':
          await openEqualizer(context);
        case 'refresh':
          await library.reload();
        case 'folder':
          await addMusicFolder(context);
        case 'now':
          await openNowPlaying(context);
      }
    },
    itemBuilder: (_) => [
      const PopupMenuItem(
        value: 'equalizer',
        child: Text('Equalizer & effects'),
      ),
      const PopupMenuItem(value: 'refresh', child: Text('Refresh library')),
      if (library.source == AudioLibrarySource.musicFolders)
        const PopupMenuItem(value: 'folder', child: Text('Add music folder')),
      if (audio.controller.active)
        const PopupMenuItem(value: 'now', child: Text('Open Now Playing')),
    ],
  );
}

/// Asks for a folder to include in the desktop audio library.
Future<void> addMusicFolder(BuildContext context) async {
  final audio = AudioScope.of(context);
  final path = await getDirectoryPath(confirmButtonText: 'Add folder');
  if (path == null || !context.mounted) return;
  final added = await runAudioAction(
    context,
    () => audio.store.addMusicFolder(path),
  );
  if (added) await audio.loadedLibrary?.reload();
}

class _LibraryStatus extends StatelessWidget {
  const _LibraryStatus({required this.library, this.onDeviceSettings});

  final AudioLibrary library;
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
            library.source == AudioLibrarySource.deviceIndex &&
            device?.access != DeviceAccess.granted;
        final noFolders =
            library.source == AudioLibrarySource.musicFolders &&
            library.store.musicFolders.isEmpty;
        if (noAccess || noFolders) {
          // One compact line, so it never crowds out the library.
          final VoidCallback? action = noFolders
              ? () => addMusicFolder(context)
              : onDeviceSettings != null &&
                    device?.access == DeviceAccess.limited
              ? onDeviceSettings
              : null;
          messages.add(
            Row(
              children: [
                Icon(Icons.info_outline, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    noFolders
                        ? 'Add a music folder to find your audio.'
                        : device?.access == DeviceAccess.unavailable
                        ? 'Showing audio opened or saved in PORTA.'
                        : 'Allow storage access to find all your audio.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (action != null)
                  TextButton(
                    onPressed: action,
                    child: Text(noFolders ? 'Add folder' : 'Allow'),
                  ),
              ],
            ),
          );
        }
        if (device != null && device.running) {
          messages.add(
            Text('Finding files on your device… ${device.count} found'),
          );
        }
        if (library.loading) {
          messages.add(const Text('Loading your audio library…'));
        } else if (library.readingTags) {
          messages.add(
            Text(
              'Reading tags · ${countLabel(library.pendingTags, 'file')} left',
            ),
          );
        }
        if (library.truncated) {
          messages.add(
            Text(
              'Showing the first ${AudioLibrary.maxTracks} audio files.',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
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

// Player ---------------------------------------------------------------------

class _PlayerView extends StatefulWidget {
  const _PlayerView({
    required this.header,
    required this.chrome,
    required this.status,
    required this.onFolder,
  });

  final CollapsingHeaderController header;

  /// The shared bottom chrome when PORTA's phone shell shows it.
  final BottomChromeController? chrome;
  final Widget status;
  final ValueChanged<String> onFolder;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView>
    with SingleTickerProviderStateMixin {
  static const _tabs = [
    'Tracks',
    'Albums',
    'Artists',
    'Playlists',
    'Genres',
    'Folders',
  ];
  late final TabController _controller;
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: _tabs.length, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_restored) return;
    _restored = true;
    // Restore the tab used earlier in this session and remember changes.
    final audio = AudioScope.of(context);
    _controller.index = audio.playerTab.clamp(0, _tabs.length - 1);
    _controller.addListener(() => audio.playerTab = _controller.index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary!;
    final behavior = ScrollConfiguration.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([library, audio.store, library.library]),
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Scrolling down hides, in order: the title banner, the category
          // tabs, then the collection chips and status line. The lists below
          // only scroll once the header is gone.
          CollapsingHeader(
            controller: widget.header,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BriskLibraryHeader(
                  title: 'Audio',
                  artwork: BriskArtwork.audio,
                  detail:
                      "${countLabel(library.tracks.length, 'track')} · ${countLabel(library.artists.length, 'artist')}",
                  controller: _controller,
                  tabs: _tabs,
                  collections: [
                    for (final collection in ListeningCollection.values)
                      ActionChip(
                        label: Text(collection.label),
                        onPressed: () => openCollection(context, collection),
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
                  TrackListView(
                    storageKey: 'tracks',
                    sortKey: 'tracks',
                    tracks: library.tracks,
                    emptyMessage: library.loaded
                        ? 'No audio found yet.'
                        : 'Loading your audio library…',
                    onOpenAlbum: (track) => openAlbumOf(context, track),
                    onOpenArtist: (track) => openArtistOf(context, track),
                  ),
                  _albums(context, audio, library),
                  library.artists.isEmpty
                      ? const _Empty(
                          'Artists appear when your audio has artist tags.',
                        )
                      : ArtistList(artists: library.artists),
                  const PlaylistsView(),
                  library.genres.isEmpty
                      ? const _Empty(
                          'Genres appear when your audio has genre tags.',
                        )
                      : GenreList(genres: library.genres),
                  BriskLibraryFolders(
                    folders: [
                      for (final folder in library.folders)
                        (
                          name: folder.name,
                          count: folder.totalTracks,
                          open: () => widget.onFolder(folder.path),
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

  Widget _albums(
    BuildContext context,
    AudioServices audio,
    AudioLibrary library,
  ) {
    final albumSort =
        AlbumSort.values.asNameMap()[audio.store.sortFor('albums')?.$1] ??
        AlbumSort.name;
    if (library.albums.isEmpty) {
      return const _Empty('Albums appear when your audio has album tags.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text(countLabel(library.albums.length, 'album'))),
              PopupMenuButton<AlbumSort>(
                tooltip: 'Sort albums: ${albumSort.label}',
                icon: const Icon(Icons.sort),
                initialValue: albumSort,
                // Saved, so the album order survives restarts.
                onSelected: (sort) => runAudioAction(
                  context,
                  () => audio.store.setSort('albums', sort.name, false),
                ),
                itemBuilder: (_) => [
                  for (final sort in AlbumSort.values)
                    PopupMenuItem(value: sort, child: Text(sort.label)),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: AlbumGrid(
            storageKey: 'albums',
            albums: sortAlbums(library.albums, albumSort, audio.store),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );
}

// Explore --------------------------------------------------------------------

const _allAudio = '\u0000all';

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
  bool _searchEverywhere = false;
  bool _grid = false;

  void _open(AudioServices audio, String? path) => setState(() {
    audio.exploreFolder = path;
    _query = '';
    _searchEverywhere = false;
  });

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary!;
    return ListenableBuilder(
      listenable: Listenable.merge([library, audio.store, library.library]),
      builder: (context, _) {
        final roots = library.folders;
        final path = audio.exploreFolder;
        final chain = path == null || path == _allAudio
            ? const <AudioFolder>[]
            : _chain(roots, path);
        // A folder that disappeared, for example on a removed SD card,
        // returns Explore to its start.
        final missing = path != null && path != _allAudio && chain.isEmpty;
        // Back moves up one folder at a time, then from the top of Explore
        // to Library. Only Back in Library leaves Audio.
        return PopScope(
          canPop: !widget.active,
          onPopInvokedWithResult: (popped, _) {
            if (popped) return;
            if (path == null || missing) {
              widget.onExit();
            } else {
              _open(
                audio,
                chain.length > 1 ? chain[chain.length - 2].path : null,
              );
            }
          },
          child: path == null || missing
              ? _home(context, audio, library, roots)
              : path == _allAudio
              ? _all(context, audio, library)
              : _folder(context, audio, library, chain),
        );
      },
    );
  }

  /// The folders from a root down to [path], or empty when it is not found.
  List<AudioFolder> _chain(List<AudioFolder> roots, String path) {
    for (final root in roots) {
      final found = _find(root, path);
      if (found != null) return found;
    }
    return const [];
  }

  List<AudioFolder>? _find(AudioFolder folder, String path) {
    if (folder.path == path) return [folder];
    if (!path.startsWith(folder.path) && folder.path.isNotEmpty) return null;
    for (final child in folder.folders) {
      final found = _find(child, path);
      if (found != null) return [folder, ...found];
    }
    return null;
  }

  Widget _home(
    BuildContext context,
    AudioServices audio,
    AudioLibrary library,
    List<AudioFolder> roots,
  ) {
    final saved = library.tracks.where((track) => track.folder == null).length;
    return ListView(
      key: const PageStorageKey('explore-home'),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const BriskExploreHeading(title: 'audio'),
        ListTile(
          leading: const Icon(Icons.library_music_outlined),
          title: const Text('All audio files'),
          subtitle: Text(countLabel(library.tracks.length, 'file')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(audio, _allAudio),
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
                  ? 'No audio folders found yet.'
                  : 'Loading your audio library…',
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
              '${countLabel(root.totalTracks, 'audio file')} · ${root.path}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(audio, root.path),
          ),
        if (saved > 0)
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: const Text('Saved in PORTA'),
            subtitle: Text(
              '${countLabel(saved, 'file')} opened or saved without a folder',
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => AudioPage(
                  title: 'Saved in PORTA',
                  body: TrackListView(
                    storageKey: 'explore-saved',
                    sortKey: 'explore',
                    style: TrackRowStyle.file,
                    initialSort: TrackSort.filename,
                    tracks: [
                      for (final track in library.tracks)
                        if (track.folder == null) track,
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _all(BuildContext context, AudioServices audio, AudioLibrary library) {
    final tracks = _query.trim().isEmpty
        ? library.tracks
        : library.search(_query);
    return TrackListView(
      storageKey: 'explore-all',
      sortKey: 'explore',
      style: TrackRowStyle.file,
      initialSort: TrackSort.filename,
      sorts: _fileSorts,
      tracks: tracks,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _breadcrumbs(context, audio, const [], label: 'All audio files'),
          _searchField('Search all audio'),
        ],
      ),
    );
  }

  static const _fileSorts = [
    TrackSort.filename,
    TrackSort.modified,
    TrackSort.size,
    TrackSort.duration,
    TrackSort.format,
    TrackSort.title,
  ];

  Widget _folder(
    BuildContext context,
    AudioServices audio,
    AudioLibrary library,
    List<AudioFolder> chain,
  ) {
    final folder = chain.last;
    final searching = _query.trim().isNotEmpty;
    final tracks = searching
        ? library.search(
            _query,
            within: _searchEverywhere ? null : _descendants(folder),
          )
        : folder.tracks;
    final colors = Theme.of(context).colorScheme;
    return TrackListView(
      key: ValueKey(folder.path),
      storageKey: 'explore:${folder.path}',
      sortKey: 'explore',
      style: TrackRowStyle.file,
      initialSort: TrackSort.filename,
      sorts: _fileSorts,
      tracks: tracks,
      emptyMessage: searching
          ? 'No audio matches your search.'
          : 'No audio files directly in this folder.',
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _breadcrumbs(context, audio, chain),
          _searchField('Search in ${folder.name}'),
          if (searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    _searchEverywhere
                        ? 'Searching all indexed audio.'
                        : 'Searching this folder and its subfolders.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                  FilterChip(
                    label: const Text('All audio'),
                    selected: _searchEverywhere,
                    onSelected: (value) =>
                        setState(() => _searchEverywhere = value),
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
                          countLabel(folder.folders.length, 'folder'),
                        countLabel(folder.tracks.length, 'audio file'),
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
                            onTap: () => _open(audio, child.path),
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
                                    countLabel(child.totalTracks, 'file'),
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
                  subtitle: Text(countLabel(child.totalTracks, 'audio file')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(audio, child.path),
                ),
          ],
        ],
      ),
    );
  }

  List<AudioTrack> _descendants(AudioFolder folder) => [
    ...folder.tracks,
    for (final child in folder.folders) ..._descendants(child),
  ];

  Widget _searchField(String hint) => Padding(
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
    AudioServices audio,
    List<AudioFolder> chain, {
    String? label,
  }) {
    final colors = Theme.of(context).colorScheme;
    final crumbs = <(String, String?)>[
      ('Explore', null),
      for (final folder in chain) (folder.name, folder.path),
      if (label != null) (label, _allAudio),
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
                  : () => _open(audio, path),
              child: Text(name),
            ),
          ],
        ],
      ),
    );
  }
}
