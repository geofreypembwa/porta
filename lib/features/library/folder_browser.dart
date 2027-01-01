import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../preview/preview_key.dart';
import '../preview/file_preview.dart';
import '../../shared/name_search.dart';
import '../../shared/file_labels.dart';
import '../../shared/grid_toggle.dart';
import '../../shared/list_notice.dart';
import '../../shared/messages.dart';
import '../../shared/selection_bar.dart';
import '../../shared/sort_sheet.dart';
import '../bin/bin_files.dart';
import '../device_library/device_library.dart';
import '../device_library/device_library_screen.dart';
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
  DeviceLibrary? device,
  VoidCallback? onOpenSettings,
}) async {
  try {
    if (Platform.isAndroid) {
      await openStorageVolume(
        context,
        device: device,
        open: open,
        onBatch: onBatch,
        onOpenSettings: onOpenSettings,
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
      showMessage(context, 'This location could not be opened.');
    }
  }
}

/// Persisted Storage Access Framework folders granted by the user.
Future<List<BrowserEntry>> listAuthorizedFolders({
  MethodChannel channel = _pickerChannel,
}) => _listProvider('listRoots', null, channel);

/// Opens Android's folder grant picker for an optional [volumeId], returning the
/// authorized folder or null when canceled.
Future<BrowserEntry?> grantFolderAccess({
  String? volumeId,
  MethodChannel channel = _pickerChannel,
}) async {
  final root = await channel.invokeMapMethod<Object?, Object?>('pickFolder', {
    'volume': ?volumeId,
  });
  return root == null ? null : BrowserEntry.fromProvider(root);
}

/// Revokes a previously granted Storage Access Framework tree URI.
Future<bool> revokeFolderAccess(
  Uri treeUri, {
  MethodChannel channel = _pickerChannel,
}) async =>
    await channel.invokeMethod<bool>('revokeTree', {
      'uri': treeUri.toString(),
    }) ??
    false;

/// Opens a device storage volume directly inside PORTA's folder browser.
/// When All files access is off on Android, falls back to any matching granted
/// SAF tree or offers an in-place prompt with Settings & folder-grant actions
/// without routing through an intermediate storage list page.
Future<void> openStorageVolume(
  BuildContext context, {
  DeviceVolume? volume,
  DeviceLibrary? device,
  required OpenLibraryFile open,
  required LibraryBatchAction onBatch,
  VoidCallback? onOpenSettings,
  @visibleForTesting bool? android,
  @visibleForTesting MethodChannel? channel,
  @visibleForTesting Future<void> Function(List<BrowserEntry> path)? navigate,
}) async {
  final isAndroid = android ?? Platform.isAndroid;
  if (!isAndroid) {
    await browseFolders(context, open, onBatch: onBatch);
    return;
  }
  final activeChannel = channel ?? device?.channel ?? _pickerChannel;
  final push =
      navigate ??
      (List<BrowserEntry> path) =>
          openBrowserFolder(context, path, open, onBatch);
  final label = volume?.name ?? 'Internal storage';
  try {
    final status = await activeChannel.invokeMethod<String>(
      'sharedStorageStatus',
    );
    if (!context.mounted) return;
    if (status == 'granted') {
      final roots = await _listProvider(
        'sharedStorageRoots',
        null,
        activeChannel,
      );
      if (!context.mounted) return;
      final match = _matchSharedRoot(roots, volume);
      if (match != null) {
        await push([match]);
        return;
      }
      if (volume?.rootUri != null) {
        await push([
          BrowserEntry(
            LibraryFile(volume!.rootUri!, FileDetails(name: label)),
            directory: true,
            removable: volume.removable,
            readOnly: volume.readOnly,
          ),
        ]);
        return;
      }
      showMessage(context, '$label is not currently available.');
      return;
    }

    final safRoots = await _listRootsWithTreeIds(activeChannel);
    if (!context.mounted) return;
    final targetId =
        volume?.volumeId ??
        (volume == null || volume.primary ? 'primary' : null);
    final safMatch = _matchSafRoot(safRoots, targetId: targetId);
    if (safMatch != null) {
      await push([safMatch]);
      return;
    }
    await _showStorageAccessPrompt(
      context,
      locationName: label,
      volumeId: targetId,
      device: device,
      channel: activeChannel,
      push: push,
      onOpenSettings: onOpenSettings,
    );
  } on PlatformException catch (error) {
    if (!context.mounted) return;
    if (error.code == 'storage_access_required') {
      final targetId =
          volume?.volumeId ??
          (volume == null || volume.primary ? 'primary' : null);
      await _showStorageAccessPrompt(
        context,
        locationName: label,
        volumeId: targetId,
        device: device,
        channel: activeChannel,
        push: push,
        onOpenSettings: onOpenSettings,
      );
      return;
    }
    showMessage(context, '$label could not be opened.');
  }
}

/// Opens the device Downloads folder directly inside PORTA's folder browser
/// (rooted at `[Downloads]`), never invoking the system file picker.
Future<void> openDownloadsFolder(
  BuildContext context, {
  DeviceLibrary? device,
  required OpenLibraryFile open,
  required LibraryBatchAction onBatch,
  VoidCallback? onOpenSettings,
  @visibleForTesting bool? android,
  @visibleForTesting MethodChannel? channel,
  @visibleForTesting Future<void> Function(List<BrowserEntry> path)? navigate,
}) async {
  final isAndroid = android ?? Platform.isAndroid;
  final push =
      navigate ??
      (List<BrowserEntry> path) =>
          openBrowserFolder(context, path, open, onBatch);
  if (!isAndroid) {
    try {
      final directory = await getDownloadsDirectory();
      if (directory == null || !await directory.exists()) {
        throw const FileSystemException('Downloads folder not found');
      }
      if (!context.mounted) return;
      await push([
        BrowserEntry(
          LibraryFile(
            directory.absolute.uri,
            const FileDetails(name: 'Downloads'),
          ),
          directory: true,
        ),
      ]);
    } on Exception {
      if (context.mounted) {
        showMessage(context, 'Downloads folder could not be opened.');
      }
    }
    return;
  }

  final activeChannel = channel ?? device?.channel ?? _pickerChannel;
  try {
    final entry = await activeChannel.invokeMapMethod<Object?, Object?>(
      'sharedStorageDownloads',
    );
    if (!context.mounted) return;
    if (entry != null) {
      await push([BrowserEntry.fromProvider(entry)]);
      return;
    }
  } on PlatformException catch (error) {
    if (!context.mounted) return;
    if (error.code == 'downloads_unavailable') {
      showMessage(context, 'Downloads folder is not available on this device.');
      return;
    }
    if (error.code != 'storage_access_required') {
      showMessage(context, 'Downloads folder could not be opened.');
      return;
    }
  }

  final safRoots = await _listRootsWithTreeIds(activeChannel);
  if (!context.mounted) return;
  final safDownloads = _matchSafRoot(
    safRoots,
    targetId: 'primary',
    suffixes: const [':Download', ':Downloads'],
  );
  if (safDownloads != null) {
    await push([safDownloads]);
    return;
  }
  await _showStorageAccessPrompt(
    context,
    locationName: 'Downloads',
    volumeId: 'primary',
    device: device,
    channel: activeChannel,
    push: push,
    onOpenSettings: onOpenSettings,
  );
}

BrowserEntry? _matchSharedRoot(List<BrowserEntry> roots, DeviceVolume? volume) {
  if (roots.isEmpty) return null;
  if (volume == null) {
    return roots.firstWhere((r) => !r.removable, orElse: () => roots.first);
  }
  final uriString = volume.rootUri?.toString();
  for (final root in roots) {
    if (uriString != null && root.file.reference.toString() == uriString) {
      return root;
    }
  }
  if (volume.primary) {
    return roots.firstWhere((r) => !r.removable, orElse: () => roots.first);
  }
  for (final root in roots) {
    if (root.file.details.name == volume.name) return root;
  }
  return null;
}

Future<List<({BrowserEntry entry, String treeId})>> _listRootsWithTreeIds([
  MethodChannel channel = _pickerChannel,
]) async {
  final raw =
      await channel.invokeListMethod<Map<Object?, Object?>>('listRoots') ??
      const [];
  return [
    for (final item in raw)
      (
        entry: BrowserEntry.fromProvider(item),
        treeId: item['treeId'] as String? ?? '',
      ),
  ];
}

BrowserEntry? _matchSafRoot(
  List<({BrowserEntry entry, String treeId})> roots, {
  String? targetId,
  List<String> suffixes = const [],
}) {
  if (roots.isEmpty) return null;
  if (suffixes.isNotEmpty) {
    for (final root in roots) {
      for (final suffix in suffixes) {
        if (root.treeId.toLowerCase() ==
            '${(targetId ?? 'primary').toLowerCase()}${suffix.toLowerCase()}') {
          return root.entry;
        }
      }
    }
  }
  if (targetId != null) {
    final exact = '$targetId:';
    for (final root in roots) {
      if (root.treeId == exact) return root.entry;
    }
  }
  return null;
}

Future<void> _showStorageAccessPrompt(
  BuildContext context, {
  required String locationName,
  String? volumeId,
  DeviceLibrary? device,
  required MethodChannel channel,
  required Future<void> Function(List<BrowserEntry> path) push,
  VoidCallback? onOpenSettings,
}) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('Open $locationName'),
      content: Text(
        'Allow storage access in Settings to browse $locationName directly inside PORTA, or authorize a specific folder once.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, 'grant'),
          child: const Text('Grant folder access'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, 'manage'),
          child: const Text('Manage storage access'),
        ),
      ],
    ),
  );
  if (!context.mounted || choice == null) return;
  if (choice == 'manage') {
    if (device != null) {
      await requestDeviceStorage(context, device);
      return;
    }
    if (onOpenSettings != null) {
      onOpenSettings();
      return;
    }
    try {
      await channel.invokeMethod<void>('sharedStorageSettings');
    } on PlatformException {
      if (context.mounted) {
        showMessage(context, 'Android storage settings could not be opened.');
      }
    }
    return;
  }
  try {
    final granted = await grantFolderAccess(
      volumeId: volumeId,
      channel: channel,
    );
    if (granted == null || !context.mounted) return;
    await push([granted]);
  } on PlatformException {
    if (context.mounted) {
      showMessage(
        context,
        'PORTA couldn’t get read access to that folder. Try a different location.',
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

Future<List<BrowserEntry>> _listProvider(
  String method, [
  Uri? uri,
  MethodChannel channel = _pickerChannel,
]) async =>
    (await channel.invokeListMethod<Map<Object?, Object?>>(method, {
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

/// The orders Browse offers. The name is what [BrowsePreferences] keeps.
enum _FolderSort implements SortChoice {
  name('Name', SortWords.text),
  newest('Date modified', SortWords.date),
  largest('Size', SortWords.size),
  type('File type', SortWords.text);

  const _FolderSort(this.label, this.words);

  @override
  final String label;
  @override
  final SortWords words;
}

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

  /// The file menu, set by the screen that owns the library and the bin;
  /// [changed] is called when a file was renamed, moved or deleted.
  static Future<void> Function(
    BuildContext context,
    LibraryFile file,
    VoidCallback changed,
  )?
  fileMenu;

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
      _picking = false;
      _selected.clear();
    });
  }

  /// Reads the folder again, keeping the spinner up until it is done.
  Future<void> _pull() async {
    _refreshFolder();
    try {
      await _entries;
    } on Exception {
      // The list shows what went wrong.
    }
  }

  /// Lets a message that does not scroll be pulled down too.
  static Widget _pullable(Widget child) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: child,
      ),
    ),
  );

  late Future<_FolderListing> _entries = _readFolder();

  Future<_FolderListing> _readFolder({
    int offset = 0,
    List<BrowserEntry> previous = const [],
  }) async {
    final folder = widget.path.last;
    if (!_directAndroid) {
      return (
        entries: _withoutBin(await widget.list(folder)),
        nextOffset: null,
      );
    }
    // Sorting and filtering are only right over the whole folder, so its
    // pages are read one after another. A very large one stops after fifty
    // and offers the rest.
    final merged = {for (final item in previous) item.file.reference: item};
    int? next = offset;
    for (var pages = 0; next != null && pages < 50; pages++) {
      final page = await _listShared(folder.file.reference, offset: next);
      for (final item in _withoutBin(page.entries)) {
        merged[item.file.reference] = item;
      }
      next = page.nextOffset;
    }
    return (entries: merged.values.toList(), nextOffset: next);
  }

  /// PORTA's bin folder is reached through the Bin screen, never as a folder.
  static List<BrowserEntry> _withoutBin(List<BrowserEntry> entries) => [
    for (final entry in entries)
      if (entry.file.details.name != BinFiles.folderName) entry,
  ];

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

  /// The files listed now, in order, for the preview to move through.
  List<BrowserEntry> _listed = const [];
  final _preferences = BrowsePreferences.shared;

  Future<void> _saveView({String? sort, bool? descending, bool? grid}) async {
    try {
      await _preferences.update(sort: sort, descending: descending, grid: grid);
    } on Exception {
      if (mounted) {
        showMessage(context, 'Couldn’t save the Browse layout.');
      }
    }
  }

  _FolderSort get _sort =>
      _FolderSort.values.asNameMap()[_preferences.sort] ?? _FolderSort.name;
  bool get _grid => _preferences.grid;
  bool _updating = false;

  /// Set by the Select button, before anything is chosen.
  bool _picking = false;
  bool get _selecting => _picking || _selected.isNotEmpty;
  void _cancel() => setState(() {
    _picking = false;
    _selected.clear();
  });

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
      // The files may have moved or gone, so the folder is read again.
      if (await widget.onBatch(_selected.values.toList()) && mounted) {
        _refreshFolder();
      }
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

  void _menu(LibraryFile file) => unawaited(
    BrowserFolderPage.fileMenu!(context, file, () {
      if (mounted) _refreshFolder();
    }),
  );

  void _preview(BrowserEntry entry) {
    final listed = _listed.contains(entry) ? _listed : [entry];
    previewFiles(
      context,
      files: [for (final item in listed) item.file],
      index: listed.indexOf(entry),
      open: (file) => _activate(listed.firstWhere((e) => e.file == file)),
      select: (file) => _toggle(listed.firstWhere((e) => e.file == file)),
      menu: BrowserFolderPage.fileMenu == null ? null : _menu,
    );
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
    return PreviewKey(
      onPreview: entry.directory ? null : () => _preview(entry),
      child: GestureDetector(
        // A right-click does what the ⋮ button does.
        onSecondaryTap:
            entry.directory || _selecting || BrowserFolderPage.fileMenu == null
            ? null
            : () => _menu(file),
        child: ListTile(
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
                      dateLabel(entry.modified!),
                  ].join(' · '),
                ),
          trailing: entry.directory
              ? (_grid ? null : const Icon(Icons.chevron_right))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_selecting)
                      IconButton(
                        tooltip:
                            '${selected ? 'Deselect' : 'Select'} ${file.details.name}',
                        onPressed: _updating ? null : () => _toggle(entry),
                        icon: Icon(
                          selected
                              ? Icons.check_box
                              : Icons.check_box_outline_blank,
                        ),
                      ),
                    if (!_grid &&
                        !_selecting &&
                        BrowserFolderPage.fileMenu != null)
                      IconButton(
                        tooltip: 'More options for ${file.details.name}',
                        onPressed: () => _menu(file),
                        icon: const Icon(Icons.more_vert),
                      ),
                  ],
                ),
          onTap: () => _activate(entry),
          // Holding looks inside; while selecting it picks, as before.
          onLongPress: entry.directory
              ? null
              : () => _selecting ? _toggle(entry) : _preview(entry),
        ),
      ),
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
        title: Text(widget.path.last.file.details.name),
        actions: [
          SortButton(
            options: _FolderSort.values,
            sort: _sort,
            descending: _preferences.descending,
            changed: _sort != _FolderSort.name || _preferences.descending,
            onChanged: (sort, descending) =>
                unawaited(_saveView(sort: sort.name, descending: descending)),
          ),
          GridToggle(
            grid: _grid,
            onChanged: (next) => _saveView(grid: next),
          ),
          IconButton(
            tooltip: 'Select files',
            icon: const Icon(Icons.checklist),
            onPressed: _selecting
                ? null
                : () => setState(() => _picking = true),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _pull,
          child: FutureBuilder(
            future: _entries,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return ListNotice.error(
                  snapshot.error is PlatformException &&
                          (snapshot.error as PlatformException).code ==
                              'storage_access_required'
                      ? 'Shared storage access is off. Enable it in Settings → Library & storage or grant folder access.'
                      : 'This folder is unavailable. If access was removed, return and choose it again.',
                  actions: [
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
                        child: const Text('Go back'),
                      ),
                  ],
                );
              }
              final listing = snapshot.data;
              if (listing == null) {
                return const ListNotice.loading();
              }
              final entries = listing.entries;
              if (entries.isEmpty && listing.nextOffset == null) {
                return _pullable(const ListNotice('This folder is empty.'));
              }
              final visible = entries
                  .where(
                    (item) =>
                        matchesWords(_query, [item.file.details.name]) &&
                        (item.directory ||
                            _category == null ||
                            item.file.details.category == _category),
                  )
                  .toList();
              visible.sort((a, b) {
                if (a.directory != b.directory) return a.directory ? -1 : 1;
                final down = _preferences.descending;
                final byName = a.file.details.name.toLowerCase().compareTo(
                  b.file.details.name.toLowerCase(),
                );
                final order = switch (_sort) {
                  _FolderSort.name => down ? -byName : byName,
                  _FolderSort.newest => compareKnown(
                    a.modified,
                    b.modified,
                    descending: down,
                  ),
                  // A folder has no size or type of its own.
                  _ when a.directory => 0,
                  _FolderSort.largest => compareKnown<num>(
                    a.file.details.byteLength,
                    b.file.details.byteLength,
                    descending: down,
                  ),
                  _FolderSort.type => compareKnown(
                    a.file.details.extension,
                    b.file.details.extension,
                    descending: down,
                  ),
                };
                return order != 0 ? order : byName;
              });
              _listed = [
                for (final entry in visible)
                  if (!entry.directory) entry,
              ];
              final files = [
                for (final entry in visible)
                  if (!entry.directory) entry.file,
              ];
              final all = files.every(
                (file) => _selected.containsKey(file.reference),
              );
              void selectAll() => setState(() {
                for (final file in files) {
                  all
                      ? _selected.remove(file.reference)
                      : _selected[file.reference] = file;
                }
              });
              return Column(
                children: [
                  if (_selecting)
                    SelectionBar(
                      count: _selected.length,
                      allSelected: all && files.isNotEmpty,
                      onCancel: _updating ? null : _cancel,
                      onToggleAll: _updating ? null : selectAll,
                      onActions: _updating || _selected.isEmpty ? null : _apply,
                    ),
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
                          () => _category = FileCategory.values
                              .asNameMap()[value],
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
                        ? _pullable(
                            const ListNotice('No matching files or folders.'),
                          )
                        : _grid
                        ? GridView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 240,
                                  mainAxisExtent: 88,
                                ),
                            itemCount: visible.length,
                            itemBuilder: (_, index) => _entry(visible[index]),
                          )
                        : ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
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
    ),
  );
}
