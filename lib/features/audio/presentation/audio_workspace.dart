import '../../../shared/brisk_artwork.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/dock_insets.dart';

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/porta_page_route.dart';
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

Future<void> openAudioWorkspace(
  BuildContext context, {
  VoidCallback? onDeviceSettings,
  Widget Function(Widget)? wrap,
}) => Navigator.of(context).push<void>(
  PortaPageRoute(
    settings: const RouteSettings(name: audioWorkspaceRoute),
    builder: (_) {
      final screen = AudioWorkspaceScreen(onDeviceSettings: onDeviceSettings);
      return wrap?.call(screen) ?? screen;
    },
  ),
);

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

class _AudioWorkspaceScreenState extends State<AudioWorkspaceScreen> {
  bool _started = false;
  final _selectionBack = AudioBackController();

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
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _audio?.workspaceChanges.removeListener(_external);
    _selectionBack.dispose();
    super.dispose();
  }

  void _select(AudioServices audio, AudioWorkspace workspace) => setState(() {
    audio.workspace = workspace;
    _selectionBack.value = null;
  });

  void _handleBack(AudioServices audio, AudioLibrary library) {
    if (_selectionBack.value case final clearSelection?) {
      clearSelection();
      return;
    }
    if (audio.workspace != AudioWorkspace.explore) return;
    final path = audio.exploreFolder;
    if (path != null && path != _allAudio) {
      final chain = _audioFolderChain(library.folders, path);
      if (chain.length > 1) {
        setState(() {
          audio.exploreFolder = chain[chain.length - 2].path;
          audio.workspaceChanges.value++;
        });
        return;
      }
      if (chain.isNotEmpty) {
        setState(() {
          audio.exploreFolder = null;
          audio.workspaceChanges.value++;
        });
        return;
      }
    } else if (path == _allAudio) {
      setState(() {
        audio.exploreFolder = null;
        audio.workspaceChanges.value++;
      });
      return;
    }
    _select(audio, AudioWorkspace.player);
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
            final exploring = audio.workspace == AudioWorkspace.explore;
            final status = _LibraryStatus(
              library: library,
              onDeviceSettings: widget.onDeviceSettings,
            );
            final content = AudioBackHost(
              selectionBack: _selectionBack,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (exploring) status,
                  Expanded(
                    child: IndexedStack(
                      index: audio.workspace.index,
                      children: [
                        _PlayerView(active: !exploring, status: status),
                        _ExploreView(active: exploring),
                      ],
                    ),
                  ),
                ],
              ),
            );
            return ListenableBuilder(
              listenable: _selectionBack,
              builder: (context, _) => PopScope(
                canPop: !exploring && _selectionBack.value == null,
                onPopInvokedWithResult: (popped, _) {
                  if (!popped) _handleBack(audio, library);
                },
                child: Scaffold(
                  extendBody: !wide,
                  appBar: briskLibraryBar(
                    context,
                    title: 'Audio',
                    exploring: exploring,
                    onSearch: () => openAudioSearch(context),
                    onSwitch: () => _select(
                      audio,
                      exploring
                          ? AudioWorkspace.player
                          : AudioWorkspace.explore,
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
                  bottomNavigationBar: wide ? null : const MiniPlayer(),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openSettings(BuildContext context) =>
      Navigator.of(context).push<void>(
        PortaPageRoute(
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
        if (library.unavailableMusicFolders.isNotEmpty) {
          messages.add(
            Text(
              '${countLabel(library.unavailableMusicFolders.length, 'music folder')} '
              'could not be read. Reconnect it or remove it in Audio settings.',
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
  const _PlayerView({required this.active, required this.status});

  final bool active;
  final Widget status;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView>
    with TickerProviderStateMixin {
  static const _tabs = [
    'Tracks',
    'Albums',
    'Artists',
    'Playlists',
    'Genres',
    'Folders',
  ];
  late final TabController _controller;
  late final AnimationController _headerController;
  final _nestedKey = GlobalKey<NestedScrollViewState>();
  ScrollController? _outerController;
  bool _headerVisible = true;
  bool _heroHidden = false;
  bool _wasCurrent = true;
  double _innerTravel = 0;
  int _lastTab = 0;
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: _tabs.length, vsync: this);
    _headerController = AnimationController(vsync: this, value: 1);
    WidgetsBinding.instance.addPostFrameCallback((_) => _attachOuterScroll());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (!_wasCurrent && isCurrent) {
      _innerTravel = 0;
      _setHeaderVisible(true);
    }
    _wasCurrent = isCurrent;
    if (_restored) return;
    _restored = true;
    // Restore the tab used earlier in this session and remember changes.
    final audio = AudioScope.of(context);
    _lastTab = audio.playerTab.clamp(0, _tabs.length - 1);
    _controller.index = _lastTab;
    _controller.addListener(() {
      audio.playerTab = _controller.index;
      if (_controller.index != _lastTab) {
        _lastTab = _controller.index;
        _innerTravel = 0;
        _setHeaderVisible(true);
      }
    });
  }

  @override
  void dispose() {
    _outerController?.removeListener(_syncHeroState);
    _controller.dispose();
    _headerController.dispose();
    super.dispose();
  }

  void _attachOuterScroll() {
    final outer = _nestedKey.currentState?.outerController;
    if (outer == null || identical(outer, _outerController) || !mounted) return;
    _outerController?.removeListener(_syncHeroState);
    _outerController = outer..addListener(_syncHeroState);
    _syncHeroState();
  }

  void _syncHeroState() {
    final outer = _outerController;
    if (outer == null || !outer.hasClients || !mounted) return;
    final position = outer.position;
    final hidden =
        position.maxScrollExtent > 0 &&
        position.pixels >= position.maxScrollExtent - 1;
    if (hidden != _heroHidden) {
      setState(() => _heroHidden = hidden);
    }
  }

  void _setHeaderVisible(bool visible) {
    if (_headerVisible == visible) return;
    _headerVisible = visible;
    final animate = !MediaQuery.disableAnimationsOf(context);
    _headerController.animateTo(
      visible ? 1 : 0,
      duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  bool _onTabScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification.metrics.maxScrollExtent < 120) {
      _innerTravel = 0;
      _setHeaderVisible(true);
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0;
      if (delta == 0) return false;
      if (delta.sign != _innerTravel.sign) _innerTravel = 0;
      _innerTravel += delta;
      if (_innerTravel > 20 && notification.metrics.pixels > 0) {
        _setHeaderVisible(false);
      } else if (_innerTravel < -16 || notification.metrics.pixels <= 0) {
        _setHeaderVisible(true);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary!;
    final tall =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom >=
        480;
    return ListenableBuilder(
      listenable: Listenable.merge([
        library,
        audio.store,
        library.library,
        ?library.device,
      ]),
      builder: (context, _) {
        // Computed here, so it follows the library as it loads or refreshes.
        final detail =
            "${countLabel(library.tracks.length, 'track')} · ${countLabel(library.artists.length, 'artist')}";
        return NestedScrollView(
          key: _nestedKey,
          floatHeaderSlivers: false,
          headerSliverBuilder: (context, _) => [
            // Only the artwork hero sits in the outer header so scrolling back
            // up mid-list reveals categories/filters while keeping hero
            // off-screen until the top is reached.
            if (tall)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
                  child: BriskWorkspaceBanner(
                    title: 'Audio',
                    detail: '$detail on this device',
                    artwork: BriskArtwork.audio,
                    minHeight: 58,
                    verticalPadding: 8,
                  ),
                ),
              ),
          ],
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AnimatedBuilder(
                animation: _headerController,
                builder: (context, child) {
                  final factor = _headerController.value;
                  return ClipRect(
                    child: Offstage(
                      offstage: !_headerVisible && factor == 0,
                      child: IgnorePointer(
                        ignoring: !_headerVisible && factor == 0,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          heightFactor: factor,
                          child: Opacity(
                            opacity: factor.clamp(0.0, 1.0),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      BriskLibraryHeader(
                        title: 'Audio',
                        artwork: BriskArtwork.audio,
                        detail: detail,
                        controller: _controller,
                        tabs: _tabs,
                        showBanner: false,
                        showDetailStrip: _heroHidden,
                        collections: [
                          for (final collection in ListeningCollection.values)
                            ActionChip(
                              label: Text(collection.label),
                              onPressed: () =>
                                  openCollection(context, collection),
                            ),
                        ],
                      ),
                      if (tall) widget.status,
                    ],
                  ),
                ),
              ),
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onTabScroll,
                  // Pulling a list down while it is at the top refreshes the
                  // library, like "Refresh library" in the menu. Only vertical
                  // scrolling counts, so swiping between the tabs does not.
                  child: RefreshIndicator(
                    notificationPredicate: (notification) =>
                        notification.metrics.axis == Axis.vertical,
                    onRefresh: () async {
                      if (!library.loading) await library.reload();
                    },
                    child: TabBarView(
                      controller: _controller,
                      children: [
                        TrackListView(
                          storageKey: 'tracks',
                          sortKey: 'tracks',
                          queueSourceLabel: 'All tracks',
                          tracks: library.tracks,
                          usePrimaryScroll: true,
                          active: widget.active,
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
                        _StorageFoldersTab(
                          library: library,
                          sections: library.storageFolders,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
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
    final animate = !MediaQuery.disableAnimationsOf(context);
    return AlbumGrid(
      storageKey: 'albums',
      albums: sortAlbums(library.albums, albumSort, audio.store),
      headerSliver: SliverFloatingHeader(
        animationStyle: animate
            ? const AnimationStyle(duration: Duration(milliseconds: 200))
            : AnimationStyle.noAnimation,
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(countLabel(library.albums.length, 'album')),
                ),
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
        ),
      ),
    );
  }
}

class _StorageFoldersTab extends StatelessWidget {
  const _StorageFoldersTab({required this.library, required this.sections});

  final AudioLibrary library;
  final List<AudioStorageFolderSection> sections;

  @override
  Widget build(BuildContext context) {
    final dockInset = bottomOverlayClearance(context);
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final savedTracks = [
      for (final track in library.tracks)
        if (track.folder == null) track,
    ];
    if (sections.isEmpty && savedTracks.isEmpty) {
      return _Empty(
        library.loaded
            ? 'No music folders found yet.'
            : 'Loading your audio folders…',
      );
    }
    return CustomScrollView(
      key: const PageStorageKey('folders'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, 24 + dockInset),
          sliver: SliverList.list(
            children: [
              for (final section in sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                  child: Row(
                    children: [
                      Icon(
                        switch (section.kind) {
                          StorageVolumeKind.internal =>
                            Icons.phone_android_outlined,
                          StorageVolumeKind.sdCard => Icons.sd_card_outlined,
                          StorageVolumeKind.connected => Icons.usb_outlined,
                          null => Icons.folder_outlined,
                        },
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(section.label, style: text.titleMedium),
                      ),
                      Text(
                        countLabel(section.folders.length, 'folder'),
                        style: text.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                for (final folder in section.folders)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        folder.relativePath == folder.name
                            ? countLabel(folder.trackCount, 'track')
                            : '${countLabel(folder.trackCount, 'track')} · ${folder.relativePath}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => openAudioFolder(
                        context,
                        folder,
                        storageLabel: section.label,
                      ),
                    ),
                  ),
              ],
              if (savedTracks.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bookmark_outline,
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Saved in PORTA', style: text.titleMedium),
                      ),
                    ],
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: const Text('Saved tracks'),
                    subtitle: Text(countLabel(savedTracks.length, 'track')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => AudioPage(
                          title: 'Saved in PORTA',
                          body: TrackListView(
                            storageKey: 'library-saved-tracks',
                            sortKey: 'library-saved-tracks',
                            queueSourceLabel: 'Saved in PORTA',
                            tracks: savedTracks,
                            onOpenAlbum: (track) => openAlbumOf(context, track),
                            onOpenArtist: (track) =>
                                openArtistOf(context, track),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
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
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(message, textAlign: TextAlign.center),
          ),
        ),
      ),
    ],
  );
}

// Explore --------------------------------------------------------------------

const _allAudio = '\u0000all';

List<AudioFolder> _audioFolderChain(List<AudioFolder> roots, String path) {
  List<AudioFolder>? find(AudioFolder folder) {
    if (folder.path == path) return [folder];
    if (!path.startsWith(folder.path) && folder.path.isNotEmpty) return null;
    for (final child in folder.folders) {
      final found = find(child);
      if (found != null) return [folder, ...found];
    }
    return null;
  }

  for (final root in roots) {
    final found = find(root);
    if (found != null) return found;
  }
  return const [];
}

class _ExploreView extends StatefulWidget {
  const _ExploreView({required this.active});

  final bool active;

  @override
  State<_ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<_ExploreView> {
  String _query = '';
  bool _searchEverywhere = false;
  bool _grid = false;
  String? _lastPath;

  void _open(AudioServices audio, String? path) => setState(() {
    audio.exploreFolder = path;
    _lastPath = path;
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
        if (path != _lastPath) {
          _lastPath = path;
          _query = '';
          _searchEverywhere = false;
        }
        final chain = path == null || path == _allAudio
            ? const <AudioFolder>[]
            : _audioFolderChain(roots, path);
        // A folder that disappeared, for example on a removed SD card,
        // returns Explore to its start.
        final missing = path != null && path != _allAudio && chain.isEmpty;
        return path == null || missing
            ? _home(context, audio, library, roots)
            : path == _allAudio
            ? _all(context, audio, library)
            : _folder(context, audio, library, chain);
      },
    );
  }

  Widget _home(
    BuildContext context,
    AudioServices audio,
    AudioLibrary library,
    List<AudioFolder> roots,
  ) {
    final dockInset = bottomOverlayClearance(context);
    final saved = library.tracks.where((track) => track.folder == null).length;
    return ListView(
      key: const PageStorageKey('explore-home'),
      padding: EdgeInsets.only(bottom: 24 + dockInset),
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
                    queueSourceLabel: 'Saved in PORTA',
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
      queueSourceLabel: 'All audio files',
      style: TrackRowStyle.file,
      initialSort: TrackSort.filename,
      sorts: _fileSorts,
      tracks: tracks,
      active: widget.active,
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
      queueSourceLabel: folder.name,
      style: TrackRowStyle.file,
      initialSort: TrackSort.filename,
      sorts: _fileSorts,
      tracks: tracks,
      active: widget.active,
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
