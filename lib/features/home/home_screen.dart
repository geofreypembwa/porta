import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show getDirectoryPath;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../../shared/back_steps.dart';
import '../../shared/list_notice.dart';
import '../../shared/porta_page_route.dart';
import '../audio/audio_services.dart';
import '../audio/domain/duplicates.dart';
import '../audio/presentation/audio_workspace.dart';
import '../audio/presentation/duplicates_screen.dart';
import '../audio/presentation/mini_player.dart';
import '../bin/bin_item.dart';
import '../bin/bin_screen.dart';
import '../cleanup/clean_up_data.dart';
import '../cleanup/clean_up_home.dart';
import '../cleanup/smaller_copy.dart';
import '../continue/continue_actions.dart';
import '../continue/continue_screen.dart';
import '../device_library/device_library.dart';
import '../device_library/device_library_screen.dart';
import '../documents/document_services.dart';
import '../documents/presentation/documents_workspace.dart';
import '../files/file_access.dart';
import '../files/file_actions.dart';
import '../files/file_details.dart';
import '../files/file_route_message.dart';
import '../files/file_router.dart';
import '../files/system_file_picker.dart';
import '../files/viewer_for.dart';
import '../gallery/presentation/gallery_screen.dart';
import '../haven/haven_scope.dart';
import '../haven/haven_screen.dart';
import '../images/image_services.dart';
import '../images/images_workspace.dart';
import '../images/presentation/image_settings_screen.dart';
import '../library/folder_browser.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import '../search/search_history.dart';
import '../settings/library_folders_screen.dart';
import '../settings/settings_host.dart';
import '../settings/settings_screen.dart';
import '../video/domain/cleanup.dart';
import '../video/domain/video_item.dart' show WatchState;
import '../video/presentation/video_mini_player.dart';
import '../video/presentation/video_player_screen.dart';
import '../video/presentation/video_tools.dart';
import '../video/presentation/video_workspace.dart';
import '../video/video_services.dart';
import '../viewers/viewer_chrome.dart';
import 'browse_page.dart';
import 'home_data.dart';
import 'home_page.dart';
import 'more_page.dart';
import 'porta_sidebar.dart';
import 'premium_dock.dart';
import 'recent_page.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.pickFile,
    required this.pickFiles,
    this.takeExternalFile,
    required this.library,
  });

  final Future<SelectedFile?> Function() pickFile;
  final Future<List<LibraryFile>> Function() pickFiles;
  final Future<SelectedFile?> Function()? takeExternalFile;
  final LocalLibrary library;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final _deviceLibrary = DeviceLibrary(android: Platform.isAndroid);
  StreamSubscription<void>? _volumeChanges;
  bool _opening = false;
  bool _askedStorage = false;

  bool _sharedWaiting = false;
  bool _choosingBatch = false;
  bool _dockVisible = true;
  final _dockScroll = DockScrollVisibility();

  /// The room the floating navigation takes now, for messages to clear.
  double _dockInset = 0;
  Listenable? _players;
  final _tabHistory = [0];
  final _searchHistory = SearchHistory();
  int get _tab => _tabHistory.last;

  Future<void> _openFile({
    Future<SelectedFile?> Function()? source,
    bool fromLibrary = false,
    FileDetails? savedDetails,
    Uri? saved,
  }) async {
    if (_opening) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    bool pickerFailed = !fromLibrary;
    setState(() => _opening = true);
    SelectedFile? selection;
    var holding = true;
    // Nothing else opens while a file is being chosen and read; once it is on
    // screen, one sent from another app opens on top of it.
    void done() {
      if (!holding || !mounted) return;
      holding = false;
      setState(() => _opening = false);
      if (_sharedWaiting) {
        _sharedWaiting = false;
        _openShared();
      }
    }

    try {
      final selected = selection = await (source ?? widget.pickFile)();
      pickerFailed = false;
      if (selected == null && savedDetails != null && mounted) {
        final listed = widget.library.recent.any(
          (file) => file.reference == saved,
        );
        if (listed) {
          _notify(
            'This file cannot be opened right now.',
            recover: () =>
                unawaited(_manage(() => widget.library.removeRecent(saved!))),
            recoveryLabel: 'Remove',
          );
        } else {
          _notify(savedFileErrorMessage, recover: _openFile);
        }
      }
      if (mounted && selected != null) {
        final route = await routeFile(selected);
        if (!mounted) return;
        final viewer = viewerFor(route, selected, widget.pickFile);
        final reference = selected.reference;
        // Documents keeps its own Recently opened, separate from Recent. The
        // viewer's reading tracker adds a document once it has stayed open.
        if (reference != null &&
            widget.library.rememberRecent &&
            route is! MetadataRoute &&
            route is! OfficeProblemRoute) {
          await _manage(
            () =>
                widget.library.record(LibraryFile(reference, selected.details)),
          );
        }
        if (!mounted) return;
        if (viewer == null) {
          final message = fileRouteMessage(selected.details, route);
          _notify(
            message,
            recover: () => _showSelectionDetails(selected.details, message),
            recoveryLabel: 'Details',
          );
        }
        if (viewer != null) {
          // Video pauses music through the shared media coordinator when it
          // starts, so no pause is needed here. A video under the new screen
          // would be left playing with no way to reach it, so that one pauses.
          if (VideoPlayerScreen.isOpen) await _video.playback.pause();
          if (!mounted) return;
          final navigator = Navigator.of(context);
          final page = MaterialPageRoute<void>(
            builder: (_) => CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  navigator.maybePop();
                },
              },
              child: Focus(autofocus: true, child: viewer),
            ),
          );
          final shown = navigator.push(page);
          done();
          await shown;
          // Closed: nothing new while this one is being let go of.
          if (mounted && !_opening) {
            holding = true;
            setState(() => _opening = true);
          }
          await page.completed;
        }
      }
    } on Exception {
      if (mounted) {
        final message = pickerFailed
            ? pickerErrorMessage
            : openFileErrorMessage;
        _notify(
          message,
          recover: pickerFailed ? () => _openFile(source: source) : _openFile,
          recoveryLabel: pickerFailed ? 'Try again' : 'Choose file',
        );
      }
    } finally {
      _images.clearGallery();
      try {
        await selection?.releaseSelection?.call();
      } on Exception {
        _notify('PORTA couldn’t finish closing this file.');
      } finally {
        done();
      }
    }
  }

  late final AudioServices _audio;
  late final VideoServices _video;
  late final DocumentServices _documents;
  late final ImageServices _images;
  late final HomeData _homeData;
  bool _audioReady = false;
  bool _deviceWasRunning = false;
  DeviceAccess? _deviceAccess;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_audioReady) return;
    _audioReady = true;
    _audio = AudioScope.of(context);
    _players = Listenable.merge([
      _audio.controller,
      VideoScope.maybeOf(context)?.playback,
    ])..addListener(_keepDockForPlayer);
    if (Platform.isAndroid) _audio.bin.device = _deviceLibrary;
    // The audio library is built from PORTA's own sources, including the
    // device index owned by this screen.
    _audio.library(
      library: widget.library,
      device: Platform.isAndroid ? _deviceLibrary : null,
    );
    _video = VideoScope.of(context);
    _video.library(
      library: widget.library,
      device: Platform.isAndroid ? _deviceLibrary : null,
    );
    _documents = DocumentScope.of(context);
    _documents.library(
      library: widget.library,
      device: Platform.isAndroid ? _deviceLibrary : null,
    );
    _images = ImageScope.of(context)..onLocate = _locate;
    // Folders offer the same file menu as every other list.
    BrowserFolderPage.fileMenu = (context, file, changed) => showFileActions(
      context,
      file,
      _actionHostWith(() {
        _reloadLibraries();
        changed();
      }),
    );
    _images.library(
      library: widget.library,
      device: Platform.isAndroid ? _deviceLibrary : null,
    );
    _homeData = HomeData(
      library: widget.library,
      audio: _audio,
      video: _video,
      documents: _documents,
      images: _images,
      device: Platform.isAndroid ? _deviceLibrary : null,
    );
    ContinueHost.actions = _continuing;
    _deviceLibrary.addListener(_deviceChanged);
    // Counts for Home come from the device index on Android. Elsewhere the
    // libraries load once, after the first frame, so start-up is not delayed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_homeData.loadCounts());
      // Files deleted more than a month ago leave the bin for good.
      unawaited(_audio.bin.purgeExpired());
    });
  }

  /// Refreshes loaded Audio and Video libraries when a device scan finishes
  /// or access changes. Neither starts a full device rescan by itself.
  void _deviceChanged() {
    final finished = _deviceWasRunning && !_deviceLibrary.running;
    final accessChanged = _deviceAccess != _deviceLibrary.access;
    _deviceWasRunning = _deviceLibrary.running;
    _deviceAccess = _deviceLibrary.access;
    if (!finished && !accessChanged) return;
    final audio = _audio.loadedLibrary;
    if (audio != null && audio.loaded) unawaited(audio.reload());
    final video = _video.loadedLibrary;
    if (video != null && video.loaded) unawaited(video.reload());
    final documents = _documents.loadedLibrary;
    if (documents != null && documents.loaded) unawaited(documents.reload());
    final images = _images.loadedLibrary;
    if (images != null && images.loaded) unawaited(images.reload());
  }

  @override
  void initState() {
    super.initState();
    _dockScroll.addListener(_onDockScrollChanged);
    listenForSharedFiles(_openShared);
    if (Platform.isAndroid) {
      WidgetsBinding.instance.addObserver(this);
      _volumeChanges = storageVolumeChanges.listen((_) {
        unawaited(_deviceLibrary.sync(autoStart: true));
      });
      // Once Android has said what access PORTA has, ask for All files access
      // in PORTA's own words if it is not on yet (once per start).
      unawaited(
        _deviceLibrary.sync(autoStart: true).then((_) => _askStorage()),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openShared();
    });
  }

  Future<void> _askStorage() async {
    if (!mounted || _askedStorage) return;
    _askedStorage = true;
    await askForStorageAccess(context, _deviceLibrary, widget.library);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_deviceLibrary.sync(autoStart: true));
    }
  }

  @override
  void dispose() {
    ContinueHost.actions = null;
    if (Platform.isAndroid) WidgetsBinding.instance.removeObserver(this);
    unawaited(_volumeChanges?.cancel());
    _deviceLibrary.removeListener(_deviceChanged);
    _deviceLibrary.dispose();
    _dockScroll.dispose();
    _players?.removeListener(_keepDockForPlayer);
    listenForSharedFiles(null);
    super.dispose();
  }

  void _onDockScrollChanged() {
    if (mounted && _dockVisible != _dockScroll.visible) {
      setState(() => _dockVisible = _dockScroll.visible);
    }
  }

  void _openShared() {
    if (!Platform.isAndroid && widget.takeExternalFile == null) return;
    if (_opening || _choosingBatch) {
      _sharedWaiting = true;
      return;
    }
    _openFile(
      source: widget.takeExternalFile ?? takeSharedFile,
      fromLibrary: true,
    );
  }

  Future<void> _openSaved(LibraryFile file) => _openFile(
    source: () async {
      // On a computer a path reopens whether or not anything is there.
      final uri = file.reference;
      if (uri.scheme == 'file' && !await File.fromUri(uri).exists()) {
        return null;
      }
      return reopenFile(uri, file.details);
    },
    saved: file.reference,
    fromLibrary: true,
    savedDetails: file.details,
  );

  void _selectTab(int index) {
    if (_tab == index) return;
    setState(() {
      _dockVisible = true;
      _dockScroll.show();
      if (index == 0) {
        _tabHistory.removeRange(1, _tabHistory.length);
      } else {
        _tabHistory.remove(index);
        _tabHistory.add(index);
      }
    });
  }

  /// Whether a mini player is showing below the lists.
  bool get _playerShown {
    final video = VideoScope.maybeOf(context);
    return _audio.controller.track != null ||
        (video != null &&
            !video.store.settings.miniFloating &&
            video.playback.item != null);
  }

  /// With a mini player on screen the navigation stays: were it to hide, the
  /// player would slide into its place, and a tap meant for Browse would open
  /// the player.
  void _keepDockForPlayer() {
    if (mounted && !_dockVisible && _playerShown) _dockScroll.show();
  }

  bool _handleDockScroll(ScrollNotification notification, int tab) {
    if (tab == 0 || _playerShown) return false;
    _dockScroll.handle(notification);
    return false;
  }

  void _showSelectionDetails(FileDetails details, String message) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(details.name, style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 8),
            FileFacts(details),
            const SizedBox(height: 8),
            Text(message),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () {
                  Navigator.of(sheet).pop();
                  _openFile();
                },
                child: const Text('Choose file'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _notify(
    String message, {
    VoidCallback? recover,
    String recoveryLabel = 'Choose file',
  }) {
    if (!mounted) return;
    if (recover == null) {
      showMessage(context, message);
    } else {
      offerMessage(
        context,
        message,
        action: recoveryLabel,
        onPressed: recover,
        // Above the floating navigation, not over it.
        margin: _dockInset == 0
            ? null
            : EdgeInsets.fromLTRB(16, 0, 16, _dockInset),
      );
    }
  }

  Future<void> _manage(Future<void> Function() operation) async {
    try {
      await operation();
    } on LibraryLimit {
      _notify('This list is full, or the name is already in use.');
    } on LibraryFailure catch (error) {
      _notify(error.message);
    }
  }

  FileActionHost get _actionHost => _actionHostWith(_reloadLibraries);

  FileActionHost _actionHostWith(VoidCallback onChanged) => FileActionHost(
    library: widget.library,
    bin: _audio.bin,
    onOpen: _openSaved,
    onLocate: _locate,
    onChanged: onChanged,
  );

  /// Reloads every category library after PORTA renamed, moved or deleted
  /// files, so lists stop showing the old names.
  void _reloadLibraries() {
    unawaited(_audio.loadedLibrary?.reload());
    unawaited(_video.loadedLibrary?.reload());
    unawaited(_documents.loadedLibrary?.reload());
    unawaited(_images.loadedLibrary?.reload());
  }

  /// Opens the folder that holds [file], when PORTA knows it.
  void _locate(LibraryFile file) {
    if (file.reference.scheme != 'file') {
      _notify(
        'This file was opened through the system picker, so PORTA does not know its folder.',
      );
      return;
    }
    final folder = File.fromUri(file.reference).parent;
    final name = folder.uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    unawaited(
      openBrowserFolder(
        context,
        [
          BrowserEntry(
            LibraryFile(folder.uri, FileDetails(name: name ?? folder.path)),
            directory: true,
          ),
        ],
        _openSaved,
        _batchActions,
      ),
    );
  }

  Future<bool> _batchActions(List<LibraryFile> files) =>
      showBatchActions(context, files, _actionHost);

  Future<void> _pickBatch() async {
    if (_opening || _choosingBatch) return;
    _choosingBatch = true;
    try {
      final picked = await widget.pickFiles();
      final files = {for (final file in picked) file.reference: file}.values
          .toList();
      if (!mounted || files.isEmpty) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(
              title: Text('${files.length} chosen files'),
              actions: [
                TextButton(
                  onPressed: () => _batchActions(files),
                  child: const Text('Actions'),
                ),
              ],
            ),
            body: _scroll(
              LibraryView(
                files: files,
                onOpen: _openSaved,
                onMenu: _fileMenu,
                emptyMessage: 'No files were chosen.',
                onBatch: _batchActions,
              ),
            ),
          ),
        ),
      );
    } on Exception {
      _notify(
        pickerErrorMessage,
        recover: _pickBatch,
        recoveryLabel: 'Try again',
      );
    } finally {
      try {
        await closeSystemFileBatch();
      } on Exception {
        _notify('PORTA couldn’t finish closing the selection.');
      } finally {
        _choosingBatch = false;
        if (_sharedWaiting && mounted) {
          _sharedWaiting = false;
          _openShared();
        }
      }
    }
  }

  void _deviceSettings() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => DeviceLibrarySettings(
        library: _deviceLibrary,
        open: _openSaved,
        onBatch: _batchActions,
      ),
    ),
  );

  Future<String?> _chooseFolder() =>
      getDirectoryPath(confirmButtonText: 'Add folder');

  SettingsHost get _settingsHost => SettingsHost(
    library: widget.library,
    searchHistory: _searchHistory,
    onDeviceSettings: Platform.isAndroid ? _deviceSettings : null,
    device: Platform.isAndroid ? _deviceLibrary : null,
    pickFolder: Platform.isAndroid || Platform.isIOS ? null : _chooseFolder,
  );

  void _openSettings() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) =>
          _workspaceShell('Settings', PortaSettingsScreen(host: _settingsHost)),
    ),
  );

  void _openImageSettings() {
    final settings = _settingsHost;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ImageSettingsScreen(pickFolder: settings.pickFolder),
      ),
    );
  }

  void _openGallery() {
    if (Platform.isAndroid) unawaited(_deviceLibrary.sync(autoStart: true));
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _workspaceShell(
          'Gallery',
          GalleryScreen(
            host: GalleryHost(
              library: widget.library,
              device: _deviceLibrary,
              onBatch: _batchActions,
              onStorage: Platform.isAndroid ? _deviceSettings : null,
              pickFolder: Platform.isAndroid || Platform.isIOS
                  ? null
                  : _chooseFolder,
              onBin: _showBin,
              onHaven: HavenScope.of(context) == null ? null : _showHaven,
            ),
          ),
        ),
      ),
    );
  }

  void _openAudio() => openAudioWorkspace(
    context,
    wrap: (child) => _libraryShell(LibraryCategory.audio, child),
    onDeviceSettings: Platform.isAndroid ? _deviceSettings : null,
  );

  void _showDeviceFiles({LibraryCategory? category, bool search = false}) {
    if (category == LibraryCategory.audio) {
      _openAudio();
      return;
    }
    if (category == LibraryCategory.videos) {
      openVideoWorkspace(
        context,
        wrap: (child) => _libraryShell(LibraryCategory.videos, child),
        onDeviceSettings: Platform.isAndroid ? _deviceSettings : null,
      );
      return;
    }
    if (category == LibraryCategory.images) {
      if (Platform.isAndroid) unawaited(_deviceLibrary.sync(autoStart: true));
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _libraryShell(
            LibraryCategory.images,
            ImagesWorkspace(
              library: widget.library,
              device: _deviceLibrary,
              onOpen: _openSaved,
              onOpenIn: (file, among) {
                if (_opening) return;
                _images.offerGallery(among, file);
                _openSaved(file);
              },
              onBatch: _batchActions,
              onPick: _openFile,
              onMenu: _fileMenu,
              onSettings: _openImageSettings,
              onStorage: Platform.isAndroid ? _deviceSettings : null,
            ),
          ),
        ),
      );
      return;
    }
    if (category == LibraryCategory.documents) {
      if (Platform.isAndroid) unawaited(_deviceLibrary.sync(autoStart: true));
      openDocumentsWorkspace(
        context,
        wrap: (child) => _libraryShell(LibraryCategory.documents, child),
        onOpen: _openSaved,
        onDeviceSettings: Platform.isAndroid ? _deviceSettings : null,
        onPickFile: _openFile,
        pickFolder: Platform.isAndroid || Platform.isIOS ? null : _chooseFolder,
      );
      return;
    }
    final title = search ? 'Search' : category?.label ?? 'All files';
    void saved() => _showFiles(
      title,
      () => widget.library.knownFiles
          .where(
            (file) => category == null || LibraryCategory.of(file) == category,
          )
          .toList(),
      filter: category == null,
      empty: 'Files you open or save in PORTA appear here.',
    );
    if (!Platform.isAndroid) {
      saved();
      return;
    }
    unawaited(_deviceLibrary.sync(autoStart: true));
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _workspaceShell(
          title,
          DeviceLibraryScreen(
            title: title,
            library: _deviceLibrary,
            kind: category?.name,
            search: search,
            history: _searchHistory,
            onOpen: _openSaved,
            onMenu: _fileMenu,
            onSaved: saved,
            onBatch: _batchActions,
          ),
        ),
      ),
    );
  }

  void _showFiles(
    String title,
    List<LibraryFile> Function() files, {
    bool filter = true,
    String query = '',
    String empty = 'No files here yet.',
    List<Widget> actions = const [],
    String? section,
    String list = 'files',
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _workspaceShell(
          section ?? title,
          ListenableBuilder(
            listenable: widget.library,
            builder: (context, _) => Scaffold(
              appBar: AppBar(title: Text(title), actions: actions),
              body: _scroll(
                LibraryView(
                  files: files(),
                  onOpen: _openSaved,
                  onMenu: _fileMenu,
                  emptyMessage: empty,
                  onBatch: _batchActions,
                  filter: filter,
                  query: query,
                  list: list,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showHaven() {
    final haven = HavenScope.of(context);
    if (haven != null) unawaited(openHaven(context, haven));
  }

  void _showBin() => unawaited(
    Navigator.of(context).push<void>(
      PortaPageRoute(
        builder: (_) => _workspaceShell('Bin', BinScreen(bin: _audio.bin)),
      ),
    ),
  );

  void _showCleanUp() => unawaited(
    Navigator.of(context).push<void>(
      PortaPageRoute(
        builder: (_) => _workspaceShell(
          'Clean up',
          CleanUpHome(
            data: CleanUpData(
              device: Platform.isAndroid ? _deviceLibrary : null,
              libraryFiles: _libraryFiles,
            ),
            bin: _audio.bin,
            library: widget.library,
            onOpen: _openSaved,
            onChanged: _reloadLibraries,
            shrink: (context, file) =>
                saveSmallerCopy(context, file, platform: _images.platform),
            tools: [
              CleanUpTool(
                title: 'Watched and copied videos',
                subtitle: 'Watched long ago, look-alikes and broken ones',
                icon: Icons.movie_outlined,
                open: () async {
                  await _video.loadedLibrary?.ensureLoaded();
                  return const VideoCleanupScreen();
                },
                measure: () async {
                  await _video.loadedLibrary?.ensureLoaded();
                  final store = _video.store;
                  return cleanupGain(
                    _video.loadedLibrary?.items ?? const [],
                    watched: (item) =>
                        store.watchState(item.reference) == WatchState.watched,
                    lastWatched: (item) =>
                        store.record(item.reference)?.lastWatched,
                    now: DateTime.now(),
                  );
                },
              ),
              CleanUpTool(
                title: 'Songs that look alike',
                subtitle: 'Same title and artist, nearly the same length',
                icon: Icons.library_music_outlined,
                open: () async {
                  await _audio.loadedLibrary?.ensureLoaded();
                  return const DuplicatesScreen();
                },
                measure: () async {
                  await _audio.loadedLibrary?.ensureLoaded();
                  return duplicateGain(
                    _audio.loadedLibrary?.tracks ?? const [],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// Every file the four libraries hold, for Clean up where PORTA cannot read
  /// all of the storage.
  Future<List<LibraryFile>> _libraryFiles() async {
    await Future.wait([
      ?_images.loadedLibrary?.ensureLoaded(),
      ?_video.loadedLibrary?.ensureLoaded(),
      ?_audio.loadedLibrary?.ensureLoaded(),
      ?_documents.loadedLibrary?.ensureLoaded(),
    ]);
    return [
      for (final item in _images.loadedLibrary?.items ?? const []) item.file,
      for (final item in _video.loadedLibrary?.items ?? const [])
        item.libraryFile,
      for (final track in _audio.loadedLibrary?.tracks ?? const [])
        track.libraryFile,
      for (final item in _documents.loadedLibrary?.items ?? const []) item.file,
    ];
  }

  void _fileMenu(LibraryFile file) =>
      showFileActions(context, file, _actionHost);

  Future<void> _createCollection() async {
    final name = await promptForName(
      context,
      title: 'New collection',
      label: 'Collection name',
      action: 'Create',
    );
    if (name != null && mounted) {
      await _manage(() => widget.library.createCollection(name));
    }
  }

  Future<void> _renameCollection(String name) async {
    final renamed = await promptForName(
      context,
      title: 'Rename collection',
      label: 'Collection name',
      action: 'Rename',
      initial: name,
    );
    if (renamed != null && mounted) {
      await _manage(() => widget.library.renameCollection(name, renamed));
    }
  }

  Future<void> _deleteCollection(String name) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this collection?'),
        content: const Text('The original files will stay on your device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete collection'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      await _manage(() => widget.library.deleteCollection(name));
    }
  }

  void _openCollection(String name) => _showFiles(
    name,
    () => widget.library.members(name),
    filter: false,
    empty: 'Add files from their menu or from a selection.',
    section: 'My collections',
    list: 'collections',
  );

  void _showFavorites() => _showFiles(
    'Favorites',
    () => widget.library.favorites,
    empty: 'Star a file from its menu to keep it here.',
    list: 'favorites',
  );

  void _showCollections() {
    final library = widget.library;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _workspaceShell(
          'My collections',
          ListenableBuilder(
            listenable: library,
            builder: (context, _) => Scaffold(
              appBar: AppBar(title: const Text('My collections')),
              body: _scroll(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: _createCollection,
                        icon: const Icon(Icons.add),
                        label: const Text('New collection'),
                      ),
                    ),
                    if (library.collections.isEmpty)
                      const ListNotice(
                        'Create a collection, then add files from their actions menu.',
                      ),
                    for (final name in library.collections)
                      ListTile(
                        leading: const Icon(
                          Icons.collections_bookmark_outlined,
                        ),
                        title: Text(name),
                        subtitle: Text(
                          '${library.members(name).length} saved files',
                        ),
                        onTap: () => _openCollection(name),
                        trailing: PopupMenuButton<String>(
                          tooltip: 'Collection actions',
                          onSelected: (value) => value == 'rename'
                              ? _renameCollection(name)
                              : _deleteCollection(name),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text('Rename'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete collection'),
                            ),
                          ],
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

  Widget _scroll(Widget child, {double bottomPadding = 28}) =>
      SingleChildScrollView(
        key: PageStorageKey(_tab),
        padding: EdgeInsets.fromLTRB(20, 16, 20, bottomPadding),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1060),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );

  HomeActions get _homeActions => HomeActions(
    openFile: _openFile,
    search: () => _showDeviceFiles(search: true),
    settings: _openSettings,
    openGallery: _openGallery,
    openCategory: (category) => _showDeviceFiles(category: category),
    browseAll: () => _selectTab(1),
    viewRecent: () => _selectTab(2),
    openSaved: _openSaved,
    fileMenu: _fileMenu,
    continuing: _continuing,
    viewContinue: _viewContinue,
    viewFavorites: _showFavorites,
    viewCollections: _showCollections,
    openCollection: _openCollection,
    newCollection: _createCollection,
    browseStorage: _browseStorage,
    openDownloads: _downloads,
    manageStorage: _manageStorage,
    openVolume: _openVolume,
    cleanUp: _showCleanUp,
    openBin: _showBin,
    deviceSettings: Platform.isAndroid ? _deviceSettings : null,
  );

  ContinueActions get _continuing => ContinueActions(
    source: _homeData.continuing,
    open: _openSaved,
    locate: _locate,
  );

  void _viewContinue() => Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => ContinueScreen(actions: _continuing)),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: _tabHistory.length == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tabHistory.length > 1 && !backStepFirst(context)) {
          setState(() {
            _dockVisible = true;
            _dockScroll.show();
            _tabHistory.removeLast();
          });
        }
      },
      child: BackSteps(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyO, control: true):
                _openFile,
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                _showDeviceFiles(search: true),
          },
          child: Focus(
            autofocus: true,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final desktop = usesDesktopSidebar(bounds.biggest);
                // A phone held sideways is wide but short: the bottom dock would
                // take a fifth of its height, so the same four places sit in a
                // slim rail on the left instead.
                final rail = usesNavigationRail(bounds.biggest);
                // More exists only on phones; a window that grew past the
                // breakpoint falls back to Home.
                final tab = desktop && _tab == 3 ? 0 : _tab;
                final dockInset = desktop || rail
                    ? 0.0
                    : dockReservedHeight(context);
                final dockVisible =
                    !desktop && !rail && (tab == 0 || _dockVisible);
                _dockInset = dockVisible ? dockInset : 0;
                final body = NotificationListener<ScrollNotification>(
                  onNotification: (notification) =>
                      _handleDockScroll(notification, tab),
                  child: _scroll(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.library.storageUnavailable)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: Text(
                              'Local settings or history could not be saved or read.',
                            ),
                          ),
                        if (widget.library.grantCleanupFailed)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 12),
                            child: Text(
                              'Some old file access is still pending removal.',
                            ),
                          ),
                        switch (tab) {
                          1 => _browse(desktop),
                          2 => _recent(desktop),
                          3 => _more(),
                          _ => _home(desktop),
                        },
                      ],
                    ),
                    bottomPadding: 28 + dockInset,
                  ),
                );
                return DockOverlayScope(
                  visible: dockVisible,
                  inset: dockInset,
                  child: Scaffold(
                    extendBody: !desktop && !rail,
                    body: rail
                        ? SafeArea(
                            child: Row(
                              children: [
                                _HomeRail(
                                  selectedIndex: tab,
                                  onSelected: _selectTab,
                                ),
                                VerticalDivider(
                                  width: 1,
                                  color: theme.colorScheme.outlineVariant,
                                ),
                                Expanded(child: body),
                              ],
                            ),
                          )
                        : desktop
                        ? SafeArea(
                            child: Row(
                              children: [
                                PortaSidebar(
                                  groups: _sidebarGroups(),
                                  titles: _sidebarTitles,
                                  selected: const [
                                    'Home',
                                    'Browse',
                                    'Recent',
                                  ][tab.clamp(0, 2)],
                                ),
                                VerticalDivider(
                                  width: 1,
                                  color: theme.colorScheme.outlineVariant,
                                ),
                                Expanded(child: body),
                              ],
                            ),
                          )
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              SafeArea(bottom: false, child: body),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: PremiumDock(
                                  selectedIndex: tab,
                                  onSelected: _selectTab,
                                  visible: dockVisible,
                                ),
                              ),
                            ],
                          ),
                    // The shared mini-player lifts smoothly above PORTA's dock;
                    // when Audio is also visible beneath Video, only the lower
                    // bar reserves dock space so there is no gap between them.
                    bottomNavigationBar: Builder(
                      builder: (context) {
                        final controller = AudioScope.maybeOf(context)
                            ?.controller;
                        if (controller == null) {
                          return const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [VideoMiniPlayer(), MiniPlayer()],
                          );
                        }
                        return ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) => Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              VideoMiniPlayer(
                                reserveDockSpace: controller.track == null,
                              ),
                              const MiniPlayer(),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static const _sidebarTitles = [
    null,
    'LIBRARY',
    'YOUR FILES',
    'STORAGE',
    null,
  ];

  List<List<SidebarItem>> _sidebarGroups({VoidCallback? leave}) {
    final groups = _sidebarItems();
    if (leave == null) return groups;
    return [
      for (final group in groups)
        [
          for (final item in group)
            SidebarItem(item.label, item.icon, item.selectedIcon, () {
              leave();
              item.onTap();
            }),
        ],
    ];
  }

  List<List<SidebarItem>> _sidebarItems() => [
    [
      SidebarItem('Home', Icons.home_outlined, Icons.home, () => _selectTab(0)),
      SidebarItem(
        'Browse',
        Icons.folder_outlined,
        Icons.folder,
        () => _selectTab(1),
      ),
      SidebarItem(
        'Recent',
        Icons.schedule_outlined,
        Icons.schedule,
        () => _selectTab(2),
      ),
      SidebarItem(
        'Search',
        Icons.search,
        Icons.search,
        () => _showDeviceFiles(search: true),
      ),
    ],
    [
      SidebarItem(
        'Gallery',
        Icons.photo_library_outlined,
        Icons.photo_library,
        _openGallery,
      ),
      for (final category in LibraryCategory.values)
        SidebarItem(
          category.label,
          category.icon,
          category.icon,
          () => _showDeviceFiles(category: category),
        ),
    ],
    [
      SidebarItem('Favorites', Icons.star_outline, Icons.star, _showFavorites),
      SidebarItem(
        'My collections',
        Icons.collections_bookmark_outlined,
        Icons.collections_bookmark,
        _showCollections,
      ),
      if (HavenScope.of(context) != null)
        SidebarItem('Haven', Icons.lock_outline, Icons.lock, _showHaven),
    ],
    [
      SidebarItem(
        'Clean up',
        Icons.cleaning_services_outlined,
        Icons.cleaning_services,
        _showCleanUp,
      ),
      SidebarItem('Bin', Icons.delete_outline, Icons.delete, _showBin),
    ],
    [
      SidebarItem(
        'Settings',
        Icons.settings_outlined,
        Icons.settings,
        _openSettings,
      ),
    ],
  ];

  /// A pushed library workspace is a focused activity. Only the four primary
  /// activities on this HomeScreen own the phone `PremiumDock`, so a workspace
  /// never creates a second bottom navigation surface. Desktop keeps the
  /// sidebar so a wide window still has navigation. Leaving pops the workspace
  /// first.
  Widget _libraryShell(LibraryCategory category, Widget child) =>
      _workspaceShell(category.label, child);

  Widget _workspaceShell(String selected, Widget child) => Builder(
    builder: (routeContext) {
      final navigator = Navigator.of(routeContext);
      void leave() => navigator.pop();
      return _LibrarySidebarShell(
        selected: selected,
        sidebarGroups: _sidebarGroups(leave: leave),
        sidebarTitles: _sidebarTitles,
        child: child,
      );
    },
  );

  Widget _home(bool desktop) => HomePage(
    data: _homeData,
    actions: _homeActions,
    desktop: desktop,
    opening: _opening,
    device: Platform.isAndroid ? _deviceLibrary : null,
  );

  Widget _more() => MorePage(
    sections: [
      (
        'Find',
        [
          MoreEntry(
            'Search',
            'Search every file PORTA knows',
            Icons.search,
            () => _showDeviceFiles(search: true),
          ),
        ],
      ),
      (
        'Library',
        [
          MoreEntry(
            'Gallery',
            'Photos and clips from your camera, by date',
            Icons.photo_library_outlined,
            _openGallery,
          ),
          for (final category in LibraryCategory.values)
            MoreEntry(
              category.label,
              switch (category) {
                LibraryCategory.images => 'Pictures and photos',
                LibraryCategory.videos => 'Movies, clips and recordings',
                LibraryCategory.audio => 'Music, podcasts and recordings',
                LibraryCategory.documents => 'PDF, Office, text and web files',
              },
              category.icon,
              () => _showDeviceFiles(category: category),
            ),
        ],
      ),
      (
        'Your files',
        [
          MoreEntry(
            'Favorites',
            'Files you starred',
            Icons.star_outline,
            _showFavorites,
          ),
          MoreEntry(
            'My collections',
            'Named groups of files',
            Icons.collections_bookmark_outlined,
            _showCollections,
          ),
          if (HavenScope.of(context) != null)
            MoreEntry(
              'Haven',
              'Private files behind a PIN',
              Icons.lock_outline,
              _showHaven,
            ),
        ],
      ),
      (
        'Storage',
        [
          MoreEntry(
            'Clean up',
            'See what takes up space',
            Icons.cleaning_services_outlined,
            _showCleanUp,
          ),
          MoreEntry(
            'Bin',
            'Files you deleted, for ${BinItem.keepDays} days',
            Icons.delete_outline,
            _showBin,
          ),
        ],
      ),
      (
        'PORTA',
        [
          MoreEntry(
            'Settings',
            'Appearance, library, formats, privacy and about',
            Icons.settings_outlined,
            _openSettings,
          ),
        ],
      ),
    ],
  );

  Widget _browse(bool desktop) => BrowsePage(
    desktop: desktop,
    opening: _opening,
    locations: _locations(),
    onSearch: () => _showDeviceFiles(search: true),
    onSettings: _openSettings,
    onOpenFile: _openFile,
    onPickBatch: _pickBatch,
  );

  Future<void> _confirmClearRecent() async {
    if (await confirmClearHistory(context) && mounted) {
      await _manage(widget.library.clearRecent);
    }
  }

  Widget _recent(bool desktop) => RecentPage(
    desktop: desktop,
    files: widget.library.recent,
    rememberRecent: widget.library.rememberRecent,
    onSearch: () => _showDeviceFiles(search: true),
    onSettings: _openSettings,
    onClearHistory: widget.library.recent.isEmpty ? null : _confirmClearRecent,
    onOpen: _openSaved,
    onMenu: _fileMenu,
    onPick: _openFile,
    onBatch: _batchActions,
  );

  /// Storage volumes PORTA opens directly in-app, plus Downloads and
  /// Settings-managed storage access.
  List<Widget> _locations() => [
    if (Platform.isAndroid) ...[
      ListenableBuilder(
        listenable: _deviceLibrary,
        builder: (context, _) {
          final internal = _deviceLibrary.internalVolume;
          final sdCard = _deviceLibrary.sdCardVolume;
          final connected = _deviceLibrary.connectedVolumes;
          return Column(
            children: [
              ListTile(
                leading: const Icon(Icons.storage_outlined),
                title: const Text('Internal storage'),
                subtitle: Text(
                  _deviceLibrary.access == DeviceAccess.granted
                      ? 'Internal shared storage'
                      : 'Open or enable access in Settings',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    internal != null ? _openVolume(internal) : _browseStorage(),
              ),
              if (sdCard != null)
                ListTile(
                  leading: const Icon(Icons.sd_storage_outlined),
                  title: const Text('SD storage'),
                  subtitle: Text(
                    sdCard.readOnly
                        ? '${sdCard.name} · Read-only'
                        : sdCard.name,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openVolume(sdCard),
                ),
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('Downloads'),
                subtitle: const Text('Downloads folder in internal storage'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _downloads,
              ),
              for (final extra in connected)
                ListTile(
                  leading: const Icon(Icons.usb_outlined),
                  title: Text(
                    extra.name.isNotEmpty ? extra.name : 'Connected storage',
                  ),
                  subtitle: Text(
                    extra.readOnly
                        ? 'External storage · Read-only'
                        : 'Connected storage',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openVolume(extra),
                ),
              ListTile(
                leading: const Icon(Icons.tune_outlined),
                title: const Text('Storage & folder access'),
                subtitle: const Text(
                  'Manage storage access and grant folder access in Settings',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _deviceSettings,
              ),
            ],
          );
        },
      ),
    ] else ...[
      ListTile(
        leading: const Icon(Icons.folder_open_outlined),
        title: Text(Platform.isIOS ? 'Choose a file' : 'Choose a local folder'),
        subtitle: Text(
          Platform.isIOS
              ? 'Browse with the system file picker'
              : 'Browse a folder you select',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _browseStorage,
      ),
      ListTile(
        leading: const Icon(Icons.download_outlined),
        title: const Text('Downloads'),
        trailing: const Icon(Icons.chevron_right),
        onTap: _downloads,
      ),
    ],
  ];

  void _openVolume(DeviceVolume volume) {
    if (Platform.isIOS) {
      _openFile();
    } else {
      unawaited(
        openStorageVolume(
          context,
          volume: volume,
          device: _deviceLibrary,
          open: _openSaved,
          onBatch: _batchActions,
          onOpenSettings: _deviceSettings,
        ),
      );
    }
  }

  void _browseStorage() {
    if (Platform.isIOS) {
      _openFile();
    } else {
      unawaited(
        browseFolders(
          context,
          _openSaved,
          onBatch: _batchActions,
          device: Platform.isAndroid ? _deviceLibrary : null,
          onOpenSettings: Platform.isAndroid ? _deviceSettings : null,
        ),
      );
    }
  }

  void _manageStorage() {
    if (Platform.isAndroid) {
      _deviceSettings();
    } else {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => LibraryFoldersScreen(host: _settingsHost),
        ),
      );
    }
  }

  void _downloads() {
    if (Platform.isIOS) {
      _openFile();
    } else {
      unawaited(
        openDownloadsFolder(
          context,
          device: Platform.isAndroid ? _deviceLibrary : null,
          open: _openSaved,
          onBatch: _batchActions,
          onOpenSettings: Platform.isAndroid ? _deviceSettings : null,
        ),
      );
    }
  }
}

/// Whether a window of [size] is big enough for the full sidebar: a desktop
/// window or a large tablet. A phone held sideways is wide but short, so it is
/// not.
bool usesDesktopSidebar(Size size) => size.width >= 840 && size.height >= 600;

/// Whether a window of [size] is a phone held sideways, which gets a slim rail
/// on Home in place of the bottom dock.
bool usesNavigationRail(Size size) =>
    !usesDesktopSidebar(size) && size.width > size.height && size.height < 600;

/// The slim navigation rail of a phone held sideways: the dock's four places,
/// stacked on the left.
class _HomeRail extends StatelessWidget {
  const _HomeRail({required this.selectedIndex, required this.onSelected});

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tall = MediaQuery.sizeOf(context).height >= 420;
    return Semantics(
      container: true,
      label: 'Main navigation',
      child: NavigationRail(
        selectedIndex: selectedIndex.clamp(0, 3),
        onDestinationSelected: onSelected,
        labelType: tall
            ? NavigationRailLabelType.all
            : NavigationRailLabelType.none,
        minWidth: 72,
        destinations: const [
          NavigationRailDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: Text('Home'),
          ),
          NavigationRailDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder),
            label: Text('Browse'),
          ),
          NavigationRailDestination(
            icon: Icon(Icons.schedule_outlined),
            selectedIcon: Icon(Icons.schedule),
            label: Text('Recent'),
          ),
          NavigationRailDestination(
            icon: Icon(Icons.more_horiz),
            selectedIcon: Icon(Icons.more_horiz),
            label: Text('More'),
          ),
        ],
      ),
    );
  }
}

/// Hosts a pushed library workspace. Phones show the workspace alone, with Back
/// as the way out; a desktop-sized window keeps the sidebar beside it.
class _LibrarySidebarShell extends StatelessWidget {
  const _LibrarySidebarShell({
    required this.selected,
    required this.sidebarGroups,
    required this.sidebarTitles,
    required this.child,
  });

  /// The label of the sidebar item for this workspace.
  final String selected;
  final List<List<SidebarItem>> sidebarGroups;
  final List<String?> sidebarTitles;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      // Only a desktop-sized window keeps the sidebar inside a library; on a
      // phone, in either direction, Back is the way out.
      final desktop = usesDesktopSidebar(bounds.biggest);
      final colors = Theme.of(context).colorScheme;
      // One Row in both layouts, with the workspace last: Flutter matches
      // children from the end, so the workspace keeps its state when a window
      // is resized or rotated across the sidebar breakpoint.
      return Row(
        children: [
          if (desktop) ...[
            SafeArea(
              right: false,
              child: PortaSidebar(
                groups: sidebarGroups,
                titles: sidebarTitles,
                selected: selected,
              ),
            ),
            VerticalDivider(width: 1, color: colors.outlineVariant),
          ],
          Expanded(child: child),
        ],
      );
    },
  );
}
