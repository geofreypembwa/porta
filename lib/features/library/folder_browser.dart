import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../files/file_details.dart';
import '../files/system_file_picker.dart' show storageVolumeChanges;
import 'browse_preferences.dart';
import 'local_library.dart';

const _pickerChannel = MethodChannel('porta/file_picker');
const _folderLimit = 1000;

typedef OpenLibraryFile = Future<void> Function(LibraryFile file);
typedef LibraryBatchAction = Future<bool> Function(List<LibraryFile> files);

class BrowserEntry {
  const BrowserEntry(
    this.file, {
    this.directory = false,
    this.modified,
    this.removable = false,
    this.readOnly = false,
  });

  final LibraryFile file;
  final bool directory;
  final DateTime? modified;
  final bool removable;
  final bool readOnly;

  factory BrowserEntry.fromProvider(Map<Object?, Object?> entry) =>
      BrowserEntry(
        LibraryFile(
          Uri.parse(entry['uri'] as String),
          FileDetails(
            name: entry['name'] as String? ?? 'Unnamed file',
            byteLength: entry['byteLength'] as int?,
            mimeType: entry['mimeType'] as String?,
          ),
        ),
        directory: entry['directory'] == true,
        modified: switch (entry['modified']) {
          final int timestamp => DateTime.fromMillisecondsSinceEpoch(timestamp),
          _ => null,
        },
        removable: entry['removable'] == true,
        readOnly: entry['readOnly'] == true,
      );
}

Future<void> browseFolders(
  BuildContext context,
  OpenLibraryFile open, {
  required LibraryBatchAction onBatch,
  Future<Directory?> Function()? initial,
}) async {
  try {
    if (Platform.isAndroid) {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) =>
              AndroidStorageLocations(open: open, onBatch: onBatch),
        ),
      );
      return;
    }
    final folder = initial == null ? await _choose() : await initial();
    if (!context.mounted || folder == null) return;
    await openBrowserFolder(
      context,
      [
        BrowserEntry(
          LibraryFile(folder.absolute.uri, FileDetails(name: _name(folder))),
          directory: true,
        ),
      ],
      open,
      onBatch,
    );
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This location could not be opened.')),
      );
    }
  }
}

Future<Directory?> _choose() async {
  final path = await getDirectoryPath();
  return path == null ? null : Directory(path);
}

String _name(FileSystemEntity entity) =>
    entity.uri.pathSegments.where((segment) => segment.isNotEmpty).lastOrNull ??
    entity.absolute.path;

Future<List<BrowserEntry>> _listProvider(String method, [Uri? uri]) async =>
    (await _pickerChannel.invokeListMethod<Map<Object?, Object?>>(method, {
              if (uri != null) 'uri': uri.toString(),
            }) ??
            [])
        .map(BrowserEntry.fromProvider)
        .toList();

typedef _FolderListing = ({List<BrowserEntry> entries, int? nextOffset});

Future<_FolderListing> _listShared(Uri uri, {int offset = 0}) async {
  final page = await _pickerChannel.invokeMapMethod<Object?, Object?>(
    'sharedStorageFolder',
    {'uri': uri.toString(), 'offset': offset},
  );
  final entries = page?['entries'] as List? ?? [];
  return (
    entries: entries
        .cast<Map<Object?, Object?>>()
        .map(BrowserEntry.fromProvider)
        .toList(),
    nextOffset: page?['nextOffset'] as int?,
  );
}

Future<List<BrowserEntry>> listBrowserFolder(BrowserEntry folder) async {
  final uri = folder.file.reference;
  if (uri.scheme == 'content') return _listProvider('listFolder', uri);
  if (Platform.isAndroid) return (await _listShared(uri)).entries;
  final children = Directory.fromUri(uri)
      .list(followLinks: false)
      .where((entry) => entry is File || entry is Directory)
      .take(_folderLimit);
  final entries = <BrowserEntry>[];
  await for (final entry in children) {
    final stat = await entry.stat();
    if (stat.type == FileSystemEntityType.notFound) continue;
    entries.add(
      BrowserEntry(
        LibraryFile(
          entry.uri,
          FileDetails(
            name: _name(entry),
            byteLength: entry is File ? stat.size : null,
          ),
        ),
        directory: entry is Directory,
        modified: stat.modified,
      ),
    );
  }
  return entries;
}

Future<void> openBrowserFolder(
  BuildContext context,
  List<BrowserEntry> path,
  OpenLibraryFile open,
  LibraryBatchAction onBatch,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => BrowserFolderPage(path: path, open: open, onBatch: onBatch),
  ),
);

enum _SharedAccess { unavailable, limited, granted }

class AndroidStorageLocations extends StatefulWidget {
  const AndroidStorageLocations({
    super.key,
    required this.open,
    required this.onBatch,
  });
  final OpenLibraryFile open;
  final LibraryBatchAction onBatch;

  @override
  State<AndroidStorageLocations> createState() =>
      _AndroidStorageLocationsState();
}

class _AndroidStorageLocationsState extends State<AndroidStorageLocations>
    with WidgetsBindingObserver {
  late var _locations = _loadLocations();
  late final StreamSubscription<void> _volumes;

  Future<
    ({
      List<BrowserEntry> roots,
      List<Map<Object?, Object?>> volumes,
      List<BrowserEntry> shared,
      _SharedAccess access,
    })
  >
  _loadLocations() async {
    final (roots, volumes, status) = await (
      _listProvider('listRoots'),
      _pickerChannel.invokeListMethod<Map<Object?, Object?>>('storageVolumes'),
      _pickerChannel.invokeMethod<String>('sharedStorageStatus'),
    ).wait;
    final access =
        _SharedAccess.values.asNameMap()[status] ?? _SharedAccess.unavailable;
    var shared = <BrowserEntry>[];
    if (access == _SharedAccess.granted) {
      try {
        shared = await _listProvider('sharedStorageRoots');
      } on PlatformException catch (error) {
        if (error.code == 'storage_access_required') {
          return (
            roots: roots,
            volumes: volumes ?? [],
            shared: shared,
            access: _SharedAccess.limited,
          );
        }
        rethrow;
      }
    }
    return (
      roots: roots,
      volumes: volumes ?? [],
      shared: shared,
      access: access,
    );
  }

  Future<void> _openSettings() async {
    try {
      await _pickerChannel.invokeMethod<void>('sharedStorageSettings');
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Android storage settings could not be opened. You can still choose files or folders.',
            ),
          ),
        );
      }
    }
  }

  void _refresh() {
    final locations = _loadLocations();
    setState(() {
      _locations = locations;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _volumes = storageVolumeChanges.listen((_) => _refresh());
  }

  @override
  void dispose() {
    unawaited(_volumes.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  bool _authorizing = false;

  Future<void> _authorize([String? volume]) async {
    setState(() => _authorizing = true);
    try {
      final root = await _pickerChannel.invokeMapMethod<Object?, Object?>(
        'pickFolder',
        {'volume': ?volume},
      );
      if (!mounted) return;
      if (root == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No folder access was granted. You can still open individual files.',
            ),
          ),
        );
        return;
      }
      _refresh();
      await openBrowserFolder(
        context,
        [BrowserEntry.fromProvider(root)],
        widget.open,
        widget.onBatch,
      );
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'PORTA couldn’t get read access to that folder. Try a different location.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _authorizing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('On this device'),
      actions: [
        IconButton(
          tooltip: 'Refresh locations',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _locations,
      builder: (context, snapshot) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (snapshot.connectionState == ConnectionState.done &&
              snapshot.data?.access == _SharedAccess.limited) ...[
            const Text(
              'To browse shared storage directly, enable All files access in Android Settings. PORTA uses it to list and read files. You can also keep choosing individual files or folders.',
            ),
            OutlinedButton(
              onPressed: _openSettings,
              child: const Text('Open storage settings'),
            ),
          ] else if (snapshot.connectionState == ConnectionState.done &&
              snapshot.data?.access == _SharedAccess.granted) ...[
            const Text(
              'Shared storage access is enabled. PORTA browses files read-only.',
            ),
            TextButton(
              onPressed: _openSettings,
              child: const Text('Manage storage access'),
            ),
          ] else
            const Text(
              'Choose a folder once, then browse it here. Android may restrict access to some folders.',
            ),
          FilledButton.icon(
            onPressed: _authorizing ? null : () => _authorize(),
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('Grant folder access'),
          ),
          if (snapshot.hasError)
            ListTile(
              title: const Text('Storage locations could not be read.'),
              trailing: TextButton(
                onPressed: _refresh,
                child: const Text('Retry'),
              ),
            )
          else if (snapshot.connectionState != ConnectionState.done ||
              !snapshot.hasData)
            const LinearProgressIndicator()
          else ...[
            if (snapshot.data!.access == _SharedAccess.granted) ...[
              if (snapshot.data!.shared.isEmpty)
                const ListTile(title: Text('No shared volumes are available')),
              for (final volume in snapshot.data!.shared)
                ListTile(
                  leading: Icon(
                    volume.removable
                        ? Icons.sd_storage_outlined
                        : Icons.storage_outlined,
                  ),
                  title: Text(volume.file.details.name),
                  subtitle: volume.readOnly
                      ? const Text('Read-only volume')
                      : null,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openBrowserFolder(
                    context,
                    [volume],
                    widget.open,
                    widget.onBatch,
                  ),
                ),
            ],
            for (final volume
                in snapshot.data!.access == _SharedAccess.granted
                    ? const <Map<Object?, Object?>>[]
                    : snapshot.data!.volumes)
              ListTile(
                leading: Icon(
                  volume['removable'] == true
                      ? Icons.sd_storage_outlined
                      : Icons.storage_outlined,
                ),
                title: Text(volume['name'] as String),
                subtitle: const Text('Choose an accessible folder'),
                onTap: _authorizing
                    ? null
                    : () => _authorize(volume['id'] as String?),
              ),
            if (snapshot.data!.roots.isEmpty)
              const ListTile(
                title: Text('No folders authorized'),
                subtitle: Text('Choose a location above to start browsing.'),
              ),
            for (final root in snapshot.data!.roots)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(root.file.details.name),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openBrowserFolder(
                  context,
                  [root],
                  widget.open,
                  widget.onBatch,
                ),
              ),
          ],
        ],
      ),
    ),
  );
}

enum _FolderSort { name, largest, type, newest }

class BrowserFolderPage extends StatefulWidget {
  const BrowserFolderPage({
    super.key,
    required this.path,
    required this.open,
    required this.onBatch,
    this.list = listBrowserFolder,
  });
  final List<BrowserEntry> path;
  final OpenLibraryFile open;
  final LibraryBatchAction onBatch;
  final Future<List<BrowserEntry>> Function(BrowserEntry) list;

  @override
  State<BrowserFolderPage> createState() => _BrowserFolderPageState();
}

class _BrowserFolderPageState extends State<BrowserFolderPage>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _volumes;

  bool get _directAndroid =>
      Platform.isAndroid && widget.path.last.file.reference.scheme == 'file';

  @override
  void initState() {
    super.initState();
    _preferences.addListener(_preferencesChanged);
    if (_directAndroid) {
      WidgetsBinding.instance.addObserver(this);
      _volumes = storageVolumeChanges.listen((_) => _refreshWhenCurrent());
    }
  }

  void _preferencesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _preferences.removeListener(_preferencesChanged);
    if (_directAndroid) WidgetsBinding.instance.removeObserver(this);
    unawaited(_volumes?.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshWhenCurrent();
  }

  void _refreshWhenCurrent() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) _refreshFolder();
  }

  void _refreshFolder() {
    final entries = _readFolder();
    setState(() {
      _entries = entries;
      _selected.clear();
    });
  }

  late Future<_FolderListing> _entries = _readFolder();

  Future<_FolderListing> _readFolder({
    int offset = 0,
    List<BrowserEntry> previous = const [],
  }) async {
    final folder = widget.path.last;
    if (!_directAndroid) {
      return (entries: await widget.list(folder), nextOffset: null);
    }
    final page = await _listShared(folder.file.reference, offset: offset);
    final merged = {
      for (final item in [...previous, ...page.entries])
        item.file.reference: item,
    };
    return (entries: merged.values.toList(), nextOffset: page.nextOffset);
  }

  void _loadMore(_FolderListing page) {
    final offset = page.nextOffset;
    if (offset == null) return;
    final entries = _readFolder(offset: offset, previous: page.entries);
    setState(() {
      _entries = entries;
    });
  }

  final _selected = <Uri, LibraryFile>{};
  String _query = '';
  FileCategory? _category;
  final _preferences = BrowsePreferences.shared;

  Future<void> _saveView({String? sort, bool? grid}) async {
    try {
      await _preferences.update(sort: sort, grid: grid);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save the Browse layout.')),
        );
      }
    }
  }

  _FolderSort get _sort =>
      _FolderSort.values.asNameMap()[_preferences.sort] ?? _FolderSort.name;
  bool get _grid => _preferences.grid;
  bool _updating = false;

  bool get _selecting => _selected.isNotEmpty;
  void _cancel() => setState(_selected.clear);

  void _toggle(BrowserEntry entry) {
    final file = entry.file;
    if (entry.directory || _updating) return;
    setState(() {
      if (_selected.remove(file.reference) == null) {
        _selected[file.reference] = file;
      }
    });
  }

  Future<void> _apply() async {
    setState(() => _updating = true);
    try {
      if (await widget.onBatch(_selected.values.toList()) && mounted) _cancel();
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  void _activate(BrowserEntry entry) {
    if (_selecting) {
      _toggle(entry);
    } else if (entry.directory) {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => BrowserFolderPage(
            path: [...widget.path, entry],
            open: widget.open,
            onBatch: widget.onBatch,
            list: widget.list,
          ),
        ),
      );
    } else {
      widget.open(entry.file);
    }
  }

  Widget _entry(BrowserEntry entry) {
    final file = entry.file;
    final selected = _selected.containsKey(file.reference);
    final icon = entry.directory
        ? Icons.folder_outlined
        : switch (file.details.category) {
            FileCategory.images => Icons.image_outlined,
            FileCategory.audio => Icons.music_note_outlined,
            FileCategory.videos => Icons.movie_outlined,
            FileCategory.pdf ||
            FileCategory.office => Icons.description_outlined,
            FileCategory.web => Icons.language,
            null => Icons.insert_drive_file_outlined,
          };
    return ListTile(
      selected: selected,
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      leading: Icon(selected ? Icons.check_circle : icon),
      title: Text(
        file.details.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: entry.directory
          ? null
          : Text(
              [
                file.details.sizeLabel,
                if (!_grid && entry.modified != null)
                  MaterialLocalizations.of(context)
                      .formatCompactDate(entry.modified!),
              ].join(' · '),
            ),
      trailing: entry.directory
          ? (_grid ? null : const Icon(Icons.chevron_right))
          : IconButton(
              tooltip: selected ? 'Deselect file' : 'Select file',
              onPressed: _updating ? null : () => _toggle(entry),
              icon: Icon(
                selected ? Icons.check_box : Icons.check_box_outline_blank,
              ),
            ),
      onTap: () => _activate(entry),
      onLongPress: entry.directory ? null : () => _toggle(entry),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_selecting,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && _selecting && !_updating) _cancel();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: _selecting
            ? IconButton(
                tooltip: 'Cancel selection',
                onPressed: _updating ? null : _cancel,
                icon: const Icon(Icons.close),
              )
            : null,
        title: Text(
          _selecting
              ? '${_selected.length} selected'
              : widget.path.last.file.details.name,
        ),
        actions: [
          if (_selecting)
            TextButton(
              onPressed: _updating ? null : _apply,
              child: const Text('Actions'),
            )
          else ...[
            IconButton(
              tooltip: _grid ? 'List view' : 'Grid view',
              onPressed: () => _saveView(grid: !_grid),
              icon: Icon(_grid ? Icons.view_list_outlined : Icons.grid_view),
            ),
            PopupMenuButton<_FolderSort>(
              tooltip: 'Sort',
              onSelected: (value) => _saveView(sort: value.name),
              itemBuilder: (_) => const [
                PopupMenuItem(value: _FolderSort.name, child: Text('Name')),
                PopupMenuItem(
                  value: _FolderSort.type,
                  child: Text('File type'),
                ),
                PopupMenuItem(
                  value: _FolderSort.newest,
                  child: Text('Newest first'),
                ),
                PopupMenuItem(
                  value: _FolderSort.largest,
                  child: Text('Largest first'),
                ),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: FutureBuilder(
          future: _entries,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      snapshot.error is PlatformException &&
                              (snapshot.error as PlatformException).code ==
                                  'storage_access_required'
                          ? 'Shared storage access is off. Return to On this device to re-enable it or choose a folder.'
                          : 'This folder is unavailable. If access was removed, go back and choose it again.',
                      textAlign: TextAlign.center,
                    ),
                    TextButton(
                      onPressed: _refreshFolder,
                      child: const Text('Retry'),
                    ),
                    if (_directAndroid)
                      TextButton(
                        onPressed: () {
                          var count = widget.path.length;
                          Navigator.of(
                            context,
                          ).popUntil((route) => count-- <= 0 || route.isFirst);
                        },
                        child: const Text('Back to locations'),
                      ),
                  ],
                ),
              );
            }
            final listing = snapshot.data;
            if (listing == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final entries = listing.entries;
            if (entries.isEmpty && listing.nextOffset == null) {
              return const Center(child: Text('This folder is empty.'));
            }
            final visible = entries
                .where(
                  (item) =>
                      item.file.details.name.toLowerCase().contains(_query) &&
                      (item.directory ||
                          _category == null ||
                          item.file.details.category == _category),
                )
                .toList();
            visible.sort((a, b) {
              if (a.directory != b.directory) return a.directory ? -1 : 1;
              if (!a.directory && _sort == _FolderSort.largest) {
                final size = (b.file.details.byteLength ?? -1).compareTo(
                  a.file.details.byteLength ?? -1,
                );
                if (size != 0) return size;
              }
              if (!a.directory && _sort == _FolderSort.type) {
                final type = (a.file.details.extension ?? '').compareTo(
                  b.file.details.extension ?? '',
                );
                if (type != 0) return type;
              }
              if (_sort == _FolderSort.newest) {
                final modified = (b.modified?.millisecondsSinceEpoch ?? -1)
                    .compareTo(a.modified?.millisecondsSinceEpoch ?? -1);
                if (modified != 0) return modified;
              }
              return a.file.details.name.toLowerCase().compareTo(
                b.file.details.name.toLowerCase(),
              );
            });
            return Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: PopupMenuButton<int>(
                      tooltip: 'Go to parent folder',
                      enabled: !_selecting && widget.path.length > 1,
                      onSelected: (index) {
                        for (
                          var depth = widget.path.length - 1;
                          depth > index;
                          depth--
                        ) {
                          Navigator.of(context).pop();
                        }
                      },
                      itemBuilder: (_) => [
                        for (
                          var index = 0;
                          index < widget.path.length - 1;
                          index++
                        )
                          PopupMenuItem(
                            value: index,
                            child: Text(widget.path[index].file.details.name),
                          ),
                      ],
                      child: Text(
                        widget.path
                            .map((item) => item.file.details.name)
                            .join(' / '),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    decoration: const InputDecoration(
                      labelText: 'Search this folder',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) =>
                        setState(() => _query = value.trim().toLowerCase()),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    PopupMenuButton<String>(
                      tooltip: 'Filter file types',
                      onSelected: (value) => setState(
                        () =>
                            _category = FileCategory.values.asNameMap()[value],
                      ),
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'all',
                          child: Text('All types'),
                        ),
                        for (final category in FileCategory.values)
                          PopupMenuItem(
                            value: category.name,
                            child: Text(category.label),
                          ),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_category?.label ?? 'All types'),
                      ),
                    ),
                    TextButton(
                      onPressed:
                          _updating || visible.every((entry) => entry.directory)
                          ? null
                          : () => setState(() {
                              _selected.clear();
                              for (final entry in visible.where(
                                (entry) => !entry.directory,
                              )) {
                                _selected[entry.file.reference] = entry.file;
                              }
                            }),
                      child: const Text('Select all'),
                    ),
                  ],
                ),
                if (listing.nextOffset != null)
                  TextButton(
                    onPressed:
                        snapshot.connectionState == ConnectionState.waiting ||
                            _updating
                        ? null
                        : () => _loadMore(listing),
                    child: const Text('Load more files and folders'),
                  )
                else if (!_directAndroid && entries.length >= _folderLimit)
                  const Text('Showing the first 1,000 items in this folder.'),
                Expanded(
                  child: visible.isEmpty
                      ? const Center(
                          child: Text('No matching files or folders.'),
                        )
                      : _grid
                      ? GridView.builder(
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 240,
                                mainAxisExtent: 88,
                              ),
                          itemCount: visible.length,
                          itemBuilder: (_, index) => _entry(visible[index]),
                        )
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (_, index) => _entry(visible[index]),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
