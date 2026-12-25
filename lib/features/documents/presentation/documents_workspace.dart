import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/brisk_artwork.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/library_floating_header.dart';
import '../../library/local_library.dart';
import '../../media/folder_tree.dart';
import '../../pdf/pdf_arrange_screen.dart';
import '../data/document_library.dart';
import '../data/document_store.dart';
import '../document_services.dart';
import '../domain/document_format.dart';
import '../domain/document_item.dart';
import 'document_folders.dart';
import 'document_list_view.dart';
import '../../../shared/scroll_peek.dart';
import '../../../shared/messages.dart';
import '../../../shared/file_labels.dart';

/// Opens Documents. [onOpen] is PORTA's shared opening pipeline, so a
/// document opened here is routed, recorded and cleaned up exactly as from
/// Home, Recent or the picker.
Future<void> openDocumentsWorkspace(
  BuildContext context, {
  required ValueChanged<LibraryFile> onOpen,
  VoidCallback? onDeviceSettings,
  Widget Function(Widget)? wrap,
  VoidCallback? onPickFile,
  Future<String?> Function()? pickFolder,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    settings: const RouteSettings(name: documentsWorkspaceRoute),
    builder: (_) {
      final screen = DocumentsWorkspaceScreen(
        onOpen: onOpen,
        onDeviceSettings: onDeviceSettings,
        onPickFile: onPickFile,
        pickFolder: pickFolder,
      );
      return wrap?.call(screen) ?? screen;
    },
  ),
);

/// The Library tabs, in order. "All" comes first.
const _libraryFamilies = [
  DocumentFamily.pdf,
  DocumentFamily.word,
  DocumentFamily.spreadsheet,
  DocumentFamily.presentation,
  DocumentFamily.text,
  DocumentFamily.web,
  DocumentFamily.other,
];

class DocumentsWorkspaceScreen extends StatefulWidget {
  const DocumentsWorkspaceScreen({
    super.key,
    required this.onOpen,
    this.onDeviceSettings,
    this.onPickFile,
    this.pickFolder,
  });

  final ValueChanged<LibraryFile> onOpen;
  final VoidCallback? onDeviceSettings;
  final VoidCallback? onPickFile;
  final Future<String?> Function()? pickFolder;

  @override
  State<DocumentsWorkspaceScreen> createState() =>
      _DocumentsWorkspaceScreenState();
}

class _DocumentsWorkspaceScreenState extends State<DocumentsWorkspaceScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// Files arrive from downloads and other apps, so an older scan is not
  /// shown for long.
  static const _scanAge = Duration(minutes: 1);

  late DocumentServices _services;
  late final TabController _tabs;
  bool _atHome = true;

  @override
  void initState() {
    super.initState();
    _services = DocumentScope.read(context)!;
    _tabs = TabController(
      length: _libraryFamilies.length + 2,
      vsync: this,
      initialIndex: _services.libraryTab.clamp(0, _libraryFamilies.length + 1),
    )..addListener(_tabChanged);
    _atHome = _tabs.index == 0;
    _services.workspaceChanges.addListener(_workspaceChanged);
    final library = _services.loadedLibrary;
    if (library != null) unawaited(library.ensureLoaded());
    WidgetsBinding.instance.addObserver(this);
    unawaited(library?.device?.refreshIfOlder(_scanAge));
  }

  /// Back from a download or another app, there may be new documents.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_services.loadedLibrary?.device?.refreshIfOlder(_scanAge));
    }
  }

  /// Looks for new files on the device when PORTA may read it, otherwise
  /// re-reads PORTA's own index.
  Future<void> _refresh(DocumentLibrary library) async {
    if (await library.device?.rescan() ?? false) return;
    if (!library.loading) await library.reload();
  }

  void _tabChanged() {
    _services.libraryTab = _tabs.index;
    // Back goes to All first, so the screen only rebuilds when that changes.
    final home = _tabs.index == 0;
    if (home != _atHome && mounted) setState(() => _atHome = home);
  }

  void _workspaceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _services.workspaceChanges.removeListener(_workspaceChanged);
    // Documents always opens on Library, whatever it was left on.
    _services.workspace = DocumentWorkspace.library;
    _tabs.dispose();
    super.dispose();
  }

  void _open(DocumentItem item) => widget.onOpen(item.file);

  void _setWorkspace(DocumentWorkspace workspace) =>
      setState(() => _services.workspace = workspace);

  @override
  Widget build(BuildContext context) {
    final library = _services.loadedLibrary;
    final explore = _services.workspace == DocumentWorkspace.explore;
    // Decided now, so it does not matter whether an open Explore folder
    // handles the same Back first.
    final exploreAtTop = explore && _services.exploreFolder == null;
    void search() {
      if (library == null) return;
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => DocumentSearchScreen(onOpen: _open)),
      );
    }

    return BriskLibrarySearchShortcut(
      onSearch: search,
      // Back leaves Documents only from All in Library. Explore first goes up
      // its folders and then back to Library; a type tab or Folders goes to
      // All.
      child: PopScope(
        canPop: !explore && _atHome,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (exploreAtTop) {
            _setWorkspace(DocumentWorkspace.library);
          } else if (!explore) {
            _tabs.animateTo(0);
          }
        },
        child: Scaffold(
          appBar: briskLibraryBar(
            context,
            title: 'Documents',
            exploring: explore,
            onSearch: search,
            onSwitch: () => _setWorkspace(
              explore ? DocumentWorkspace.library : DocumentWorkspace.explore,
            ),
            onSettings: () => _menu(context, 'settings'),
            actions: [
              PopupMenuButton<String>(
                tooltip: 'More options',
                onSelected: (value) => _menu(context, value),
                itemBuilder: (_) => [
                  if (widget.onPickFile != null)
                    const PopupMenuItem(
                      value: 'pick',
                      child: Text('Open a file'),
                    ),
                  if (library != null)
                    const PopupMenuItem(
                      value: 'newPdf',
                      child: Text('New PDF…'),
                    ),
                  if (library != null)
                    const PopupMenuItem(
                      value: 'refresh',
                      child: Text('Refresh library'),
                    ),
                ],
              ),
            ],
          ),
          body: library == null
              ? const Center(
                  child: Text('Documents is not available right now.'),
                )
              : ListenableBuilder(
                  listenable: Listenable.merge([
                    library,
                    library.library,
                    _services.store,
                  ]),
                  builder: (context, _) => explore
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _status(context, library) ??
                                const SizedBox.shrink(),
                            Expanded(child: _ExploreView(onOpen: _open)),
                          ],
                        )
                      : _library(context, library),
                ),
        ),
      ),
    );
  }

  /// The Library workspace: the banner is the start of the list and leaves
  /// first, coming back only when the list is at its top; the tabs and chips
  /// slide away with the list and back in by exactly as far as the finger
  /// moves, wherever in the list that is.
  Widget _library(BuildContext context, DocumentLibrary library) {
    final tall =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom >=
        briskTallScreenHeight;
    final detail =
        "${library.items.length} ${library.items.length == 1 ? 'document' : 'documents'}";
    return FloatingHeaderScrollView(
      controller: _tabs,
      onRefresh: () => _refresh(library),
      banner: tall
          ? Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
              child: BriskWorkspaceBanner(
                title: 'Documents',
                detail: '$detail on this device',
                artwork: BriskArtwork.gateway,
                minHeight: 58,
                verticalPadding: 8,
              ),
            )
          : null,
      floating: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BriskLibraryHeader(
            title: 'Documents',
            artwork: BriskArtwork.gateway,
            detail: detail,
            controller: _tabs,
            showBanner: false,
            tabs: [
              'All',
              for (final family in _libraryFamilies) family.label,
              'Folders',
            ],
            collections: [
              for (final collection in DocumentCollection.values)
                ActionChip(
                  label: Text(collection.label),
                  onPressed: () => _openCollection(context, collection, _open),
                ),
            ],
          ),
          if (tall) _status(context, library) ?? const SizedBox.shrink(),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          for (final (i, page) in [
            _LibraryList(
              family: null,
              onOpen: _open,
              onPickFile: widget.onPickFile,
            ),
            for (final family in _libraryFamilies)
              _LibraryList(
                family: family,
                onOpen: _open,
                onPickFile: widget.onPickFile,
              ),
            DocumentFoldersTab(onOpen: _open),
          ].indexed)
            LibraryTab(index: i, child: page),
        ],
      ),
    );
  }

  Widget? _status(BuildContext context, DocumentLibrary library) {
    final String? text;
    if (library.loading && library.items.isEmpty) {
      text = 'Loading your documents…';
    } else if (library.source == DocumentLibrarySource.deviceIndex &&
        !library.deviceAccess) {
      text = 'Allow storage access in Library & storage to list documents on this device. Files you open in PORTA still appear.';
    } else if (library.source == DocumentLibrarySource.documentFolders &&
        _services.store.folders.isEmpty) {
      text = 'Add a folder in Documents settings to list its documents.';
    } else if (library.truncated) {
      text = 'Showing the first ${DocumentLibrary.maxDocuments} documents.';
    } else {
      text = null;
    }
    if (text == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }

  Future<void> _menu(BuildContext context, String value) async {
    switch (value) {
      case 'pick':
        widget.onPickFile?.call();
      case 'newPdf':
        await openPdfArrange(
          context,
          onChanged: () => unawaited(_services.filesChanged()),
        );
      case 'refresh':
        final library = _services.loadedLibrary;
        if (library != null) await _refresh(library);
      case 'settings':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DocumentSettingsScreen(
              onDeviceSettings: widget.onDeviceSettings,
              pickFolder: widget.pickFolder,
            ),
          ),
        );
    }
  }
}

class _LibraryList extends StatelessWidget {
  const _LibraryList({
    required this.family,
    required this.onOpen,
    this.onPickFile,
  });

  final DocumentFamily? family;
  final ValueChanged<DocumentItem> onOpen;
  final VoidCallback? onPickFile;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final library = services.loadedLibrary!;
    final resume = family == null && services.store.resumeCard
        ? collectionItems(
            DocumentCollection.continueReading,
            services,
          ).firstOrNull
        : null;
    final items = family == null
        ? library.items
        : [
            for (final item in library.items)
              if (item.family == family) item,
          ];
    return DocumentListView(
      key: PageStorageKey('library:${family?.name ?? 'all'}'),
      items: items,
      onOpen: onOpen,
      sortKey: 'library:${family?.name ?? 'all'}',
      header: resume == null
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    title: const Text('Resume reading'),
                    trailing: TextButton(
                      onPressed: () => _openCollection(
                        context,
                        DocumentCollection.continueReading,
                        onOpen,
                      ),
                      child: const Text('View all'),
                    ),
                  ),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.auto_stories_outlined),
                      title: Text(resume.name),
                      subtitle: Text(
                        services.store.position(resume.reference)?.label ?? '',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => onOpen(resume),
                    ),
                  ),
                ],
              ),
            ),
      emptyMessage: library.loading
          ? 'Loading…'
          : family == null
          ? 'No documents found yet.'
          : 'No ${family!.label.toLowerCase()} found.',
      emptyAction: onPickFile == null || library.loading
          ? null
          : OutlinedButton.icon(
              onPressed: onPickFile,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Open a file'),
            ),
    );
  }
}

enum DocumentCollection {
  continueReading('Continue reading', Icons.auto_stories_outlined),
  recentlyOpened('Recently opened', Icons.history),
  recentlyAdded('Recently added', Icons.new_releases_outlined),
  favorites('Favorites', Icons.star_outline);

  const DocumentCollection(this.label, this.icon);
  final String label;
  final IconData icon;
}

void _openCollection(
  BuildContext context,
  DocumentCollection collection,
  ValueChanged<DocumentItem> onOpen,
) {
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) =>
          DocumentCollectionScreen(collection: collection, onOpen: onOpen),
    ),
  );
}

/// Items of a collection, resolved against the library so moved or removed
/// files still show their last known name.
List<DocumentItem> collectionItems(
  DocumentCollection collection,
  DocumentServices services,
) {
  final store = services.store;
  final library = services.loadedLibrary!;
  switch (collection) {
    case DocumentCollection.continueReading:
      return [
        for (final (reference, position) in store.continueReading)
          library.resolve(
            reference,
            name: position.name,
            byteLength: position.byteLength,
          ),
      ];
    case DocumentCollection.recentlyOpened:
      return [
        for (final entry in store.history)
          library.resolve(
            entry.reference,
            name: entry.name,
            byteLength: entry.byteLength,
          ),
      ];
    case DocumentCollection.recentlyAdded:
      return [
        for (final item in library.items)
          if (store.firstSeen(item.reference) != null) item,
      ];
    case DocumentCollection.favorites:
      return [
        for (final file in library.library.favorites)
          if (documentFormatFor(extensionOf(file.details.name)) != null)
            library.item(file.reference) ?? DocumentItem.fromLibraryFile(file),
      ];
  }
}

class DocumentCollectionScreen extends StatelessWidget {
  const DocumentCollectionScreen({
    super.key,
    required this.collection,
    required this.onOpen,
  });

  final DocumentCollection collection;
  final ValueChanged<DocumentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final store = services.store;
    final library = services.loadedLibrary!;
    return Scaffold(
      appBar: AppBar(
        title: Text(collection.label),
        actions: [
          if (collection == DocumentCollection.recentlyOpened)
            TextButton(
              onPressed: () => _clearHistory(context, store),
              child: const Text('Clear'),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, library, library.library]),
        builder: (context, _) {
          final items = collectionItems(collection, services);
          final opened = {
            for (final entry in store.history) entry.reference: entry.opened,
          };
          return DocumentListView(
            items: items,
            onOpen: onOpen,
            sortKey: switch (collection) {
              DocumentCollection.recentlyAdded => 'collection:added',
              DocumentCollection.favorites => 'collection:favorites',
              _ => null,
            },
            initialSort: collection == DocumentCollection.recentlyAdded
                ? DocumentSort.added
                : DocumentSort.name,
            emptyMessage: switch (collection) {
              DocumentCollection.continueReading =>
                store.savePositions
                    ? 'Documents you stop part-way through appear here.'
                    : 'Saving reading positions is turned off in Documents settings.',
              DocumentCollection.recentlyOpened =>
                store.rememberHistory
                    ? 'Documents you open appear here.'
                    : 'Reading history is turned off in Documents settings.',
              DocumentCollection.recentlyAdded =>
                'Documents PORTA finds appear here, newest first.',
              DocumentCollection.favorites =>
                'Star a document to keep it here.',
            },
            detailOf: switch (collection) {
              DocumentCollection.recentlyOpened => (item) {
                final date = opened[item.reference];
                return date == null ? null : 'Opened ${dateLabel(date)}';
              },
              DocumentCollection.recentlyAdded => (item) {
                final date = store.firstSeen(item.reference);
                return date == null ? null : 'Added ${dateLabel(date)}';
              },
              _ => null,
            },
            extraActions: collection == DocumentCollection.recentlyOpened
                ? (item) => [
                    DocumentAction(
                      'Remove from Recently opened',
                      Icons.history_toggle_off,
                      () => store.removeOpened(item.reference),
                    ),
                  ]
                : null,
          );
        },
      ),
    );
  }

  Future<void> _clearHistory(BuildContext context, DocumentStore store) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Clear Recently opened?'),
        content: const Text(
          'Only this list is cleared. Files, saved positions, bookmarks, Favorites and PORTA Recent stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true) await store.clearHistory();
  }
}

/// Storage volumes, then folders that contain documents or lead to them.
class _ExploreView extends StatelessWidget {
  const _ExploreView({required this.onOpen});

  final ValueChanged<DocumentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final library = services.loadedLibrary!;
    final roots = library.folders;
    final path = services.exploreFolder;
    List<MediaFolder<DocumentItem>>? chain;
    if (path != null) {
      for (final root in roots) {
        chain = root.find(path);
        if (chain != null) break;
      }
    }
    if (chain == null) {
      // The folder is gone (for example, a removed SD card): show volumes.
      if (path != null) services.exploreFolder = null;
      return _ExploreHome(
        roots: roots,
        loading: library.loading,
        open: (folder) => _go(context, folder.path),
      );
    }
    final folder = chain.last;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _go(context, chain!.length > 1 ? chain[chain.length - 2].path : null);
      },
      child: DocumentListView(
        key: PageStorageKey('explore:${folder.path}'),
        items: folder.items,
        onOpen: onOpen,
        sortKey: 'explore',
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Breadcrumbs(chain: chain, go: (target) => _go(context, target)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        DocumentSearchScreen(onOpen: onOpen, folder: folder),
                  ),
                ),
                icon: const Icon(Icons.search),
                label: const Text('Search this folder'),
              ),
            ),
          ],
        ),
        emptyMessage: folder.folders.isEmpty
            ? 'No documents directly in this folder.'
            : 'No documents directly in this folder. Open a folder above.',
        before: [
          SliverList.list(
            children: [
              for (final child in folder.folders)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(child.name),
                  subtitle: Text(
                    child.totalItems == 1
                        ? '1 document'
                        : '${child.totalItems} documents',
                  ),
                  onTap: () => _go(context, child.path),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _go(BuildContext context, String? path) {
    final services = DocumentScope.of(context);
    services.exploreFolder = path;
    services.workspaceChanges.value++;
  }
}

class _ExploreHome extends StatelessWidget {
  const _ExploreHome({
    required this.roots,
    required this.loading,
    required this.open,
  });

  final List<MediaFolder<DocumentItem>> roots;
  final bool loading;
  final ValueChanged<MediaFolder<DocumentItem>> open;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        const BriskExploreHeading(title: 'documents'),
        if (roots.isEmpty)
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(
              loading ? 'Loading folders…' : 'No document folders yet',
            ),
            subtitle: const Text(
              'Documents opened from the picker appear in Library.',
            ),
          ),
        if (roots.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(
              'Storage',
              style: Theme.of(context).textTheme.titleMedium,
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
              '${root.totalItems == 1 ? '1 document' : '${root.totalItems} documents'} · ${root.path}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => open(root),
          ),
      ],
    );
  }
}

class _Breadcrumbs extends StatelessWidget {
  const _Breadcrumbs({required this.chain, required this.go});

  final List<MediaFolder<DocumentItem>> chain;
  final ValueChanged<String?> go;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    reverse: true,
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
    child: Row(
      children: [
        TextButton(onPressed: () => go(null), child: const Text('Storage')),
        for (final (index, folder) in chain.indexed) ...[
          const Icon(Icons.chevron_right, size: 18),
          TextButton(
            onPressed: index == chain.length - 1 ? null : () => go(folder.path),
            child: Text(folder.name),
          ),
        ],
      ],
    ),
  );
}

/// Searches names, types and folders of every listed document. It does not
/// search the text inside documents, and says so.
class DocumentSearchScreen extends StatefulWidget {
  const DocumentSearchScreen({super.key, required this.onOpen, this.folder});

  final ValueChanged<DocumentItem> onOpen;
  final MediaFolder<DocumentItem>? folder;

  @override
  State<DocumentSearchScreen> createState() => _DocumentSearchScreenState();
}

class _DocumentSearchScreenState extends State<DocumentSearchScreen> {
  String _query = '';
  DocumentFamily? _family;
  bool _searchAll = false;

  static List<DocumentItem> search(
    List<DocumentItem> items,
    String query,
    DocumentFamily? family,
  ) {
    final words = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    return [
      for (final item in items)
        if ((family == null || item.family == family) &&
            words.every((word) {
              final haystack =
                  '${item.name}\n${item.folder ?? ''}\n${item.format?.label ?? ''}'
                      .toLowerCase();
              return haystack.contains(word);
            }))
          item,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final library = DocumentScope.of(context).loadedLibrary!;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          maxLength: 120,
          decoration: const InputDecoration(
            hintText: 'Search documents',
            counterText: '',
            border: InputBorder.none,
          ),
          onChanged: (value) => setState(() => _query = value.trim()),
        ),
      ),
      body: ListenableBuilder(
        listenable: library,
        builder: (context, _) {
          final folder = _searchAll ? null : widget.folder;
          final scoped = folder == null
              ? library.items
              : [
                  for (final root in library.folders)
                    if (root.volume == folder.volume)
                      ...?root.find(folder.path)?.last.descendants,
                ];
          final results = _query.isEmpty && _family == null
              ? const <DocumentItem>[]
              : search(scoped, _query, _family);
          return DocumentListView(
            items: results,
            onOpen: widget.onOpen,
            sortKey: 'search',
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.folder != null)
                  ListTile(
                    title: Text(
                      folder == null
                          ? 'All documents'
                          : 'Searching ${folder.name} and subfolders',
                    ),
                    trailing: folder == null
                        ? null
                        : TextButton(
                            onPressed: () => setState(() => _searchAll = true),
                            child: const Text('Search all'),
                          ),
                  ),
                ScrollPeek(
                  peekId: 'documents families',
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        for (final family in _libraryFamilies)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: FilterChip(
                              label: Text(family.label),
                              selected: _family == family,
                              onSelected: (on) =>
                                  setState(() => _family = on ? family : null),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: Text(
                    'Searches file names, types and folders — not the text inside documents.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            emptyMessage: _query.isEmpty && _family == null
                ? 'Type a name, type or folder.'
                : 'No documents match.',
          );
        },
      ),
    );
  }
}

/// Documents settings. Every option changes real behavior; clearing data
/// never deletes files, Favorites, collections or PORTA Recent.
class DocumentSettingsScreen extends StatelessWidget {
  const DocumentSettingsScreen({
    super.key,
    this.onDeviceSettings,
    this.pickFolder,
  });

  final VoidCallback? onDeviceSettings;
  final Future<String?> Function()? pickFolder;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final store = services.store;
    final library = services.loadedLibrary;
    return Scaffold(
      appBar: AppBar(title: const Text('Documents settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, ?library]),
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _heading(context, 'Reading'),
            ListTile(
              title: const Text('When a document has a saved position'),
              subtitle: Text(store.resume.label),
              onTap: () => _chooseResume(context, store),
            ),
            SwitchListTile(
              title: const Text('Save reading positions'),
              subtitle: const Text(
                'Pages, lines and sheets, stored only on this device.',
              ),
              value: store.savePositions,
              onChanged: (value) =>
                  _run(context, () => store.setSavePositions(value)),
            ),
            const Divider(),
            _heading(context, 'Library'),
            if (library != null)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Refresh library'),
                subtitle: Text(
                  library.loading
                      ? 'Refreshing…'
                      : '${library.items.length} documents known',
                ),
                onTap: library.loading
                    ? null
                    : () async {
                        // New files on the device when PORTA may read it,
                        // otherwise PORTA's own index is re-read.
                        if (await library.device?.rescan() ?? false) return;
                        await library.reload();
                      },
              ),
            if (library?.source == DocumentLibrarySource.documentFolders) ...[
              for (final folder in store.folders)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder),
                  trailing: IconButton(
                    tooltip: 'Remove folder from Documents',
                    onPressed: () async {
                      await _run(context, () => store.removeFolder(folder));
                      await library?.reload();
                    },
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ),
              if (pickFolder != null)
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: const Text('Add a folder'),
                  subtitle: const Text('Files stay where they are.'),
                  onTap: () async {
                    final folder = await pickFolder!();
                    if (folder == null || !context.mounted) return;
                    await _run(context, () => store.addFolder(folder));
                    await library?.reload();
                  },
                ),
            ],
            SwitchListTile(
              title: const Text('Show Resume reading on Documents home'),
              subtitle: const Text(
                'A card for the document you read last. Home already shows '
                'where you left off; Continue reading lists them all.',
              ),
              value: store.resumeCard,
              onChanged: (value) =>
                  _run(context, () => store.setResumeCard(value)),
            ),
            SwitchListTile(
              title: const Text('Show previews'),
              subtitle: const Text(
                'A picture of the first page, cells or lines of each document '
                'in lists. Drawn on this device and never saved or sent.',
              ),
              value: store.previews,
              onChanged: (value) =>
                  _run(context, () => store.setPreviews(value)),
            ),
            if (onDeviceSettings != null)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('Library & storage'),
                subtitle: const Text(
                  'Storage access, scanning and the device index.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: onDeviceSettings,
              ),
            const Divider(),
            _heading(context, 'Privacy and data'),
            SwitchListTile(
              title: const Text('Remember reading history'),
              subtitle: const Text(
                'Recently opened in Documents. Separate from PORTA Recent.',
              ),
              value: store.rememberHistory,
              onChanged: (value) =>
                  _run(context, () => store.setRememberHistory(value)),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Clear reading history'),
              subtitle: Text(
                '${store.history.length} documents in Recently opened.',
              ),
              onTap: () => _confirm(
                context,
                'Clear reading history?',
                'Recently opened is cleared. Saved positions and bookmarks stay.',
                store.clearHistory,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bookmark_remove_outlined),
              title: const Text('Clear saved positions'),
              subtitle: Text(
                '${store.positionCount} saved. Continue reading is emptied.',
              ),
              onTap: () => _confirm(
                context,
                'Clear saved positions?',
                'Documents will open at the beginning.',
                store.clearPositions,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bookmarks_outlined),
              title: const Text('Clear bookmarks'),
              subtitle: Text('${store.bookmarkCount} bookmarks.'),
              onTap: () => _confirm(
                context,
                'Clear all bookmarks?',
                'Every bookmark in every document is removed. This cannot be undone.',
                store.clearBookmarks,
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Text(
                'Clearing data here never deletes documents, Favorites, collections or PORTA Recent. Documents are read offline and nothing is uploaded.',
              ),
            ),
            const Divider(),
            _heading(context, 'What PORTA can show'),
            for (final family in DocumentFamily.values)
              ExpansionTile(
                leading: Icon(family.icon),
                title: Text(family.label),
                children: [
                  for (final MapEntry(key: extension, value: format)
                      in documentFormats.entries)
                    if (format.family == family)
                      ListTile(
                        dense: true,
                        title: Text('.$extension · ${format.label}'),
                        subtitle: Text(format.tier.label),
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on Exception {
      if (context.mounted) {
        showMessage(context, 'The setting could not be saved.');
      }
    }
  }

  Future<void> _chooseResume(BuildContext context, DocumentStore store) async {
    final chosen = await showDialog<ResumeMode>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('When a document has a saved position'),
        children: [
          for (final mode in ResumeMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, mode),
              child: Row(
                children: [
                  Icon(
                    mode == store.resume
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(mode.label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen != null && context.mounted) {
      await _run(context, () => store.setResume(chosen));
    }
  }

  Future<void> _confirm(
    BuildContext context,
    String title,
    String message,
    Future<void> Function() action,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _run(context, action);
      if (context.mounted) showMessage(context, 'Cleared.');
    }
  }
}
