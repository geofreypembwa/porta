import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../preview/file_preview.dart';
import '../../shared/selection_bar.dart';
import '../../shared/back_steps.dart';
import '../library/browse_preferences.dart';
import '../../shared/grid_toggle.dart';
import '../library/folder_browser.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import '../search/search_history.dart';
import 'device_library.dart';
import '../../shared/messages.dart';
import '../../shared/file_labels.dart';

/// PORTA's own question about All files access, asked once at start-up like
/// the notification question. Android has no pop-up for this permission, so
/// "Allow" opens Android's page for PORTA, where the person switches it on.
///
/// Nothing is asked when access is already on or not available, when the
/// person said "Not now" before, or off Android. "Not now" is remembered; the
/// "Allow access" line on Home and Settings stay for later.
Future<void> askForStorageAccess(
  BuildContext context,
  DeviceLibrary library,
  LocalLibrary saved,
) async {
  if (!library.android ||
      library.access != DeviceAccess.limited ||
      saved.storagePromptDeclined) {
    return;
  }
  final allow = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('storage-access-prompt'),
      title: const Text('Let PORTA find your files?'),
      content: const Text(
        'PORTA uses Android’s All files access to list your photos, music, '
        'videos and documents in one place, and to rename, move or bin a '
        'file when you ask. File details stay on this device and nothing is '
        'uploaded.\n\n'
        'Android will open a page where you switch it on. You can say no '
        'and still open files with the system picker.',
      ),
      actions: [
        TextButton(
          key: const Key('storage-access-not-now'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: const Key('storage-access-allow'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
  if (allow == null) return;
  if (!allow) {
    await saved.setStoragePromptDeclined(true);
    return;
  }
  if (!context.mounted) return;
  await requestDeviceStorage(context, library, explain: false);
}

Future<void> requestDeviceStorage(
  BuildContext context,
  DeviceLibrary library, {
  bool explain = true,
}) async {
  if (explain && library.access == DeviceAccess.limited) {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Search shared storage'),
        content: const Text(
          'PORTA uses Android’s All files access to find local files by name. '
          'The index stores file details on this device. PORTA leaves file contents untouched. '
          'You can keep using the system picker and authorized folders.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep limited access'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open Android settings'),
          ),
        ],
      ),
    );
    if (proceed != true || !context.mounted) return;
  }
  try {
    await library.openSettings();
  } on PlatformException {
    if (!context.mounted) return;
    showMessage(context, 'Android storage settings could not be opened.');
  }
}

class DeviceLibrarySettings extends StatefulWidget {
  const DeviceLibrarySettings({
    super.key,
    required this.library,
    this.open,
    this.onBatch,
  });

  final DeviceLibrary library;
  final OpenLibraryFile? open;
  final LibraryBatchAction? onBatch;

  @override
  State<DeviceLibrarySettings> createState() => _DeviceLibrarySettingsState();
}

class _DeviceLibrarySettingsState extends State<DeviceLibrarySettings>
    with WidgetsBindingObserver {
  DeviceLibrary get library => widget.library;
  List<BrowserEntry> _authorizedFolders = const [];
  bool _loadingFolders = false;
  bool _authorizing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshAuthorized());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(library.sync());
      unawaited(_refreshAuthorized());
    }
  }

  Future<void> _refreshAuthorized() async {
    if (!library.android) return;
    setState(() => _loadingFolders = true);
    try {
      final roots = await listAuthorizedFolders(channel: library.channel);
      if (mounted) {
        setState(() {
          _authorizedFolders = roots;
          _loadingFolders = false;
        });
      }
    } on Object {
      if (mounted) setState(() => _loadingFolders = false);
    }
  }

  Future<void> _grantFolder() async {
    setState(() => _authorizing = true);
    try {
      final granted = await grantFolderAccess(channel: library.channel);
      if (!mounted) return;
      if (granted == null) {
        showMessage(context, 'No folder access was granted.');
        return;
      }
      await _refreshAuthorized();
    } on PlatformException {
      if (mounted) {
        showMessage(
          context,
          'PORTA couldn’t get read access to that folder. Try a different location.',
        );
      }
    } finally {
      if (mounted) setState(() => _authorizing = false);
    }
  }

  Future<void> _revokeFolder(BrowserEntry root) async {
    await revokeFolderAccess(root.file.reference, channel: library.channel);
    await _refreshAuthorized();
  }

  Future<void> _confirmClear(BuildContext context) async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear device library index?'),
        content: const Text(
          'Clears discovered file details. Your original files, Recent, Favorites and collections stay available.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear index'),
          ),
        ],
      ),
    );
    if (clear == true) await library.clear();
  }

  Future<void> _exclude(BuildContext context) async {
    const root = '/storage/emulated/0';
    var typed = '$root/';
    final path = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Exclude a folder'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Type the folder’s path. Its files and subfolders leave the library; nothing is deleted.',
            ),
            const SizedBox(height: 12),
            TextFormField(
              initialValue: typed,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Folder path'),
              onChanged: (value) => typed = value,
              onFieldSubmitted: (value) => Navigator.pop(dialog, value),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, typed),
            child: const Text('Exclude'),
          ),
        ],
      ),
    );
    final trimmed = path?.trim() ?? '';
    if (trimmed.startsWith('/') && trimmed.length > 1) {
      await library.exclude(trimmed);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Library & storage')),
    body: ListenableBuilder(
      listenable: library,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('Full storage access'),
            subtitle: Text(switch (library.access) {
              DeviceAccess.granted => 'Enabled',
              DeviceAccess.limited => 'Limited access',
              DeviceAccess.unavailable => 'Unavailable in this build',
            }),
          ),
          if (library.access != DeviceAccess.unavailable)
            ListTile(
              title: const Text('Manage storage access'),
              subtitle: const Text(
                'Enable or review All files access in Android Settings.',
              ),
              leading: const Icon(Icons.sd_storage_outlined),
              onTap: () => requestDeviceStorage(context, library),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('Grant folder access'),
            subtitle: const Text(
              'Authorize a folder once using Android’s folder picker.',
            ),
            enabled: !_authorizing,
            onTap: _grantFolder,
          ),
          if (_loadingFolders)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: LinearProgressIndicator(),
            )
          else if (_authorizedFolders.isNotEmpty) ...[
            const _Heading('Authorized folders'),
            for (final root in _authorizedFolders)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(root.file.details.name),
                onTap: widget.open != null && widget.onBatch != null
                    ? () => openBrowserFolder(
                        context,
                        [root],
                        widget.open!,
                        widget.onBatch!,
                      )
                    : null,
                trailing: IconButton(
                  tooltip: 'Remove folder access',
                  icon: const Icon(Icons.close),
                  onPressed: () => _revokeFolder(root),
                ),
              ),
          ],
          ListTile(
            title: const Text('Indexing progress'),
            subtitle: Text(library.statusMessage),
            trailing: library.running
                ? TextButton(
                    onPressed: library.pause,
                    child: const Text('Pause'),
                  )
                : library.paused && library.access == DeviceAccess.granted
                ? TextButton(
                    onPressed: library.resume,
                    child: const Text('Resume'),
                  )
                : null,
          ),
          ListTile(
            title: const Text('Last successful scan'),
            subtitle: Text(
              library.lastScan == null
                  ? 'No completed scan'
                  : dateLabel(library.lastScan!),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('Refresh library'),
            enabled: library.access == DeviceAccess.granted && !library.running,
            onTap: library.access == DeviceAccess.granted && !library.running
                ? library.refresh
                : null,
          ),
          SwitchListTile(
            title: const Text('Include hidden files'),
            subtitle: const Text(
              'Includes names starting with a dot and their folders. Changing this rebuilds the index.',
            ),
            value: library.includeHidden,
            onChanged: library.access == DeviceAccess.granted
                ? library.setHidden
                : null,
          ),
          const _Heading('Excluded folders'),
          if (library.excluded.isEmpty)
            const ListTile(
              title: Text('No folders are excluded'),
              subtitle: Text(
                'Excluded folders and the files in them stay out of search, Images, Videos, Audio and Documents.',
              ),
            ),
          for (final path in library.excluded)
            ListTile(
              leading: const Icon(Icons.folder_off_outlined),
              title: Text(path),
              trailing: IconButton(
                tooltip: 'Include this folder again',
                icon: const Icon(Icons.close),
                onPressed: () => library.include(path),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('Exclude a folder'),
            enabled: library.access == DeviceAccess.granted,
            onTap: library.access == DeviceAccess.granted
                ? () => _exclude(context)
                : null,
          ),
          const Divider(),
          ListTile(
            title: const Text('Clear library index'),
            leading: const Icon(Icons.delete_outline),
            onTap: library.access != DeviceAccess.unavailable
                ? () => _confirmClear(context)
                : null,
          ),
        ],
      ),
    ),
  );
}

class DeviceLibraryScreen extends StatefulWidget {
  const DeviceLibraryScreen({
    super.key,
    required this.title,
    required this.library,
    required this.onOpen,
    required this.onMenu,
    required this.onSaved,
    this.kind,
    this.search = false,
    this.history,
    this.onBatch,
  });

  final String title;
  final DeviceLibrary library;
  final SearchHistory? history;
  final ValueChanged<LibraryFile> onOpen;
  final ValueChanged<LibraryFile> onMenu;
  final VoidCallback onSaved;
  final String? kind;
  final bool search;

  /// What can be done with several files; without it none can be selected.
  final Future<bool> Function(List<LibraryFile>)? onBatch;

  @override
  State<DeviceLibraryScreen> createState() => _DeviceLibraryScreenState();
}

class _DeviceLibraryScreenState extends State<DeviceLibraryScreen> {
  final _results = <Uri, DeviceFile>{};
  late String? _kind = widget.kind;
  String? _volume;
  String? _extension;
  String _folder = '';
  final _field = TextEditingController();
  bool _volumeUnavailable = false;

  /// Remembered between visits, like the grid or list choice.
  late String _order = _savedOrder();
  String _query = '';
  bool get _grid => BrowsePreferences.shared.listGrid;

  /// Kept while the search changes, so files can be gathered from several.
  final _selected = <Uri, LibraryFile>{};

  /// Set by the Select button, before anything is chosen.
  bool _picking = false;
  bool _updating = false;
  bool get _choosing => _picking || _selected.isNotEmpty;

  void _endChoosing() => setState(() {
    _picking = false;
    _selected.clear();
  });

  void _toggle(LibraryFile file) {
    if (_updating) return;
    setState(() {
      if (_selected.remove(file.reference) == null) {
        _selected[file.reference] = file;
      }
    });
  }

  Future<void> _apply() async {
    setState(() => _updating = true);
    try {
      if (await widget.onBatch!(_selected.values.toList()) && mounted) {
        _endChoosing();
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  void _open(LibraryFile file) {
    widget.history?.record(_query);
    widget.onOpen(file);
  }

  void _preview(LibraryFile file) {
    final files = [for (final entry in _results.values) entry.file];
    previewFiles(
      context,
      files: files,
      index: files.indexOf(file),
      open: _open,
      select: widget.onBatch == null ? null : _toggle,
      menu: widget.onMenu,
    );
  }

  static String _savedOrder() {
    final saved = BrowsePreferences.shared.orderFor('device')?.$1;
    return const {'name', 'date', 'size', 'type'}.contains(saved)
        ? saved!
        : 'name';
  }

  Future<void> _remember(Future<void> saving) async {
    try {
      await saving;
    } on Exception {
      if (mounted) showMessage(context, 'Couldn’t save that choice.');
    }
  }

  bool _loading = false;
  bool _hasMore = false;
  bool _failed = false;
  int _offset = 0;
  int _request = 0;
  Timer? _debounce;
  (DeviceAccess, DateTime?, bool, bool, int, String)? _seen;

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_onStatus);
    _onStatus();
    // The index looks only when asked, so a search has to ask, and again when
    // PORTA comes back: files may have arrived meanwhile.
    _resumed = AppLifecycleListener(onResume: _look);
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  late final AppLifecycleListener _resumed;

  void _look() {
    if (mounted) {
      unawaited(widget.library.refreshIfOlder(const Duration(minutes: 1)));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _resumed.dispose();
    _field.dispose();
    widget.library.removeListener(_onStatus);
    super.dispose();
  }

  void _onStatus() {
    final library = widget.library;
    final next = (
      library.access,
      library.lastScan,
      library.running,
      library.paused,
      library.forgotten,
      library.volumes.keys.join('\n'),
    );
    if (_seen == next) {
      setState(() {});
      return;
    }
    _seen = next;
    if (_volume != null && !library.volumes.containsKey(_volume)) {
      _volumeUnavailable = library.access == DeviceAccess.granted;
      _volume = null;
    }
    unawaited(_read(reset: true));
  }

  Future<void> _read({bool reset = false}) async {
    if (_loading && !reset) return;
    final request = ++_request;
    setState(() {
      if (reset) {
        _results.clear();
        _offset = 0;
        _hasMore = false;
      }
      _failed = false;
      _loading = widget.library.access == DeviceAccess.granted;
    });
    if (!_loading) return;
    try {
      final page = await widget.library.page(
        query: _query,
        kind: _kind,
        volume: _volume,
        order: _order,
        offset: _offset,
        extension: _extension,
        folder: _folder,
      );
      if (!mounted || request != _request) return;
      setState(() {
        for (final item in page.files) {
          _results[item.file.reference] = item;
        }
        _hasMore = page.hasMore;
        _offset += page.pageSize;
      });
    } on PlatformException {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _search(String value) {
    _query = value;
    _debounce?.cancel();
    ++_request;
    setState(() {
      _loading = true;
      _results.clear();
    });
    _debounce = Timer(
      const Duration(milliseconds: 250),
      () => _read(reset: true),
    );
  }

  Widget _row(DeviceFile entry) => LibraryRow(
    file: entry.file,
    onOpen: _choosing ? () => _toggle(entry.file) : () => _open(entry.file),
    onMenu: () => widget.onMenu(entry.file),
    onSelect: widget.onBatch == null ? null : () => _toggle(entry.file),
    // Holding looks inside, as in the other lists; while selecting it picks.
    onHold: () => _choosing ? _toggle(entry.file) : _preview(entry.file),
    choosing: _choosing,
    selected: _selected.containsKey(entry.file.reference),
    location: [
      entry.volume,
      entry.parent.split('/').last,
    ].whereType<String>().where((item) => item.isNotEmpty).join(' · '),
  );

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (library.access == DeviceAccess.granted)
            GridToggle(
              grid: _grid,
              onChanged: (next) {
                final saving = BrowsePreferences.shared.update(listGrid: next);
                setState(() {});
                unawaited(_remember(saving));
              },
            ),
          if (library.access == DeviceAccess.granted && widget.onBatch != null)
            IconButton(
              tooltip: 'Select files',
              icon: const Icon(Icons.checklist),
              onPressed: _choosing
                  ? null
                  : () => setState(() => _picking = true),
            ),
          IconButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => DeviceLibrarySettings(library: library),
              ),
            ),
            tooltip: 'Library & storage',
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: library.access == DeviceAccess.granted
            ? _selectable()
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(library.statusMessage),
                  const SizedBox(height: 12),
                  if (library.access == DeviceAccess.limited)
                    FilledButton(
                      onPressed: () => requestDeviceStorage(context, library),
                      child: const Text('Enable device library'),
                    ),
                  OutlinedButton(
                    onPressed: widget.onSaved,
                    child: const Text('Browse saved files'),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _suggestions(SearchHistory history) => ListenableBuilder(
    listenable: history,
    builder: (context, _) {
      final items = history
          .suggestions(_query)
          .where((item) => item.toLowerCase() != _query.trim().toLowerCase())
          .take(6)
          .toList();
      if (items.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final item in items)
              InputChip(
                avatar: const Icon(Icons.history, size: 18),
                label: Text(item),
                tooltip: 'Search for $item',
                deleteButtonTooltipMessage: 'Forget $item',
                onPressed: () {
                  _field.text = item;
                  _field.selection = TextSelection.collapsed(
                    offset: item.length,
                  );
                  _search(item);
                },
                onDeleted: () => history.remove(item),
              ),
            TextButton(
              onPressed: history.clear,
              child: const Text('Clear history'),
            ),
          ],
        ),
      );
    },
  );

  /// The list under its selection bar, which stays while the list scrolls.
  Widget _selectable() {
    final shown = [for (final entry in _results.values) entry.file];
    final all =
        shown.isNotEmpty &&
        shown.every((file) => _selected.containsKey(file.reference));
    return BackHold(
      active: _choosing,
      child: PopScope(
        canPop: !_choosing,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _choosing && !_updating) _endChoosing();
        },
        child: Column(
          children: [
            if (_choosing)
              SelectionBar(
                count: _selected.length,
                allSelected: all,
                onCancel: _updating ? null : _endChoosing,
                onToggleAll: _updating
                    ? null
                    : () => setState(() {
                        for (final file in shown) {
                          all
                              ? _selected.remove(file.reference)
                              : _selected[file.reference] = file;
                        }
                      }),
                onActions: _updating || _selected.isEmpty ? null : _apply,
              ),
            Expanded(child: _indexedFiles()),
          ],
        ),
      ),
    );
  }

  Widget _indexedFiles() {
    final library = widget.library;
    final entries = _results.values.toList();
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _field,
                  autofocus: widget.search,
                  onChanged: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: widget.history?.record,
                  decoration: InputDecoration(
                    labelText: 'Search device files',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _field.clear();
                              _search('');
                            },
                          ),
                  ),
                ),
                if (widget.history != null) _suggestions(widget.history!),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  children: [
                    if (widget.kind == null)
                      DropdownButton<String>(
                        value: _kind ?? '',
                        items: const [
                          DropdownMenuItem(value: '', child: Text('All types')),
                          DropdownMenuItem(
                            value: 'images',
                            child: Text('Images'),
                          ),
                          DropdownMenuItem(
                            value: 'videos',
                            child: Text('Videos'),
                          ),
                          DropdownMenuItem(
                            value: 'audio',
                            child: Text('Audio'),
                          ),
                          DropdownMenuItem(
                            value: 'documents',
                            child: Text('Documents'),
                          ),
                          DropdownMenuItem(
                            value: 'other',
                            child: Text('Other files'),
                          ),
                        ],
                        onChanged: (value) {
                          _kind = value == '' ? null : value;
                          if (!searchFormats(_kind).contains(_extension)) {
                            _extension = null;
                          }
                          unawaited(_read(reset: true));
                        },
                      ),
                    DropdownButton<String>(
                      value: _volume ?? '',
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('All volumes'),
                        ),
                        for (final entry in library.volumes.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value),
                          ),
                      ],
                      onChanged: (value) {
                        _volume = value == '' ? null : value;
                        _volumeUnavailable = false;
                        unawaited(_read(reset: true));
                      },
                    ),
                    DropdownButton<String>(
                      value: _order,
                      items: const [
                        DropdownMenuItem(value: 'name', child: Text('Name')),
                        DropdownMenuItem(
                          value: 'date',
                          child: Text('Date modified'),
                        ),
                        DropdownMenuItem(value: 'size', child: Text('Size')),
                        DropdownMenuItem(
                          value: 'type',
                          child: Text('File type'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _order = value;
                        unawaited(
                          _remember(
                            BrowsePreferences.shared.setOrder(
                              'device',
                              value,
                              value != 'name' && value != 'type',
                            ),
                          ),
                        );
                        unawaited(_read(reset: true));
                      },
                    ),
                    DropdownButton<String>(
                      value: _extension ?? '',
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('All formats'),
                        ),
                        for (final format in searchFormats(_kind))
                          DropdownMenuItem(
                            value: format,
                            child: Text(format.toUpperCase()),
                          ),
                      ],
                      onChanged: (value) {
                        _extension = value == '' ? null : value;
                        unawaited(_read(reset: true));
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  onChanged: (value) {
                    _folder = value.trim();
                    _debounce?.cancel();
                    _debounce = Timer(
                      const Duration(milliseconds: 250),
                      () => _read(reset: true),
                    );
                  },
                  decoration: const InputDecoration(
                    labelText: 'Only in folders named…',
                    prefixIcon: Icon(Icons.folder_outlined),
                  ),
                ),
                if (_volumeUnavailable)
                  const Text(
                    'The selected storage volume is unavailable. Showing the volumes still connected.',
                  ),
                Text(library.statusMessage),
                if (library.running) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
        if (_grid)
          SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 300,
              mainAxisExtent: 104,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, index) => _row(entries[index]),
              childCount: entries.length,
            ),
          )
        else
          SliverList.builder(
            itemCount: entries.length,
            itemBuilder: (_, index) => _row(entries[index]),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : _failed
                  ? TextButton(
                      onPressed: () => _read(reset: true),
                      child: const Text('Retry search'),
                    )
                  : _hasMore
                  ? TextButton(
                      onPressed: _read,
                      child: const Text('Load more results'),
                    )
                  : entries.isEmpty
                  ? Text(
                      library.incomplete || library.running
                          ? 'No matches in the current index.'
                          : 'No matching files.',
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// File formats offered by the search filter, for a category or for all files.
List<String> searchFormats(String? kind) => switch (kind) {
  'images' => const [
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'heic',
    'svg',
    'tiff',
    'psd',
    'dng',
    'ico',
  ],
  'videos' => const ['mp4', 'mkv', 'webm', 'mov', 'avi', '3gp', 'm4v'],
  'audio' => const ['mp3', 'm4a', 'flac', 'ogg', 'opus', 'wav', 'aac'],
  'documents' => const [
    'pdf',
    'docx',
    'xlsx',
    'pptx',
    'txt',
    'md',
    'html',
    'csv',
    'json',
    'xml',
  ],
  _ => const [
    'pdf',
    'docx',
    'xlsx',
    'pptx',
    'txt',
    'jpg',
    'png',
    'mp4',
    'mp3',
    'html',
  ],
};
