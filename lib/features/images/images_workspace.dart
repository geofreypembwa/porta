import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/brisk_artwork.dart';
import '../../shared/brisk_library.dart';
import '../../shared/dock_insets.dart';
import '../../shared/scroll_peek.dart';
import '../device_library/device_library.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import 'data/image_library.dart';
import 'domain/image_item.dart';
import 'image_services.dart';
import 'image_thumbnail.dart';

/// The orders Images offers. The name is what [ImageStore] keeps.
enum ImageSort {
  date('Date', descendingFirst: true),
  name('Name'),
  size('Size', descendingFirst: true);

  const ImageSort(this.label, {this.descendingFirst = false});
  final String label;
  final bool descendingFirst;

  static ImageSort of(String? name) => values.asNameMap()[name] ?? date;
}

/// Pictures in the order they are shown, with a heading above each group.
typedef ImageSection = ({String? title, List<ImageItem> items});

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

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
      ImageSort.size =>
        sign *
            (a.$1.details.byteLength ?? -1).compareTo(
              b.$1.details.byteLength ?? -1,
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
    final title = date == null
        ? 'No date'
        : '${_months[date.month - 1]} ${date.year}';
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
  final _selected = <Uri>{};
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _collapse = ScrollCollapseTracker();
  ImageServices? _services;
  Timer? _debounce;
  String _query = '';
  bool _exploring = false;
  bool _favorites = false;
  bool _searching = false;
  bool _selecting = false;
  String? _folder;
  String? _format;

  /// Goes up when the library or Favorites changed, so [_sections] and
  /// [_images] are worked out again only then.
  int _revision = 0;
  (int, List<ImageItem>)? _imagesFor;
  Object? _sectionsKey;
  List<ImageSection> _sectionsFor = const [];

  ImageLibrary? get _catalog => _services?.loadedLibrary;

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_changed);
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

  void _changed() {
    if (mounted) setState(() => _revision++);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.library.removeListener(_changed);
    _stopListening();
    _debounce?.cancel();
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save image preferences.')),
        );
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
      if (isImageName(file.details.name)) {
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

  (ImageSort, bool) get _order {
    final saved = _services?.store.sortFor('all');
    final sort = ImageSort.of(saved?.$1);
    return (sort, saved?.$2 ?? sort.descendingFirst);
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
    );
    if (key == _sectionsKey) return _sectionsFor;
    final query = _query.toLowerCase();
    final sections = arrangeImages(
      _images.where(
        (item) =>
            (!_favorites || widget.library.isFavorite(item.file)) &&
            (_folder == null || item.folder == _folder) &&
            (_format == null ||
                (item.extension == 'jpg' ? 'jpeg' : item.extension) ==
                    _format) &&
            (query.isEmpty ||
                item.name.toLowerCase().contains(query) ||
                (item.folder?.toLowerCase().contains(query) ?? false)),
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
      _favorites = false;
    });
    _tabs.index = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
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
    _favorites = false;
    _collapse.reset();
  });

  void _endSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _toggle(ImageItem item) => setState(() {
    _selecting = true;
    if (!_selected.remove(item.reference)) _selected.add(item.reference);
  });

  Future<void> _actions() async {
    final files = [
      for (final item in _images)
        if (_selected.contains(item.reference)) item.file,
    ];
    if (files.isEmpty) return;
    final done = await widget.onBatch?.call(files) ?? false;
    if (done && mounted) _endSelection();
  }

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
      canPop: _folder == null && !_favorites && !_selecting && !_searching,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_selecting) {
          _endSelection();
        } else {
          setState(() {
            if (_searching) {
              _closeSearch();
            } else {
              _folder = null;
              _favorites = false;
            }
          });
        }
      },
      child: Scaffold(
        appBar: briskLibraryBar(
          context,
          title: 'Images',
          exploring: _exploring,
          onSearch: () => _showSearch(),
          onSwitch: () => setState(() {
            _folder = null;
            _favorites = false;
            _closeSearch();
            _exploring = !_exploring;
            _selecting = false;
            _selected.clear();
            _collapse.reset();
          }),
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
                if (!_exploring && !_favorites && !_searching)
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
                    ],
                  ),
                if (_searching) ..._searchBar(),
                Expanded(
                  child: _exploring || _favorites || _searching
                      ? _exploring && _folder == null && _query.isEmpty
                            ? _folders()
                            : _files()
                      : TabBarView(
                          controller: _tabs,
                          children: [_files(), _folders()],
                        ),
                ),
                if (_selecting) _selectionBar(),
              ],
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
              : 'Search ${_folderName(_folder!)}',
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
              for (final format in const [
                null,
                'jpeg',
                'png',
                'webp',
                'gif',
                'bmp',
                'heic',
              ])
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
    final folders = <String, int>{};
    for (final item in _images) {
      final folder = item.folder;
      if (folder != null && folder.isNotEmpty) {
        folders.update(folder, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final entries = folders.keys.toList()
      ..sort(
        (a, b) =>
            _folderName(a)
                .toLowerCase()
                .compareTo(_folderName(b).toLowerCase()),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_exploring) const BriskExploreHeading(title: 'images'),
        Expanded(
          child: BriskLibraryFolders(
            folders: [
              for (final folder in entries)
                (
                  name: _folderName(folder),
                  count: folders[folder]!,
                  open: () => _browseFolder(folder),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _folderName(String folder) =>
      folder
          .split(RegExp(r'[/\\]'))
          .where((part) => part.isNotEmpty)
          .lastOrNull ??
      folder;

  // Selecting -----------------------------------------------------------------

  Widget _selectionBar() {
    final shown = [
      for (final section in _sections)
        for (final item in section.items) item.reference,
    ];
    final all = shown.isNotEmpty && shown.every(_selected.contains);
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Cancel selection',
                onPressed: _endSelection,
                icon: const Icon(Icons.close),
              ),
              Expanded(
                child: Text(
                  '${_selected.length} selected',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: () => setState(
                  () => all
                      ? _selected.removeAll(shown)
                      : _selected.addAll(shown),
                ),
                child: Text(all ? 'Select none' : 'Select all'),
              ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: _selected.isEmpty || widget.onBatch == null
                    ? null
                    : () => unawaited(_actions()),
                child: const Text('Actions'),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }

  // The pictures --------------------------------------------------------------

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
                    : _folder != null
                    ? _folderName(_folder!)
                    : _searching
                    ? '$count found'
                    : 'All images · $count',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            PopupMenuButton<ImageSort>(
              tooltip: 'Sort images',
              icon: const Icon(Icons.sort),
              onSelected: (value) => _savePreference(
                store.setSort(
                  'all',
                  value.name,
                  // Choosing the current order again turns it around.
                  value == sort ? !descending : value.descendingFirst,
                ),
              ),
              itemBuilder: (_) => [
                for (final value in ImageSort.values)
                  PopupMenuItem(
                    value: value,
                    child: Row(
                      children: [
                        Expanded(child: Text(value.label)),
                        if (value == sort)
                          Icon(
                            descending
                                ? Icons.arrow_downward
                                : Icons.arrow_upward,
                            size: 18,
                            semanticLabel: descending
                                ? 'Descending'
                                : 'Ascending',
                          ),
                      ],
                    ),
                  ),
              ],
            ),
            IconButton(
              tooltip: 'Select images',
              icon: const Icon(Icons.check_box_outlined),
              onPressed: count == 0 || _selecting
                  ? null
                  : () => setState(() => _selecting = true),
            ),
            IconButton(
              tooltip: grid ? 'List view' : 'Grid view',
              icon: Icon(grid ? Icons.view_list_outlined : Icons.grid_view),
              onPressed: () => _savePreference(store.setGrid('all', !grid)),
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

  Widget _files() {
    final sections = _sections;
    final count = sections.fold(0, (total, s) => total + s.items.length);
    final catalog = _catalog;
    final loading = catalog?.loading ?? false;
    final grid = _services!.store.gridFor('all');
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        key: PageStorageKey('images:$_folder:$_favorites:$_searching'),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _controls(count),
                  if (loading || widget.device.running)
                    const LinearProgressIndicator(minHeight: 2),
                  if (catalog?.truncated ?? false)
                    const Text(
                      'Showing the first ${ImageLibrary.maxImages} images.',
                    ),
                  if (widget.device.access == DeviceAccess.limited &&
                      widget.onStorage != null)
                    TextButton(
                      onPressed: widget.onStorage,
                      child: const Text('Library & storage'),
                    ),
                  if (count == 0 && !loading)
                    LibraryEmpty(
                      message: _query.isNotEmpty || _format != null
                          ? 'No matching images.'
                          : 'No images here yet.',
                      onOpen: widget.onPick,
                    ),
                ],
              ),
            ),
          ),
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
            if (grid)
              SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 140,
                  mainAxisSpacing: 2,
                  crossAxisSpacing: 2,
                ),
                itemCount: section.items.length,
                itemBuilder: (context, index) => _cell(section.items[index]),
              )
            else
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

  Widget _cell(ImageItem item) {
    final colors = Theme.of(context).colorScheme;
    final chosen = _selected.contains(item.reference);
    return Semantics(
      label: item.name,
      image: true,
      button: true,
      selected: _selecting ? chosen : null,
      child: Stack(
        key: ValueKey(item.reference),
        fit: StackFit.expand,
        children: [
          AnimatedPadding(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.all(chosen ? 10 : 0),
            child: ImageThumbnail(file: item.file, version: item.signature),
          ),
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => _selecting ? _toggle(item) : _open(item),
              onLongPress: () => _toggle(item),
            ),
          ),
          if (_selecting)
            IgnorePointer(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Color(0x66000000),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      chosen
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: chosen ? colors.primary : Colors.white,
                    ),
                  ),
                ),
              ),
            )
          else if (widget.library.isFavorite(item.file))
            const IgnorePointer(
              child: Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: EdgeInsets.all(5),
                  child: Icon(
                    Icons.star,
                    size: 16,
                    color: Colors.white,
                    shadows: [Shadow(blurRadius: 4)],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(ImageItem item) => ListTile(
    key: ValueKey(item.reference),
    selected: _selected.contains(item.reference),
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
        if (item.date case final date?)
          '${date.day} ${_months[date.month - 1].substring(0, 3)} ${date.year}',
      ].nonNulls.join(' · '),
    ),
    onTap: () => _selecting ? _toggle(item) : _open(item),
    onLongPress: () => _toggle(item),
    trailing: _selecting
        ? Checkbox(
            value: _selected.contains(item.reference),
            onChanged: (_) => _toggle(item),
          )
        : IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: 'File actions',
            onPressed: () => widget.onMenu(item.file),
          ),
  );
}
