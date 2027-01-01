import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/file_labels.dart';
import '../../../shared/list_notice.dart';
import '../../../shared/busy_line.dart';
import '../../../shared/back_steps.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/messages.dart';
import '../../../shared/picture_timeline.dart';
import '../../../shared/porta_page_route.dart';
import '../../../shared/selection_bar.dart';
import '../../device_library/device_library.dart';
import '../../files/file_actions.dart' show promptForName;
import '../../images/image_services.dart';
import '../../images/image_viewer_screen.dart';
import '../../images/tools/clean_up_screen.dart';
import '../../library/local_library.dart';
import '../../video/domain/video_item.dart';
import '../../video/presentation/clip_cover.dart';
import '../../video/video_services.dart';
import '../data/gallery_store.dart';
import '../domain/gallery_item.dart';
import '../domain/memories.dart';
import '../gallery_services.dart';
import 'clip_page.dart';
import 'featured_memory.dart';
import 'gallery_collections.dart';
import 'gallery_folders.dart';
import 'gallery_periods.dart';
import 'gallery_timeline.dart';
import 'memory_screen.dart';

/// What Gallery needs from the screen that opens it.
class GalleryHost {
  const GalleryHost({
    required this.library,
    required this.device,
    required this.onBatch,
    this.onStorage,
    this.pickFolder,
    this.onBin,
    this.onHaven,
  });

  final LocalLibrary library;
  final DeviceLibrary device;

  /// Shows the actions for several files. True when they are done.
  final Future<bool> Function(List<LibraryFile> files) onBatch;

  /// Opens the storage permission page, where there is one.
  final VoidCallback? onStorage;

  /// Asks for a folder on desktop. On Android folders come from the index.
  final Future<String?> Function()? pickFolder;

  /// Open the shared bin and Haven, where there are any.
  final VoidCallback? onBin;
  final VoidCallback? onHaven;
}

/// The part of the known files one screen shows.
typedef GalleryFilter = bool Function(GalleryItem item);

/// Keeps a screen's photos and clips up to date, and opens, selects and
/// refreshes them. Shared by Gallery and its albums.
mixin _GalleryPage<T extends StatefulWidget> on State<T> {
  GalleryHost get host;

  final selection = PictureSelection();
  late GalleryServices gallery;
  late ImageServices images;
  late VideoServices video;
  Listenable? _sources;
  List<GalleryItem>? _known;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    gallery = GalleryScope.of(context);
    images = ImageScope.of(context);
    video = VideoScope.of(context);
    _sources?.removeListener(_changed);
    _sources = Listenable.merge([
      gallery.store,
      host.library,
      host.device,
      images.bin,
      ?images.loadedLibrary,
      ?video.loadedLibrary,
    ])..addListener(_changed);
    _known = null;
    unawaited(images.loadedLibrary?.ensureLoaded());
    unawaited(video.loadedLibrary?.ensureLoaded());
  }

  @override
  void dispose() {
    _sources?.removeListener(_changed);
    selection.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() => _known = null);
  }

  /// Everything Images and Videos know, newest first.
  /// A RAW file that is a favorite or in an album stays beside its photo.
  List<GalleryItem> get known => _known ??= newestFirst(
    withoutRawTwins(
      GalleryServices.known(images, video, images.bin).toList(),
      keep: {
        for (final file in host.library.favorites) file.reference,
        for (final name in host.library.collections)
          for (final file in host.library.members(name)) file.reference,
      },
    ),
  );

  bool get loading =>
      host.device.running ||
      (images.loadedLibrary?.loading ?? false) ||
      (video.loadedLibrary?.loading ?? false);

  Future<void> refresh() async {
    if (host.device.access == DeviceAccess.granted) {
      await host.device.refresh();
      return;
    }
    await images.loadedLibrary?.reload();
    await video.loadedLibrary?.reload();
  }

  void open(GalleryItem item, List<GalleryItem> among) {
    final clips = <Uri, VideoItem>{
      for (final item in among) item.reference: ?item.clip,
    };
    final index = among.indexWhere((one) => one.reference == item.reference);
    if (index < 0) return;
    unawaited(
      Navigator.of(context).push<void>(
        GrowRoute<void>(
          from: PictureCell.openedAt,
          builder: (_) => ImageViewerScreen.browse(
            gallery: ImageGallery([for (final one in among) one.file], index),
            otherCover: (file) => switch (clips[file.reference]) {
              final clip? => ClipCover(clip: clip),
              null => null,
            },
            onDeleted: () => unawaited(video.loadedLibrary?.reload()),
            otherPage:
                (file, {required current, required controls, required onTap}) =>
                    switch (clips[file.reference]) {
                      final clip? => ClipPage(
                        clip: clip,
                        current: current,
                        controls: controls,
                        onTap: onTap,
                        autoplay: file.reference == item.reference,
                      ),
                      null => null,
                    },
          ),
        ),
      ),
    );
  }

  /// The selected files among those [shown].
  List<LibraryFile> chosen(List<GalleryItem> shown) => [
    for (final item in shown)
      if (selection.contains(item.reference)) item.file,
  ];

  /// Changes the library's collections, and says why when that cannot be done.
  Future<bool> change(Future<void> Function() operation) async {
    try {
      await operation();
      return true;
    } on LibraryLimit {
      if (mounted) {
        showMessage(
          context,
          'This list is full, or the name is already in use.',
        );
      }
    } on LibraryFailure catch (error) {
      if (mounted) showMessage(context, error.message);
    }
    return false;
  }

  Future<void> _actions(List<GalleryItem> shown) async {
    final files = chosen(shown);
    if (files.isEmpty) return;
    if (await host.onBatch(files) && mounted) selection.end();
  }

  /// The bar under the list while selecting. Counts only what is shown, so a
  /// file that went away meanwhile is not acted on. [buttons] replaces
  /// "Actions".
  Widget selectionBar(
    List<GalleryItem> shown, {
    List<Widget>? Function(List<LibraryFile> chosen)? buttons,
  }) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) {
      if (!selection.active) return const SizedBox.shrink();
      final references = [for (final item in shown) item.reference];
      final count = references.where(selection.contains).length;
      final actions = count == 0 ? null : () => unawaited(_actions(shown));
      return SelectionBar(
        atBottom: true,
        count: count,
        allSelected: references.isNotEmpty && count == references.length,
        onCancel: selection.end,
        onToggleAll: () => selection.toggleAll(references),
        onActions: actions,
        buttons: buttons?.call(chosen(shown)),
      );
    },
  );

  /// Back ends a selection before it leaves.
  Widget selectable(Widget child) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) => BackHold(
      active: selection.active,
      child: PopScope(
        canPop: !selection.active,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) selection.end();
        },
        child: child,
      ),
    ),
  );

  Widget selectButton({required bool enabled}) => IconButton(
    tooltip: 'Select',
    icon: const Icon(Icons.checklist),
    onPressed: enabled ? selection.start : null,
  );
}

/// How the Library tab shows its pictures.
enum _Time { years, months, all }

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key, required this.host, this.now});

  final GalleryHost host;

  /// Fixed in tests.
  final DateTime? now;

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen>
    with
        SingleTickerProviderStateMixin,
        WidgetsBindingObserver,
        _GalleryPage<GalleryScreen> {
  /// Photos are taken all the time, so an older scan is not shown for long.
  static const _scanAge = Duration(minutes: 1);

  late final _tabs = TabController(length: 2, vsync: this);
  List<GalleryItem>? _shownFrom;
  List<GalleryItem> _shown = const [];
  _Time _time = _Time.all;
  int? _monthsAt;
  final _reveal = PictureReveal();

  /// The days of the pictures on screen in All.
  final _range = ValueNotifier<String?>(null);

  /// Choosing what goes into a new album.
  bool _picking = false;

  @override
  GalleryHost get host => widget.host;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_tabChanged);
    selection.addListener(_selectionChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(host.device.refreshIfOlder(_scanAge));
  }

  void _tabChanged() {
    selection.end();
    setState(() {});
  }

  void _selectionChanged() {
    if (_picking && !selection.active) setState(() => _picking = false);
  }

  void _newAlbum() {
    // Set, not animated to: the change is announced once, before the
    // selection starts.
    _tabs.index = 0;
    _showTime(_Time.all);
    selection.start();
    setState(() => _picking = true);
  }

  Future<void> _createAlbum(List<LibraryFile> files) async {
    final entered = await promptForName(
      context,
      title: 'New album',
      label: 'Album name',
      action: 'Create',
    );
    final name = entered?.trim();
    if (name == null || name.isEmpty || !mounted) return;
    if (!await change(() => host.library.createCollection(name))) return;
    final filled = await change(
      () => host.library.setMembership(files, collection: name, include: true),
    );
    if (!filled) {
      // Not left behind empty.
      await change(() => host.library.deleteCollection(name));
      return;
    }
    // A forgotten album of this name may have left a cover or a pin.
    await gallery.store.forgetAlbum(name);
    if (!mounted) return;
    selection.end();
    // Back from the album leads to where albums are.
    _tabs.index = 1;
    _openAlbum(name);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(host.device.refreshIfOlder(_scanAge));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabs.dispose();
    _reveal.dispose();
    _range.dispose();
    super.dispose();
  }

  /// The same list as long as nothing changed, so the timeline keeps its
  /// layout.
  List<GalleryItem> get _items {
    if (!identical(_shownFrom, known)) {
      _shownFrom = known;
      _shown = known.where((item) => gallery.shows(item.folder)).toList();
    }
    return _shown;
  }

  void _folders() =>
      unawaited(showGalleryFolders(context, gallery.store, host, known));

  void _showTime(_Time time, {int? year}) => setState(() {
    _time = time;
    _monthsAt = year;
  });

  /// Shows [item] among all pictures.
  void _showAt(GalleryItem item) {
    _showTime(_Time.all);
    _reveal.show(item.reference);
  }

  Future<void> _jumpToDate() async {
    final dates = [for (final item in _items) ?item.date];
    if (dates.isEmpty) return;
    final day = await showDatePicker(
      context: context,
      helpText: 'Jump to date',
      initialDate: dates.first,
      firstDate: dates.last,
      lastDate: dates.first,
    );
    if (day == null || !mounted) return;
    if (firstOnOrBefore(_items, day) case final item?) _showAt(item);
  }

  Widget _library() {
    final items = _items;
    if (items.isEmpty) {
      return _Empty(
        loading: loading,
        cameraOff: !gallery.store.camera,
        limited: host.device.access == DeviceAccess.limited,
        onStorage: host.onStorage,
        onFolders: _folders,
      );
    }
    // Room for the switch, so nothing ends up under it.
    final switchAt = bottomOverlayClearance(context) + 8;
    return Stack(
      children: [
        Positioned.fill(
          child: DockOverlayScope(
            visible: DockOverlayScope.maybeOf(context)?.visible ?? false,
            inset: switchAt + 56,
            child: switch (_time) {
              _Time.all => _all(items),
              _Time.months || _Time.years => GalleryPeriodList(
                key: ValueKey((_time, _monthsAt)),
                periods: galleryPeriods(items, byYear: _time == _Time.years),
                byYear: _time == _Time.years,
                startAt: _monthsAt,
                onRefresh: refresh,
                onOpen: (period) => _time == _Time.years
                    ? _showTime(_Time.months, year: period.date.year)
                    : _showAt(period.items.first),
              ),
            },
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: switchAt,
          child: ListenableBuilder(
            listenable: selection,
            builder: (context, _) => selection.active
                ? const SizedBox.shrink()
                : Center(
                    child: _TimeSwitch(time: _time, onTime: _showTime),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _all(List<GalleryItem> items) {
    final all = _memories(items);
    final featured = all.firstOrNull;
    // The other years of this day; the featured one is not shown twice.
    final memories = [
      for (final memory in all.skip(1))
        if (memory.id.startsWith('day:')) memory,
    ];
    return GalleryTimeline(
      items: items,
      library: host.library,
      store: gallery.store,
      selection: selection,
      now: widget.now,
      reveal: _reveal,
      storageKey: 'gallery library',
      onShown: (first, last) => _range.value = dateRange(last.date, first.date),
      onRefresh: refresh,
      onOpen: (item) => open(item, items),
      header: featured == null && gallery.store.camera
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Said on the screen, or it looks like pictures are missing.
                if (!gallery.store.camera)
                  _CameraOff(
                    folders: gallery.store.folders.length,
                    onChange: _folders,
                  ),
                if (featured != null)
                  FeaturedMemory(
                    key: ValueKey(featured.id),
                    memory: featured,
                    onTap: () => _play(featured),
                  ),
                if (memories.isNotEmpty)
                  _OnThisDay(memories: memories, onOpen: _play),
              ],
            ),
    );
  }

  void _push(GalleryAlbumScreen screen) => unawaited(
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen)),
  );

  void _group(String title, GalleryFilter filter, {String? folder}) => _push(
    GalleryAlbumScreen(
      host: host,
      title: title,
      filter: filter,
      folder: folder,
      now: widget.now,
    ),
  );

  void _openAlbum(String name) => _push(
    GalleryAlbumScreen(host: host, title: name, album: name, now: widget.now),
  );

  List<Memory> _memories(List<GalleryItem> items) => memoriesAt(
    items,
    widget.now ?? DateTime.now(),
    hidden: gallery.store.hidden,
  );

  void _play(Memory memory, {bool replace = false}) {
    // From what Gallery shows, as the one being played was.
    final all = _memories(_items);
    final at = all.indexWhere((one) => one.id == memory.id);
    final next = at >= 0 && at + 1 < all.length ? all[at + 1] : null;
    final route = MaterialPageRoute<void>(
      builder: (_) => MemoryScreen(
        memory: memory,
        onHide: () => unawaited(gallery.store.hideMemory(memory.id)),
        isFavorite: (item) => host.library.isFavorite(item.file),
        onFavorite: (item) async {
          await change(() => host.library.toggleFavorite(item.file));
        },
        onKeep: () => _keepMemory(memory),
        next: next,
        onNext: next == null ? null : () => _play(next, replace: true),
      ),
    );
    final navigator = Navigator.of(context);
    unawaited(
      replace ? navigator.pushReplacement(route) : navigator.push(route),
    );
  }

  /// An album of the memory's files, or those added to the one of that date.
  Future<bool> _keepMemory(Memory memory) async {
    final name = memoryName(memory);
    final isNew = !host.library.collections.contains(name);
    if (isNew && !await change(() => host.library.createCollection(name))) {
      return false;
    }
    final filled = await change(
      () => host.library.setMembership(
        [for (final item in memory.items) item.file],
        collection: name,
        include: true,
      ),
    );
    if (!filled) {
      if (isNew) await change(() => host.library.deleteCollection(name));
    } else if (isNew) {
      // A forgotten album of this name may have left a cover or a pin.
      await gallery.store.forgetAlbum(name);
    }
    return filled;
  }

  void _cleanUp() => unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => CleanUpScreen(
          items: [
            for (final item in images.loadedLibrary?.items ?? const [])
              if (!images.bin.isAway(item.reference)) item,
          ],
          library: host.library,
          onOpen: (file) => unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) =>
                    ImageViewerScreen.browse(gallery: ImageGallery([file], 0)),
              ),
            ),
          ),
          onChanged: () => unawaited(images.loadedLibrary?.reload()),
        ),
      ),
    ),
  );

  Widget _collections() {
    final items = _items;
    final store = gallery.store;
    GalleryGroup group(
      String title,
      IconData icon,
      GalleryFilter filter, {
      String? folder,
    }) => (
      title: title,
      icon: icon,
      items: items.where(filter).toList(),
      onTap: () => _group(title, filter, folder: folder),
    );
    return GalleryCollections(
      groups: [
        group(
          'Favorites',
          Icons.star_outline,
          (item) => host.library.isFavorite(item.file),
        ),
        if (store.camera)
          group(
            'Camera',
            Icons.photo_camera_outlined,
            (item) => item.folder != null && isCameraFolder(item.folder!),
          ),
        group('Clips', Icons.play_circle_outline, (item) => item.isClip),
      ],
      // Everything known: an album may hold what Gallery does not show.
      albums: galleryAlbums(
        host.library.collections,
        (name) => [
          for (final file in host.library.members(name)) file.reference,
        ],
        known,
        store.cover,
      ),
      pinned: store.pinned,
      folders: [
        for (final folder in store.folders)
          group(
            folderName(folder),
            Icons.folder_outlined,
            (item) => item.folder != null && isInFolder(item.folder!, folder),
            folder: folder,
          ),
      ],
      onAlbum: _openAlbum,
      onNewAlbum: items.isEmpty ? null : _newAlbum,
      onFolders: _folders,
      onBin: host.onBin,
      onHaven: host.onHaven,
      memories: _memories(items),
      onMemory: _play,
      onShowHidden: store.hidden.isEmpty
          ? null
          : () => unawaited(store.showHiddenMemories()),
      onCleanUp: images.loadedLibrary == null ? null : _cleanUp,
    );
  }

  @override
  Widget build(BuildContext context) => selectable(
    BackSteps(
      enabled: !selection.active && (_tabs.index != 0 || _time == _Time.all),
      tabs: _tabs,
      child: Scaffold(
        appBar: AppBar(
          title: ValueListenableBuilder(
            valueListenable: _range,
            builder: (context, range, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Gallery'),
                if (range != null && _tabs.index == 0 && _time == _Time.all)
                  Text(range, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          actions: [
            if (_tabs.index == 0) ...[
              IconButton(
                tooltip: 'Jump to date',
                icon: const Icon(Icons.event_outlined),
                onPressed: _items.any((item) => item.date != null)
                    ? () => unawaited(_jumpToDate())
                    : null,
              ),
              if (_time == _Time.all) ...[
                selectButton(enabled: _items.isNotEmpty),
                _SizeMenu(store: gallery.store),
              ],
            ],
            IconButton(
              tooltip: 'Choose folders',
              icon: const Icon(Icons.tune),
              onPressed: _folders,
            ),
          ],
          bottom: TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: 'Library', height: 40),
              Tab(text: 'Collections', height: 40),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              BusyLine(busy: loading),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [_library(), _collections()],
                ),
              ),
              selectionBar(
                _items,
                buttons: _picking
                    ? (files) => [
                        FilledButton(
                          onPressed: files.isEmpty
                              ? null
                              : () => unawaited(_createAlbum(files)),
                          child: const Text('Add to new album'),
                        ),
                      ]
                    : null,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One group or album, as its own timeline.
class GalleryAlbumScreen extends StatefulWidget {
  const GalleryAlbumScreen({
    super.key,
    required this.host,
    required this.title,
    this.filter,
    this.folder,
    this.album,
    this.now,
  }) : assert((filter == null) != (album == null));

  final GalleryHost host;
  final String title;

  /// What a group shows. An album shows its own files instead.
  final GalleryFilter? filter;

  /// The added folder this group shows, which can be taken out again.
  final String? folder;

  /// The collection this album shows.
  final String? album;
  final DateTime? now;

  @override
  State<GalleryAlbumScreen> createState() => _GalleryAlbumScreenState();
}

class _GalleryAlbumScreenState extends State<GalleryAlbumScreen>
    with _GalleryPage<GalleryAlbumScreen> {
  List<GalleryItem>? _shownFrom;
  List<GalleryItem> _shown = const [];

  /// Follows a rename.
  late String? _album = widget.album;

  @override
  GalleryHost get host => widget.host;

  List<GalleryItem> get _items {
    if (!identical(_shownFrom, known)) {
      _shownFrom = known;
      if (_album case final album?) {
        final members = {
          for (final file in host.library.members(album)) file.reference,
        };
        _shown = [
          for (final item in known)
            if (members.contains(item.reference)) item,
        ];
      } else {
        _shown = known
            .where((item) => gallery.shows(item.folder) && widget.filter!(item))
            .toList();
      }
    }
    return _shown;
  }

  Future<void> _rename(String album) async {
    final entered = await promptForName(
      context,
      title: 'Rename album',
      label: 'Album name',
      action: 'Rename',
      initial: album,
    );
    final name = entered?.trim();
    if (name == null || name.isEmpty || name == album || !mounted) return;
    // Before the library tells, so the files are looked up under the new name.
    _album = name;
    if (await change(() => host.library.renameCollection(album, name))) {
      await gallery.store.renameAlbum(album, name);
    } else {
      _album = album;
    }
    _changed();
  }

  Future<void> _delete(String album) async {
    final others = host.library.members(album).length - _items.length;
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete this album?'),
        content: Text(
          [
            'Your photos and clips stay where they are.',
            if (others > 0)
              'This collection also lists $others other '
                  '${others == 1 ? 'file' : 'files'}, which stay too.',
          ].join(' '),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete album'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final navigator = Navigator.of(context);
    if (!await change(() => host.library.deleteCollection(album))) return;
    await gallery.store.forgetAlbum(album);
    if (mounted) navigator.pop();
  }

  /// The next picture tapped becomes the cover.
  bool _choosingCover = false;

  void _open(GalleryItem item, List<GalleryItem> among) {
    final album = _album;
    if (!_choosingCover || album == null) return open(item, among);
    unawaited(gallery.store.setCover(album, item.reference));
    setState(() => _choosingCover = false);
  }

  Future<void> _removeFromAlbum(String album, List<LibraryFile> files) async {
    final removed = await change(
      () =>
          host.library.setMembership(files, collection: album, include: false),
    );
    if (removed && mounted) selection.end();
  }

  List<Widget> _albumButtons(String album, List<LibraryFile> files) => [
    IconButton(
      tooltip: 'Remove from album',
      icon: const Icon(Icons.remove_circle_outline),
      onPressed: files.isEmpty
          ? null
          : () => unawaited(_removeFromAlbum(album, files)),
    ),
    FilledButton(
      onPressed: files.isEmpty ? null : () => unawaited(_actions(_items)),
      child: const Text('Actions'),
    ),
  ];

  Widget _menu() => PopupMenuButton<void>(
    tooltip: 'Album options',
    itemBuilder: (_) => [
      if (_album case final album?) ...[
        PopupMenuItem(
          onTap: () => unawaited(_rename(album)),
          child: const Text('Rename'),
        ),
        PopupMenuItem(
          enabled: _items.isNotEmpty,
          onTap: () {
            selection.end();
            setState(() => _choosingCover = true);
          },
          child: const Text('Change cover'),
        ),
        PopupMenuItem(
          onTap: () => unawaited(
            gallery.store.setPinned(
              album,
              !gallery.store.pinned.contains(album),
            ),
          ),
          child: Text(
            gallery.store.pinned.contains(album) ? 'Unpin' : 'Pin to top',
          ),
        ),
        PopupMenuItem(
          onTap: () => unawaited(_delete(album)),
          child: const Text('Delete album'),
        ),
      ] else
        PopupMenuItem(
          onTap: () {
            unawaited(gallery.store.removeFolder(widget.folder!));
            Navigator.of(context).pop();
          },
          child: const Text('Take out of Gallery'),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final album = _album;
    final screen = selectable(
      Scaffold(
        appBar: AppBar(
          title: Text(album ?? widget.title),
          actions: [
            selectButton(enabled: items.isNotEmpty),
            _SizeMenu(store: gallery.store),
            if (album != null || widget.folder != null) _menu(),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              if (_choosingCover)
                ListTile(
                  title: const Text('Tap the picture to use as cover'),
                  trailing: TextButton(
                    onPressed: () => setState(() => _choosingCover = false),
                    child: const Text('Cancel'),
                  ),
                ),
              Expanded(
                child: items.isEmpty
                    ? const ListNotice('Nothing here yet.')
                    : GalleryTimeline(
                        items: items,
                        library: host.library,
                        store: gallery.store,
                        selection: selection,
                        now: widget.now,
                        onRefresh: refresh,
                        onOpen: (item) => _open(item, items),
                      ),
              ),
              selectionBar(
                items,
                buttons: album == null
                    ? null
                    : (files) => _albumButtons(album, files),
              ),
            ],
          ),
        ),
      ),
    );
    // Back gives up choosing a cover before it leaves the album.
    return BackHold(
      active: _choosingCover,
      child: PopScope(
        canPop: !_choosingCover,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => _choosingCover = false);
        },
        child: screen,
      ),
    );
  }
}

class _TimeSwitch extends StatelessWidget {
  const _TimeSwitch({required this.time, required this.onTime});

  final _Time time;
  final ValueChanged<_Time> onTime;

  @override
  Widget build(BuildContext context) => Material(
    elevation: 3,
    shape: const StadiumBorder(),
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: SegmentedButton<_Time>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: _Time.years, label: Text('Years')),
        ButtonSegment(value: _Time.months, label: Text('Months')),
        ButtonSegment(value: _Time.all, label: Text('All')),
      ],
      selected: {time},
      onSelectionChanged: (chosen) => onTime(chosen.single),
    ),
  );
}

/// The same as pinching, for a mouse, a keyboard or a screen reader.
class _SizeMenu extends StatelessWidget {
  const _SizeMenu({required this.store});

  final GalleryStore store;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    tooltip: 'Picture size',
    icon: const Icon(Icons.grid_view),
    initialValue: store.density,
    onSelected: (value) => unawaited(store.setDensity(value)),
    itemBuilder: (_) => const [
      PopupMenuItem(value: 0, child: Text('Large')),
      PopupMenuItem(value: 1, child: Text('Medium')),
      PopupMenuItem(value: 2, child: Text('Small, by month')),
    ],
  );
}

class _CameraOff extends StatelessWidget {
  const _CameraOff({required this.folders, required this.onChange});

  final int folders;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.no_photography_outlined),
    title: const Text('The camera is left out'),
    subtitle: Text(
      'Showing only ${folders == 1 ? '1 folder' : '$folders folders'}. '
      'Tap to choose.',
    ),
    onTap: onChange,
  );
}

class _OnThisDay extends StatelessWidget {
  const _OnThisDay({required this.memories, required this.onOpen});

  final List<Memory> memories;
  final ValueChanged<Memory> onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Semantics(
          header: true,
          child: Text(
            'On this day',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ),
      SizedBox(
        height: 168,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: memories.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, index) => MemoryCard(
            // The heading already says "On this day".
            memory: (
              id: memories[index].id,
              title: memories[index].subtitle,
              subtitle: countOf(memories[index].items.length),
              items: memories[index].items.reversed.toList(),
            ),
            width: 128,
            onTap: () => onOpen(memories[index]),
          ),
        ),
      ),
      const SizedBox(height: 6),
    ],
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.loading,
    required this.cameraOff,
    required this.limited,
    required this.onStorage,
    required this.onFolders,
  });

  final bool loading;
  final bool cameraOff;
  final bool limited;
  final VoidCallback? onStorage;
  final VoidCallback onFolders;

  @override
  Widget build(BuildContext context) {
    final askAccess = limited && onStorage != null;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.photo_library_outlined, size: 48),
            const SizedBox(height: 12),
            Text(
              askAccess
                  ? 'Allow storage access to see your photos and clips here.'
                  : loading
                  ? 'Looking for your photos and clips…'
                  : cameraOff
                  ? 'The camera is left out, and no other chosen folder has '
                        'photos or clips.'
                  : 'Photos and clips from your camera appear here. You can '
                        'add other folders too.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (askAccess)
              FilledButton(
                onPressed: onStorage,
                child: const Text('Library & storage'),
              )
            else if (!loading)
              FilledButton(
                onPressed: onFolders,
                child: const Text('Choose folders'),
              ),
          ],
        ),
      ),
    );
  }
}
