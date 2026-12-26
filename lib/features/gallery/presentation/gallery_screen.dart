import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/cover_card.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/picture_timeline.dart';
import '../../../shared/selection_bar.dart';
import '../../device_library/device_library.dart';
import '../../images/image_services.dart';
import '../../images/image_viewer_screen.dart';
import '../../library/local_library.dart';
import '../../video/domain/video_item.dart';
import '../../video/video_services.dart';
import '../data/gallery_store.dart';
import '../domain/gallery_item.dart';
import '../gallery_services.dart';
import 'gallery_cover.dart';
import 'clip_page.dart';
import 'gallery_folders.dart';
import 'gallery_periods.dart';
import 'gallery_timeline.dart';

/// What Gallery needs from the screen that opens it.
class GalleryHost {
  const GalleryHost({
    required this.library,
    required this.device,
    required this.onBatch,
    this.onStorage,
    this.pickFolder,
  });

  final LocalLibrary library;
  final DeviceLibrary device;

  /// Shows the actions for several files. True when they are done.
  final Future<bool> Function(List<LibraryFile> files) onBatch;

  /// Opens the storage permission page, where there is one.
  final VoidCallback? onStorage;

  /// Asks for a folder on desktop. On Android folders come from the index.
  final Future<String?> Function()? pickFolder;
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
  List<GalleryItem> get known =>
      _known ??= newestFirst(GalleryServices.known(images, video, images.bin));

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
        MaterialPageRoute(
          builder: (_) => ImageViewerScreen.browse(
            gallery: ImageGallery([for (final one in among) one.file], index),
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

  Future<void> _actions(List<GalleryItem> shown) async {
    final files = [
      for (final item in shown)
        if (selection.contains(item.reference)) item.file,
    ];
    if (files.isEmpty) return;
    if (await host.onBatch(files) && mounted) selection.end();
  }

  /// The bar under the list while selecting. Counts only what is shown, so a
  /// file that went away meanwhile is not acted on.
  Widget selectionBar(List<GalleryItem> shown) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) {
      if (!selection.active) return const SizedBox.shrink();
      final references = [for (final item in shown) item.reference];
      final chosen = references.where(selection.contains).length;
      return SelectionBar(
        atBottom: true,
        count: chosen,
        allSelected: references.isNotEmpty && chosen == references.length,
        onCancel: selection.end,
        onToggleAll: () => selection.toggleAll(references),
        onActions: chosen == 0 ? null : () => unawaited(_actions(shown)),
      );
    },
  );

  /// Back ends a selection before it leaves.
  Widget selectable(Widget child) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) => PopScope(
      canPop: !selection.active,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) selection.end();
      },
      child: child,
    ),
  );

  Widget selectButton({required bool enabled}) => IconButton(
    tooltip: 'Select',
    icon: const Icon(Icons.check_box_outlined),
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

  @override
  GalleryHost get host => widget.host;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_tabChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(host.device.refreshIfOlder(_scanAge));
  }

  void _tabChanged() {
    selection.end();
    setState(() {});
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
    final memories = onThisDay(items, widget.now ?? DateTime.now());
    return GalleryTimeline(
      items: items,
      library: host.library,
      store: gallery.store,
      selection: selection,
      now: widget.now,
      reveal: _reveal,
      storageKey: 'gallery library',
      onRefresh: refresh,
      onOpen: (item) => open(item, items),
      header: memories.isEmpty
          ? null
          : _OnThisDay(
              memories: memories,
              onOpen: (items) => open(items.first, items),
            ),
    );
  }

  void _album(String title, GalleryFilter filter, {String? folder}) =>
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => GalleryAlbumScreen(
              host: host,
              title: title,
              filter: filter,
              folder: folder,
              now: widget.now,
            ),
          ),
        ),
      );

  Widget _albums() {
    final items = _items;
    final store = gallery.store;
    List<GalleryItem> where(GalleryFilter filter) =>
        items.where(filter).toList();
    bool camera(GalleryItem item) =>
        item.folder != null && isCameraFolder(item.folder!);
    bool favorite(GalleryItem item) => host.library.isFavorite(item.file);
    bool clip(GalleryItem item) => item.isClip;
    final cards = [
      if (store.camera)
        _AlbumCard(
          title: 'Camera',
          icon: Icons.photo_camera_outlined,
          items: where(camera),
          onTap: () => _album('Camera', camera),
        ),
      _AlbumCard(
        title: 'Favorites',
        icon: Icons.star_outline,
        items: where(favorite),
        onTap: () => _album('Favorites', favorite),
      ),
      _AlbumCard(
        title: 'Clips',
        icon: Icons.play_circle_outline,
        items: where(clip),
        onTap: () => _album('Clips', clip),
      ),
      for (final folder in store.folders)
        _AlbumCard(
          title: folderName(folder),
          icon: Icons.folder_outlined,
          items: where(
            (item) => item.folder != null && isInFolder(item.folder!, folder),
          ),
          onTap: () => _album(
            folderName(folder),
            (item) => item.folder != null && isInFolder(item.folder!, folder),
            folder: folder,
          ),
        ),
      _AlbumCard(
        title: 'Choose folders',
        icon: Icons.create_new_folder_outlined,
        onTap: _folders,
      ),
    ];
    return CoverGrid(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        12 + bottomOverlayClearance(context),
      ),
      itemCount: cards.length,
      itemBuilder: (_, index) => cards[index],
    );
  }

  @override
  Widget build(BuildContext context) => selectable(
    Scaffold(
      appBar: AppBar(
        title: const Text('Gallery'),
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
            Tab(text: 'Albums', height: 40),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            if (loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [_library(), _albums()],
              ),
            ),
            selectionBar(_items),
          ],
        ),
      ),
    ),
  );
}

/// One album, as its own timeline.
class GalleryAlbumScreen extends StatefulWidget {
  const GalleryAlbumScreen({
    super.key,
    required this.host,
    required this.title,
    required this.filter,
    this.folder,
    this.now,
  });

  final GalleryHost host;
  final String title;
  final GalleryFilter filter;

  /// The added folder this album shows, which can be taken out again.
  final String? folder;
  final DateTime? now;

  @override
  State<GalleryAlbumScreen> createState() => _GalleryAlbumScreenState();
}

class _GalleryAlbumScreenState extends State<GalleryAlbumScreen>
    with _GalleryPage<GalleryAlbumScreen> {
  List<GalleryItem>? _shownFrom;
  List<GalleryItem> _shown = const [];

  @override
  GalleryHost get host => widget.host;

  List<GalleryItem> get _items {
    if (!identical(_shownFrom, known)) {
      _shownFrom = known;
      _shown = known
          .where((item) => gallery.shows(item.folder) && widget.filter(item))
          .toList();
    }
    return _shown;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return selectable(
      Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            selectButton(enabled: items.isNotEmpty),
            _SizeMenu(store: gallery.store),
            if (widget.folder case final folder?)
              PopupMenuButton<void>(
                tooltip: 'Album options',
                itemBuilder: (_) => [
                  PopupMenuItem(
                    onTap: () {
                      unawaited(gallery.store.removeFolder(folder));
                      Navigator.of(context).pop();
                    },
                    child: const Text('Take out of Gallery'),
                  ),
                ],
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              Expanded(
                child: items.isEmpty
                    ? const Center(child: Text('Nothing here yet.'))
                    : GalleryTimeline(
                        items: items,
                        library: host.library,
                        store: gallery.store,
                        selection: selection,
                        now: widget.now,
                        onRefresh: refresh,
                        onOpen: (item) => open(item, items),
                      ),
              ),
              selectionBar(items),
            ],
          ),
        ),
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

class _OnThisDay extends StatelessWidget {
  const _OnThisDay({required this.memories, required this.onOpen});

  final List<({int years, List<GalleryItem> items})> memories;
  final ValueChanged<List<GalleryItem>> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Semantics(
            header: true,
            child: Text('On this day', style: theme.textTheme.titleMedium),
          ),
        ),
        SizedBox(
          height: 168,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: memories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final (:years, :items) = memories[index];
              final label = years == 1 ? '1 year ago' : '$years years ago';
              return Semantics(
                button: true,
                label: '$label, ${countOf(items.length)}',
                excludeSemantics: true,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox(
                    width: 128,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GalleryCover(item: items.first),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.center,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x00000000), Color(0xCC000000)],
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.bottomLeft,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              label,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        Material(
                          type: MaterialType.transparency,
                          child: InkWell(onTap: () => onOpen(items)),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

String countOf(int count) => '$count ${count == 1 ? 'item' : 'items'}';

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.title,
    required this.icon,
    required this.onTap,
    this.items,
  });

  final String title;
  final IconData icon;
  final VoidCallback onTap;

  /// Null for a card that is not an album.
  final List<GalleryItem>? items;

  @override
  Widget build(BuildContext context) => CoverCard(
    title: title,
    icon: icon,
    detail: items == null ? null : countOf(items!.length),
    cover: switch (items?.firstOrNull) {
      final cover? => GalleryCover(key: ValueKey(cover.reference), item: cover),
      null => null,
    },
    onTap: onTap,
  );
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.loading,
    required this.limited,
    required this.onStorage,
    required this.onFolders,
  });

  final bool loading;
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
