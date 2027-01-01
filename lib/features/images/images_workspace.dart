import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/folder_card.dart';
import '../../shared/name_search.dart';
import '../../shared/busy_line.dart';
import '../../shared/back_steps.dart';
import '../../shared/brisk_artwork.dart';
import '../../shared/brisk_library.dart';
import '../../shared/cover_card.dart';
import '../../shared/dock_insets.dart';
import '../../shared/file_labels.dart';
import '../../shared/list_notice.dart';
import '../../shared/messages.dart';
import '../../shared/picture_timeline.dart';
import '../../shared/scroll_peek.dart';
import '../../shared/selection_bar.dart';
import '../../shared/sort_sheet.dart';
import '../device_library/device_library.dart';
import '../library/local_library.dart';
import 'data/image_library.dart';
import 'domain/image_groups.dart';
import 'domain/image_item.dart';
import 'formats/detect.dart';
import 'image_services.dart';
import 'image_thumbnail.dart';
import 'tools/clean_up_screen.dart';

/// The orders Images offers. The name is what [ImageStore] keeps.
enum ImageSort implements SortChoice {
  date('Date', SortWords.date),
  name('Name', SortWords.text),
  size('Size', SortWords.size);

  const ImageSort(this.label, this.words);

  @override
  final String label;
  @override
  final SortWords words;

  static ImageSort of(String? name) => values.asNameMap()[name] ?? date;
}

/// Pictures in the order they are shown, with a heading above each group.
typedef ImageSection = PictureSection<ImageItem>;

String _monthOf(DateTime? date) =>
    date == null ? 'No date' : '${monthNames[date.month - 1]} ${date.year}';

/// Sorts [items] and, for [ImageSort.date], groups them by month. Pictures
/// without a date come last in either direction.
List<ImageSection> arrangeImages(
  Iterable<ImageItem> items,
  ImageSort sort, {
  required bool descending,
}) {
  // Dates may be read from the name, so each is worked out once.
  final keyed = [for (final item in items) (item, item.date)];
  final sign = descending ? -1 : 1;
  int byName(ImageItem a, ImageItem b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());
  keyed.sort((a, b) {
    final order = switch (sort) {
      ImageSort.name => sign * byName(a.$1, b.$1),
      ImageSort.size => compareKnown<num>(
        a.$1.details.byteLength,
        b.$1.details.byteLength,
        descending: descending,
      ),
      ImageSort.date => switch ((a.$2, b.$2)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final left?, final right?) => sign * left.compareTo(right),
      },
    };
    return order != 0 ? order : byName(a.$1, b.$1);
  });
  if (sort != ImageSort.date) {
    return [
      (title: null, items: [for (final (item, _) in keyed) item]),
    ];
  }
  final sections = <ImageSection>[];
  for (final (item, date) in keyed) {
    final title = _monthOf(date);
    if (sections.isEmpty || sections.last.title != title) {
      sections.add((title: title, items: []));
    }
    sections.last.items.add(item);
  }
  return sections;
}

/// Images: every picture PORTA knows, by date, folder or search. It is
/// complete by design; memories belong to Gallery.
class ImagesWorkspace extends StatefulWidget {
  const ImagesWorkspace({
    super.key,
    required this.library,
    required this.device,
    required this.onOpen,
    this.onOpenIn,
    this.onBatch,
    required this.onPick,
    required this.onMenu,
    required this.onSettings,
    required this.onStorage,
  });

  final LocalLibrary library;
  final DeviceLibrary device;
  final ValueChanged<LibraryFile> onOpen;

  /// Opens an image with the list it came from, so the viewer can offer the
  /// pictures beside it. Falls back to [onOpen] when null.
  final void Function(LibraryFile file, List<LibraryFile> among)? onOpenIn;

  /// Shows the actions for several pictures. True when they are done and the
  /// selection can go.
  final Future<bool> Function(List<LibraryFile> files)? onBatch;
  final VoidCallback onPick;
  final ValueChanged<LibraryFile> onMenu;
  final VoidCallback onSettings;
  final VoidCallback? onStorage;

  @override
  State<ImagesWorkspace> createState() => _ImagesWorkspaceState();
}

class _ImagesWorkspaceState extends State<ImagesWorkspace>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// Photos are taken all the time, so an older scan is not shown for long.
  static const _scanAge = Duration(minutes: 1);

  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _selection = PictureSelection();
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _collapse = ScrollCollapseTracker();
  ImageServices? _services;
  Timer? _debounce;
  String _query = '';
  bool _exploring = false;
  bool _favorites = false;
  ImageKind? _kind;
  bool _searching = false;
  String? _folder;
  String? _format;

  /// Goes up when the library or Favorites changed, so [_sections] and
  /// [_images] are worked out again only then.
  int _revision = 0;
  (int, List<ImageItem>)? _imagesFor;
  (int, List<ImageKind>)? _kindsFor;
  (int, List<ImageFolder>)? _foldersFor;
  Object? _sectionsKey;
  List<ImageSection> _sectionsFor = const [];

  bool get _filtered => _favorites || _kind != null;

  ImageLibrary? get _catalog => _services?.loadedLibrary;

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_changed);
    _selection.addListener(_selectionChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.device.refreshIfOlder(_scanAge));
  }

  /// Back from the camera or another app, there may be new photos.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.device.refreshIfOlder(_scanAge));
    }
  }

  Future<void> _refresh() => widget.device.access == DeviceAccess.granted
      ? widget.device.refresh()
      : _catalog?.reload() ?? Future.value();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = ImageScope.of(context);
    if (identical(_services, services)) return;
    _stopListening();
    _services = services;
    services.store.addListener(_changed);
    services.bin.addListener(_changed);
    _catalog?.addListener(_changed);
    unawaited(_catalog?.ensureLoaded());
  }

  void _stopListening() {
    _services?.store.removeListener(_changed);
    _services?.bin.removeListener(_changed);
    _catalog?.removeListener(_changed);
  }

  void _selectionChanged() => setState(() {});

  void _changed() {
    if (mounted) setState(() => _revision++);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.library.removeListener(_changed);
    _stopListening();
    _debounce?.cancel();
    _selection.dispose();
    _search.dispose();
    _focus.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _savePreference(Future<void> change) async {
    try {
      await change;
    } on Exception {
      if (mounted) {
        showMessage(context, 'Couldn’t save image preferences.');
      }
    }
  }

  // What is shown -------------------------------------------------------------

  /// The catalog, plus files opened or saved since it was read.
  List<ImageItem> get _images {
    if (_imagesFor case (final revision, final images)
        when revision == _revision) {
      return images;
    }
    final binned = {
      for (final item in _services?.bin.items ?? const []) item.original,
    };
    final images = <Uri, ImageItem>{
      for (final item in _catalog?.items ?? const <ImageItem>[])
        item.reference: item,
    };
    for (final file in widget.library.knownFiles) {
      if (isImageName(file.details.name) &&
          !(_catalog?.isMissing(file.reference) ?? false)) {
        images.putIfAbsent(
          file.reference,
          () => ImageItem.fromLibraryFile(file),
        );
      }
    }
    images.removeWhere((reference, _) => binned.contains(reference));
    final list = images.values.toList();
    _imagesFor = (_revision, list);
    return list;
  }

  /// The formats among the pictures, so no chip leads to an empty list.
  Set<String> get _formats => {
    for (final item in _images) _formatName(item.extension),
  };

  /// One name for the ways a format is written, and one for all camera RAW.
  static String _formatName(String? extension) => switch (extension) {
    'jpg' => 'jpeg',
    'tif' => 'tiff',
    'heif' => 'heic',
    'svgz' => 'svg',
    'psb' => 'psd',
    'cur' => 'ico',
    'pbm' || 'pgm' || 'ppm' => 'pnm',
    final other? when rawExtensions.contains(other) => 'raw',
    final other => other ?? '',
  };

  /// A chip for each format there is: the common ones first, then the rest.
  List<String> get _formatChips {
    const common = [
      'jpeg',
      'png',
      'webp',
      'gif',
      'bmp',
      'heic',
      'avif',
      'svg',
      'tiff',
      'psd',
      'ico',
      'raw',
    ];
    final there = {..._formats, ?_format}..remove('');
    final rest = there.where((format) => !common.contains(format)).toList()
      ..sort();
    return [...common.where(there.contains), ...rest];
  }

  /// The filters that would show something.
  List<ImageKind> get _kinds {
    if (_kindsFor case (final revision, final kinds)
        when revision == _revision) {
      return kinds;
    }
    final kinds = [
      for (final kind in ImageKind.values)
        if (_images.any(kind.includes)) kind,
    ];
    _kindsFor = (_revision, kinds);
    return kinds;
  }

  List<ImageFolder> get _allFolders {
    if (_foldersFor case (final revision, final folders)
        when revision == _revision) {
      return folders;
    }
    final folders = imageFolders(_images);
    _foldersFor = (_revision, folders);
    return folders;
  }

  /// Large pictures are looked for by size, so that list has its own order.
  String get _sortContext => _kind == ImageKind.large ? 'large' : 'all';

  ImageSort get _usualSort =>
      _kind == ImageKind.large ? ImageSort.size : ImageSort.date;

  (ImageSort, bool) get _order {
    final saved = _services?.store.sortFor(_sortContext);
    final sort = saved == null ? _usualSort : ImageSort.of(saved.$1);
    return (sort, saved?.$2 ?? sort.words.bigEndFirst);
  }

  List<ImageSection> get _sections {
    final (sort, descending) = _order;
    final key = (
      _revision,
      sort,
      descending,
      _query,
      _folder,
      _format,
      _favorites,
      _kind,
    );
    if (key == _sectionsKey) return _sectionsFor;
    final query = _query.toLowerCase();
    final sections = arrangeImages(
      _images.where(
        (item) =>
            (!_favorites || widget.library.isFavorite(item.file)) &&
            (_kind?.includes(item) ?? true) &&
            (_folder == null || item.folder == _folder) &&
            (_format == null || _formatName(item.extension) == _format) &&
            (query.isEmpty || matchesWords(query, [item.name, item.folder])),
      ),
      sort,
      descending: descending,
    );
    _sectionsKey = key;
    return _sectionsFor = sections;
  }

  // Moving around -------------------------------------------------------------

  void _showSearch({bool inFolder = false}) {
    setState(() {
      _searching = true;
      _exploring = inFolder;
      if (!inFolder) _folder = null;
      _clearFilter();
    });
    _tabs.index = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _clearFilter() {
    _favorites = false;
    _kind = null;
  }

  void _closeSearch() {
    _debounce?.cancel();
    _search.clear();
    _query = '';
    _format = null;
    _searching = false;
  }

  void _typed(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _query = text.trim());
    });
  }

  void _browseFolder(String folder) => setState(() {
    _exploring = true;
    _folder = folder;
    _clearFilter();
    _collapse.reset();
  });

  Future<void> _actions() async {
    final files = [
      for (final section in _sections)
        for (final item in section.items)
          if (_selection.contains(item.reference)) item.file,
    ];
    if (files.isEmpty) return;
    final done = await widget.onBatch?.call(files) ?? false;
    if (done && mounted) _selection.end();
  }

  void _cleanUp() => unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CleanUpScreen(
          items: _images,
          library: widget.library,
          onOpen: widget.onOpen,
          onChanged: () => unawaited(_catalog?.reload()),
        ),
      ),
    ),
  );

  void _open(ImageItem item) {
    // Or the keyboard comes back with the list when the viewer closes.
    _focus.unfocus();
    final open = widget.onOpenIn;
    if (open == null) {
      widget.onOpen(item.file);
      return;
    }
    open(item.file, [
      for (final section in _sections)
        for (final item in section.items) item.file,
    ]);
  }

  bool _onScroll(ScrollNotification notification) {
    if (_collapse.handle(notification, minExtent: 160)) setState(() {});
    return false;
  }

  @override
  Widget build(BuildContext context) => BriskLibrarySearchShortcut(
    onSearch: () => _showSearch(),
    child: PopScope(
      canPop:
          _folder == null && !_filtered && !_selection.active && !_searching,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_selection.active) {
          _selection.end();
        } else if (_searching || !backStepFirst(context)) {
          setState(() {
            if (_searching) {
              _closeSearch();
            } else {
              _folder = null;
              _clearFilter();
            }
          });
        }
      },
      child: BackSteps(
        enabled: !_searching && !_selection.active,
        tabs: _folder == null && !_filtered ? _tabs : null,
        child: Scaffold(
          appBar: briskLibraryBar(
            context,
            title: 'Images',
            exploring: _exploring,
            onSearch: () => _showSearch(),
            onSwitch: () {
              _selection.end();
              setState(() {
                _folder = null;
                _clearFilter();
                _closeSearch();
                _exploring = !_exploring;
                _collapse.reset();
              });
            },
            onSettings: widget.onSettings,
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_exploring && !_filtered && !_searching)
                    BriskLibraryHeader(
                      title: 'Images',
                      detail:
                          "${_images.length} ${_images.length == 1 ? 'image' : 'images'}",
                      artwork: BriskArtwork.photos,
                      controller: _tabs,
                      tabs: const ['All images', 'Folders'],
                      compact: _collapse.collapsed,
                      collections: [
                        ActionChip(
                          label: const Text('Favorites'),
                          onPressed: () => setState(() => _favorites = true),
                        ),
                        for (final kind in _kinds)
                          ActionChip(
                            label: Text(kind.label),
                            onPressed: () => setState(() => _kind = kind),
                          ),
                        if (_images.isNotEmpty)
                          ActionChip(
                            avatar: const Icon(
                              Icons.cleaning_services_outlined,
                            ),
                            label: const Text('Clean up pictures'),
                            onPressed: _cleanUp,
                          ),
                      ],
                    ),
                  if (_searching) ..._searchBar(),
                  Expanded(
                    child: _exploring || _filtered || _searching
                        ? _exploring && _folder == null && _query.isEmpty
                              ? _folders()
                              : _files()
                        : TabBarView(
                            controller: _tabs,
                            children: [_files(), _folders()],
                          ),
                  ),
                  if (_selection.active) _selectionBar(),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _searchBar() => [
    Padding(
      padding: const EdgeInsets.all(12),
      child: TextField(
        controller: _search,
        focusNode: _focus,
        onChanged: _typed,
        decoration: InputDecoration(
          labelText: _folder == null
              ? 'Search images'
              : 'Search ${imageFolderName(_folder!)}',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(
            tooltip: 'Close search',
            icon: const Icon(Icons.close),
            onPressed: () => setState(_closeSearch),
          ),
        ),
      ),
    ),
    // A phone on its side with the keyboard open keeps its room for results.
    if (MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom >=
        briskChipsMinHeight)
      ScrollPeek(
        peekId: 'images formats',
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            spacing: 8,
            children: [
              for (final format in [null, ..._formatChips])
                FilterChip(
                  label: Text(format?.toUpperCase() ?? 'All formats'),
                  selected: _format == format,
                  onSelected: (_) => setState(() => _format = format),
                ),
              if (_folder != null)
                TextButton(
                  onPressed: () => _showSearch(),
                  child: const Text('Search all'),
                ),
            ],
          ),
        ),
      ),
  ];

  Widget _folders() {
    final folders = _allFolders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_exploring) const BriskExploreHeading(title: 'images'),
        Expanded(
          child: folders.isEmpty
              ? const BriskLibraryFolders(folders: [])
              : CoverGrid(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    12,
                    12,
                    12 + bottomOverlayClearance(context),
                  ),
                  itemCount: folders.length,
                  itemBuilder: (context, index) {
                    final folder = folders[index];
                    return FolderCard(
                      key: ValueKey(folder.path),
                      grid: true,
                      name: folder.name,
                      detail: folderDetail(
                        '${folder.count} '
                        '${folder.count == 1 ? 'image' : 'images'}',
                        [folder.bytes],
                      ),
                      where: folder.within == null
                          ? null
                          : 'in ${folder.within}',
                      cover: ImageThumbnail(
                        file: folder.cover.file,
                        version: folder.cover.signature,
                      ),
                      onTap: () => _browseFolder(folder.path),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // Selecting -----------------------------------------------------------------

  /// Counts only what is shown, so a file that went away is not acted on.
  Widget _selectionBar() {
    final shown = [
      for (final section in _sections)
        for (final item in section.items) item.reference,
    ];
    final chosen = shown.where(_selection.contains).length;
    return SelectionBar(
      atBottom: true,
      count: chosen,
      allSelected: shown.isNotEmpty && chosen == shown.length,
      onCancel: _selection.end,
      onToggleAll: () => _selection.toggleAll(shown),
      onActions: chosen == 0 || widget.onBatch == null
          ? null
          : () => unawaited(_actions()),
    );
  }

  // The pictures --------------------------------------------------------------

  static const _asList = -1;

  void _setView(int view) => unawaited(
    _savePreference(() async {
      final store = _services!.store;
      await store.setGrid('all', view != _asList);
      if (view != _asList) await store.setDensity(view);
    }()),
  );

  Widget _controls(int count) {
    final (sort, descending) = _order;
    final store = _services!.store;
    final grid = store.gridFor('all');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _favorites
                    ? 'Favorite images'
                    : _kind != null
                    ? '${_kind!.label} · $count'
                    : _folder != null
                    ? imageFolderName(_folder!)
                    : _searching
                    ? '$count found'
                    : 'All images · $count',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            SortButton(
              options: ImageSort.values,
              sort: sort,
              descending: descending,
              changed:
                  sort != _usualSort || descending != sort.words.bigEndFirst,
              onChanged: (sort, descending) => _savePreference(
                store.setSort(_sortContext, sort.name, descending),
              ),
            ),
            // The sizes are also a pinch away, but not with a mouse, a
            // keyboard or a screen reader.
            PopupMenuButton<int>(
              tooltip: 'View',
              icon: Icon(grid ? Icons.grid_view : Icons.view_list_outlined),
              initialValue: grid ? store.density : _asList,
              onSelected: _setView,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0, child: Text('Large pictures')),
                PopupMenuItem(value: 1, child: Text('Medium pictures')),
                PopupMenuItem(value: 2, child: Text('Small pictures')),
                PopupMenuItem(value: _asList, child: Text('List')),
              ],
            ),
            IconButton(
              tooltip: 'Select images',
              icon: const Icon(Icons.checklist),
              onPressed: count == 0 || _selection.active
                  ? null
                  : _selection.start,
            ),
          ],
        ),
        if (_folder != null && !_searching)
          OutlinedButton.icon(
            onPressed: () => _showSearch(inFolder: true),
            icon: const Icon(Icons.search),
            label: const Text('Search this folder'),
          ),
      ],
    );
  }

  /// What stands above the pictures, in the grid and in the list.
  Widget _top(int count) {
    final catalog = _catalog;
    final loading = catalog?.loading ?? false;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _controls(count),
          BusyLine(busy: loading || widget.device.running),
          if (catalog?.truncated ?? false)
            const Text('Showing the first ${ImageLibrary.maxImages} images.'),
          if (widget.device.access == DeviceAccess.limited &&
              widget.onStorage != null)
            TextButton(
              onPressed: widget.onStorage,
              child: const Text('Library & storage'),
            ),
          if (count == 0 && !loading)
            ListNotice(
              _query.isNotEmpty || _format != null
                  ? 'No matching images.'
                  : _favorites
                  ? 'No favorite images yet.'
                  : 'No images here yet.',
              actions: [
                TextButton(
                  onPressed: widget.onPick,
                  child: const Text('Choose a file'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _files() {
    final sections = _sections;
    final store = _services!.store;
    final count = sections.fold(0, (total, s) => total + s.items.length);
    final place = '$_folder:$_favorites:$_kind:$_searching';
    if (store.gridFor('all')) {
      return PictureTimeline<ImageItem>(
        key: ValueKey(place),
        storageKey: 'images:$place',
        sections: sections,
        referenceOf: (item) => item.reference,
        placeOf: _placeOf,
        density: store.density,
        onDensity: (value) =>
            unawaited(_savePreference(store.setDensity(value))),
        selection: _selection,
        onRefresh: _refresh,
        header: _top(count),
        cell: (item, size) => PictureCell(
          reference: item.reference,
          label: item.name,
          size: size,
          cover: ImageThumbnail(file: item.file, version: item.signature),
          selection: _selection,
          favorite: widget.library.isFavorite(item.file),
          onOpen: () => _open(item),
        ),
      );
    }
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        key: PageStorageKey('images list:$place'),
        slivers: [
          SliverToBoxAdapter(child: _top(count)),
          for (final section in sections) ...[
            if (section.title case final title?)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                ),
              ),
            SliverList.builder(
              itemCount: section.items.length,
              itemBuilder: (context, index) => _row(section.items[index]),
            ),
          ],
          SliverToBoxAdapter(
            child: SizedBox(height: bottomOverlayClearance(context)),
          ),
        ],
      ),
    );
  }

  /// Where the handle at the side has got to, in the words of the order.
  String _placeOf(ImageItem item) => switch (_order.$1) {
    ImageSort.date => _monthOf(item.date),
    ImageSort.name => item.name.characters.first.toUpperCase(),
    ImageSort.size => item.details.sizeLabel,
  };

  Widget _row(ImageItem item) => ListTile(
    key: ValueKey(item.reference),
    selected: _selection.contains(item.reference),
    leading: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox.square(
        dimension: 52,
        child: ImageThumbnail(file: item.file, version: item.signature),
      ),
    ),
    title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [
        item.extension?.toUpperCase(),
        if (item.details.byteLength != null) item.details.sizeLabel,
        if (item.date case final date?) dateLabel(date),
      ].nonNulls.join(' · '),
    ),
    onTap: () =>
        _selection.active ? _selection.toggle(item.reference) : _open(item),
    onLongPress: () => _selection.toggle(item.reference),
    trailing: _selection.active
        ? Checkbox(
            value: _selection.contains(item.reference),
            onChanged: (_) => _selection.toggle(item.reference),
          )
        : IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: 'More options for ${item.file.details.name}',
            onPressed: () => widget.onMenu(item.file),
          ),
  );
}
