import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/bottom_chrome.dart';
import '../../shared/brisk_artwork.dart';
import '../../shared/brisk_library.dart';
import '../../shared/collapsing_header.dart';
import '../../shared/storage_folders.dart';
import '../device_library/device_library.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import 'data/image_library.dart';
import 'data/image_store.dart';
import 'image_services.dart';
import 'image_thumbnail.dart';

class ImagesWorkspace extends StatefulWidget {
  const ImagesWorkspace({
    super.key,
    required this.library,
    required this.device,
    required this.onOpen,
    this.onOpenIn,
    required this.onPick,
    required this.onMenu,
    required this.onSettings,
    required this.onStorage,
  });

  final LocalLibrary library;
  final DeviceLibrary device;
  final ValueChanged<LibraryFile> onOpen;

  /// Opens an image with the list it came from, so the viewer can offer
  /// Previous and Next. Falls back to [onOpen] when null.
  final void Function(LibraryFile file, List<LibraryFile> among)? onOpenIn;
  final VoidCallback onPick;
  final ValueChanged<LibraryFile> onMenu;
  final VoidCallback onSettings;
  final VoidCallback? onStorage;

  @override
  State<ImagesWorkspace> createState() => _ImagesWorkspaceState();
}

class _ImagesWorkspaceState extends State<ImagesWorkspace>
    with TickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  // Library hides its banner, tabs and chips with the scroll, top first,
  // as Audio does.
  late final _header = CollapsingHeaderController(this);
  final _indexed = <Uri, DeviceFile>{};
  final _selected = <Uri>{};
  final _search = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  (DeviceAccess, DateTime?, bool)? _deviceState;
  int _request = 0;
  int _offset = 0;
  bool _more = false;
  bool _loading = false;
  bool _failed = false;
  bool _exploring = false;
  bool _favorites = false;
  bool _searching = false;
  bool _selecting = false;
  String? _folder;
  ImageLibrary? _localImages;
  ImageStore? _store;
  String _indexOrder = 'name';
  String get _order => _store?.sortFor('all')?.$1 == 'size' ? 'size' : 'name';
  bool get _grid => _store?.gridFor('all') ?? false;
  String? _format;

  @override
  void initState() {
    super.initState();
    widget.device.addListener(_deviceChanged);
    _deviceChanged();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final services = ImageScope.of(context);
    if (identical(_store, services.store)) return;
    _store?.removeListener(_preferencesChanged);
    _store = services.store..addListener(_preferencesChanged);
    final catalog = services.loadedLibrary;
    _localImages = catalog != null && !catalog.deviceIndex ? catalog : null;
    unawaited(_localImages?.ensureLoaded());
    _preferencesChanged();
  }

  void _preferencesChanged() {
    if (_indexOrder == _order) return;
    _indexOrder = _order;
    unawaited(_load(reset: true));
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

  @override
  void dispose() {
    widget.device.removeListener(_deviceChanged);
    _store?.removeListener(_preferencesChanged);
    _debounce?.cancel();
    _search.dispose();
    _focus.dispose();
    _tabs.dispose();
    _header.dispose();
    super.dispose();
  }

  void _deviceChanged() {
    final device = widget.device;
    final current = (device.access, device.lastScan, device.running);
    if (_deviceState == current) return;
    _deviceState = current;
    unawaited(_load(reset: true));
  }

  Future<void> _load({bool reset = false}) async {
    if (_loading && !reset) return;
    final request = ++_request;
    setState(() {
      if (reset) {
        _indexed.clear();
        _offset = 0;
        _more = false;
      }
      _failed = false;
      _loading = widget.device.access == DeviceAccess.granted;
    });
    if (!_loading) return;
    try {
      final page = await widget.device.page(
        kind: 'images',
        volume: null,
        query: _search.text.trim(),
        order: _order,
        offset: _offset,
      );
      if (!mounted || request != _request) return;
      setState(() {
        for (final item in page.files) {
          _indexed[item.file.reference] = item;
        }
        _offset += page.pageSize;
        _more = page.hasMore;
      });
    } on PlatformException {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  /// The storage volume name of [file], when the device index or the local
  /// image library knows it.
  String? _volume(LibraryFile file) =>
      _indexed[file.reference]?.volume ??
      _localImages?.item(file.reference)?.volume;

  String? _parent(LibraryFile file) {
    final indexed = _indexed[file.reference];
    if (indexed != null) return indexed.parent;
    final local = _localImages?.item(file.reference)?.folder;
    if (local != null) return local;
    return file.reference.scheme == 'file'
        ? file.reference.resolve('.').toFilePath()
        : null;
  }

  Iterable<LibraryFile> get _images => <Uri, LibraryFile>{
    for (final file in widget.library.knownFiles)
      if (LibraryCategory.of(file) == LibraryCategory.images)
        file.reference: file,
    for (final item in _localImages?.items ?? []) item.reference: item.file,
    for (final entry in _indexed.values) entry.file.reference: entry.file,
  }.values;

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

  void _applyQuery() {
    _debounce?.cancel();
    setState(() {});
    _debounce = Timer(
      const Duration(milliseconds: 250),
      () => _load(reset: true),
    );
  }

  /// Opens [folder] where the user is: from Library's Folders tab it stays
  /// in Library (Back returns to the tab), from Explore it stays in Explore.
  void _browseFolder(String folder) => setState(() {
    _folder = folder;
    _favorites = false;
  });

  Future<void> _saveSelected() async {
    try {
      for (final file in _images.where(
        (file) => _selected.contains(file.reference),
      )) {
        if (!widget.library.isFavorite(file)) {
          await widget.library.toggleFavorite(file);
        }
      }
      if (mounted) _endSelection();
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Couldn’t save all selected images.')),
      );
    }
  }

  void _endSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _toggle(LibraryFile file) => setState(() {
    if (!_selected.remove(file.reference)) _selected.add(file.reference);
  });

  /// A partly hidden header settles on the nearer end when the drag ends.
  bool _settleHeader(ScrollNotification notification) {
    if (notification is UserScrollNotification &&
        notification.metrics.axis == Axis.vertical &&
        notification.direction == ScrollDirection.idle) {
      _header.settle();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => BriskLibrarySearchShortcut(
    onSearch: () => _showSearch(),
    child: PopScope(
      // Back ends a selection, then leaves a folder or Favorites, then
      // returns from Explore to Library. Only Back in Library leaves Images.
      canPop: _folder == null && !_favorites && !_selecting && !_exploring,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_selecting) {
          _endSelection();
        } else if (_folder != null || _favorites) {
          // Library's lists start again from the top, so does its header.
          _header.show(animate: false);
          setState(() {
            _folder = null;
            _favorites = false;
          });
        } else {
          setState(() {
            _exploring = false;
            _searching = false;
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
            _header.show(animate: false);
            _folder = null;
            _favorites = false;
            _searching = false;
            _format = null;
            if (_search.text.isNotEmpty) {
              _search.clear();
              unawaited(_load(reset: true));
            }
            _exploring = !_exploring;
            _selecting = false;
            _selected.clear();
          }),
          onSettings: widget.onSettings,
        ),
        body: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              widget.library,
              _store,
              _localImages,
            ]),
            builder: (context, _) {
              final behavior = ScrollConfiguration.of(context);
              final images = _images.toList();
              final count = _search.text.trim().isEmpty
                  ? (widget.device.counts['images'] ?? 0).clamp(
                      images.length,
                      1 << 30,
                    )
                  : images.length;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Scrolling down hides, in order: the title banner, the
                  // tabs, then the Favorites chip. The lists below only
                  // scroll once the header is gone.
                  if (!_exploring &&
                      !_favorites &&
                      !_searching &&
                      _folder == null)
                    CollapsingHeader(
                      controller: _header,
                      child: BriskLibraryHeader(
                        title: 'Images',
                        detail: "$count ${count == 1 ? 'image' : 'images'}",
                        artwork: BriskArtwork.photos,
                        controller: _tabs,
                        tabs: const ['All images', 'Folders'],
                        collections: [
                          ActionChip(
                            label: const Text('Favorites'),
                            onPressed: () => setState(() => _favorites = true),
                          ),
                        ],
                      ),
                    ),
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        controller: _search,
                        focusNode: _focus,
                        onChanged: (_) => _applyQuery(),
                        decoration: InputDecoration(
                          labelText: _folder == null
                              ? 'Search images'
                              : 'Search ${_folderName(_folder!)}',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: IconButton(
                            tooltip: 'Close search',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              setState(() {
                                _format = null;
                                _searching = false;
                              });
                              _applyQuery();
                            },
                          ),
                        ),
                      ),
                    ),
                  if (_searching)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        spacing: 8,
                        children: [
                          for (final format in [
                            null,
                            'jpeg',
                            'png',
                            'webp',
                            'gif',
                            'bmp',
                          ])
                            FilterChip(
                              label: Text(
                                format?.toUpperCase() ?? 'All formats',
                              ),
                              selected: _format == format,
                              onSelected: (_) =>
                                  setState(() => _format = format),
                            ),
                          if (_folder != null)
                            TextButton(
                              onPressed: () => _showSearch(),
                              child: const Text('Search all'),
                            ),
                        ],
                      ),
                    ),
                  Expanded(
                    child:
                        _exploring ||
                            _favorites ||
                            _searching ||
                            _folder != null
                        ? _exploring && _folder == null
                              ? _folders(images)
                              : _files(images)
                        : NotificationListener<ScrollNotification>(
                            onNotification: _settleHeader,
                            child: ScrollConfiguration(
                              behavior: behavior.copyWith(
                                physics: CollapsingHeaderPhysics(
                                  header: _header,
                                  chrome: BottomChromeHost.hosted(context)
                                      ? BottomChromeScope.maybeOf(context)
                                      : null,
                                  parent: behavior.getScrollPhysics(context),
                                ),
                              ),
                              child: TabBarView(
                                controller: _tabs,
                                children: [_files(images), _folders(images)],
                              ),
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  void _open(LibraryFile file, List<LibraryFile> among) {
    final open = widget.onOpenIn;
    if (open == null) {
      widget.onOpen(file);
    } else {
      open(file, among);
    }
  }

  Widget _folders(List<LibraryFile> images) {
    final folders = <String, int>{};
    final volumes = <String, String>{};
    for (final file in images) {
      final folder = _parent(file);
      if (folder != null && folder.isNotEmpty) {
        folders.update(folder, (count) => count + 1, ifAbsent: () => 1);
        if (_volume(file) case final volume?) volumes[folder] = volume;
      }
    }
    final entries = folders.keys.toList()..sort();
    if (!_exploring) {
      // Library's Folders tab: grouped by storage, opening inside Library.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: StorageGroupedFolders(
              storageKey: 'images-library-folders',
              volumes: widget.device.volumeLocations,
              emptyText: 'No image folders found yet.',
              entries: [
                for (final folder in entries)
                  (
                    name: _folderName(folder),
                    path: folder,
                    volume: volumes[folder],
                    detail:
                        '${folders[folder]} ${folders[folder] == 1 ? 'image' : 'images'}',
                    open: () => _browseFolder(folder),
                  ),
              ],
            ),
          ),
          if (_more)
            TextButton(
              onPressed: _loading ? null : _load,
              child: const Text('Load more images'),
            ),
        ],
      );
    }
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
        if (_more)
          TextButton(
            onPressed: _loading ? null : _load,
            child: const Text('Load more images'),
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

  Widget _files(List<LibraryFile> images) {
    final query = _search.text.trim().toLowerCase();
    final files =
        [
          for (final file in images)
            if ((!_favorites || widget.library.isFavorite(file)) &&
                (_folder == null || _parent(file) == _folder) &&
                (_format == null ||
                    (file.details.extension == 'jpg'
                            ? 'jpeg'
                            : file.details.extension) ==
                        _format) &&
                '${file.details.name} ${_parent(file) ?? ''}'
                    .toLowerCase()
                    .contains(query))
              file,
        ]..sort((a, b) {
          if (_order == 'size') {
            final bySize = (b.details.byteLength ?? -1).compareTo(
              a.details.byteLength ?? -1,
            );
            if (bySize != 0) return bySize;
          }
          return a.details.name.toLowerCase().compareTo(
            b.details.name.toLowerCase(),
          );
        });
    final grid = _grid && !_selecting;
    return CustomScrollView(
      key: PageStorageKey('images:$_folder:$_favorites:$_searching'),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _favorites
                      ? 'Favorite images'
                      : _folder == null
                      ? 'All images · ${files.length}'
                      : _folderName(_folder!),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_folder != null && !_searching)
                      OutlinedButton.icon(
                        onPressed: () => _showSearch(inFolder: true),
                        icon: const Icon(Icons.search),
                        label: const Text('Search this folder'),
                      ),
                    if (_selecting) ...[
                      Text('${_selected.length} selected'),
                      TextButton(
                        onPressed: () => setState(
                          () => _selected.addAll(
                            files.map((file) => file.reference),
                          ),
                        ),
                        child: const Text('Select all'),
                      ),
                      TextButton(
                        onPressed: _selected.isEmpty ? null : _saveSelected,
                        child: const Text('Save selected'),
                      ),
                      IconButton(
                        tooltip: 'Cancel selection',
                        onPressed: _endSelection,
                        icon: const Icon(Icons.close),
                      ),
                    ] else ...[
                      PopupMenuButton<String>(
                        tooltip: 'Sort images',
                        initialValue: _order,
                        onSelected: (value) => _savePreference(
                          _store!.setSort('all', value, value == 'size'),
                        ),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'name', child: Text('Name')),
                          PopupMenuItem(value: 'size', child: Text('Largest')),
                        ],
                        child: const Padding(
                          padding: EdgeInsets.all(10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.sort),
                              SizedBox(width: 8),
                              Text('Sort'),
                            ],
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: files.isEmpty
                            ? null
                            : () => setState(() => _selecting = true),
                        icon: const Icon(Icons.check_box_outlined),
                        label: const Text('Select'),
                      ),
                      IconButton(
                        tooltip: grid ? 'List view' : 'Grid view',
                        icon: Icon(
                          grid ? Icons.view_list_outlined : Icons.grid_view,
                        ),
                        onPressed: () =>
                            _savePreference(_store!.setGrid('all', !_grid)),
                      ),
                    ],
                  ],
                ),
                if (_loading) const LinearProgressIndicator(),
                if (_failed)
                  TextButton(
                    onPressed: () => _load(reset: true),
                    child: const Text('Couldn’t load device images. Retry'),
                  ),
                if (widget.device.access == DeviceAccess.limited &&
                    widget.onStorage != null)
                  TextButton(
                    onPressed: widget.onStorage,
                    child: const Text('Library & storage'),
                  ),
                // Full width, like the empty states of the other libraries.
                if (files.isEmpty && !_loading)
                  SizedBox(
                    width: double.infinity,
                    child: LibraryEmpty(
                      message: query.isNotEmpty
                          ? 'No matching images.'
                          : 'No images here yet.',
                      onOpen: widget.onPick,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (grid)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisExtent: 164,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: files.length,
              itemBuilder: (context, index) {
                final file = files[index];
                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _open(file, files),
                    onLongPress: () => widget.onMenu(file),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: ImageThumbnail(
                            key: ValueKey(file.reference),
                            file: file,
                          ),
                        ),
                        ListTile(
                          dense: true,
                          title: Text(
                            file.details.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            file.details.extension?.toUpperCase() ?? 'Image',
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.more_vert),
                            tooltip: 'File actions',
                            onPressed: () => widget.onMenu(file),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverList.builder(
              itemCount: files.length,
              itemBuilder: (context, index) {
                final file = files[index];
                final marked = widget.library.isFavorite(file);
                return Card(
                  child: ListTile(
                    leading: _selecting
                        ? Checkbox(
                            value: _selected.contains(file.reference),
                            onChanged: (_) => _toggle(file),
                          )
                        : SizedBox(
                            width: 50,
                            height: 50,
                            child: ImageThumbnail(
                              key: ValueKey(file.reference),
                              file: file,
                            ),
                          ),
                    title: Text(
                      file.details.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        file.details.extension?.toUpperCase(),
                        if (file.details.byteLength != null)
                          file.details.sizeLabel,
                      ].nonNulls.join(' · '),
                    ),
                    onTap: () =>
                        _selecting ? _toggle(file) : _open(file, files),
                    onLongPress: () {
                      if (!_selecting) setState(() => _selecting = true);
                      _toggle(file);
                    },
                    trailing: _selecting
                        ? null
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: marked
                                    ? 'Remove from Favorites'
                                    : 'Save to Favorites',
                                icon: Icon(
                                  marked ? Icons.star : Icons.star_outline,
                                ),
                                onPressed: () async {
                                  try {
                                    await widget.library.toggleFavorite(file);
                                  } on Exception {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Couldn’t update Favorites.',
                                              ),
                                            ),
                                          );
                                    }
                                  }
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.more_vert),
                                tooltip: 'File actions',
                                onPressed: () => widget.onMenu(file),
                              ),
                            ],
                          ),
                  ),
                );
              },
            ),
          ),
        if (_more && !_favorites)
          SliverToBoxAdapter(
            child: Center(
              child: TextButton(
                onPressed: _loading ? null : _load,
                child: const Text('Load more images'),
              ),
            ),
          ),
      ],
    );
  }
}
