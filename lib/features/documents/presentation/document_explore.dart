import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/back_steps.dart';
import '../../../shared/brisk_library.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/grid_toggle.dart';
import '../../media/folder_tree.dart';
import '../document_services.dart';
import '../domain/document_format.dart';
import '../domain/document_item.dart';
import 'document_list_view.dart';

/// Explore in Documents works the way it does in Audio: All documents, then
/// each storage and the documents kept only in PORTA, and a search field that
/// stays with the folder being looked at.

/// What [DocumentServices.exploreFolder] holds while every document is listed.
const allDocumentsKey = 'all:documents';

/// The documents whose name, folder or type contains every word of [query].
List<DocumentItem> searchDocuments(
  List<DocumentItem> items,
  String query, [
  DocumentFamily? family,
]) {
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

String _count(int count, String singular) =>
    '$count ${count == 1 ? singular : '${singular}s'}';

/// All documents, storage volumes, then folders that contain documents or lead
/// to them.
class DocumentExploreView extends StatefulWidget {
  const DocumentExploreView({super.key, required this.onOpen});

  final ValueChanged<DocumentItem> onOpen;

  @override
  State<DocumentExploreView> createState() => _DocumentExploreViewState();
}

class _DocumentExploreViewState extends State<DocumentExploreView> {
  String _query = '';
  bool _searchEverywhere = false;
  bool get _grid => DocumentScope.of(context).store.folderGrid;
  String? _lastPath;

  void _go(String? path) {
    final services = DocumentScope.of(context);
    services.exploreFolder = path;
    services.workspaceChanges.value++;
  }

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final library = services.loadedLibrary!;
    final roots = library.folders;
    var path = services.exploreFolder;
    List<MediaFolder<DocumentItem>>? chain;
    if (path != null && path != allDocumentsKey) {
      for (final root in roots) {
        chain = root.find(path);
        if (chain != null) break;
      }
      // The folder is gone (for example, a removed SD card): show the start.
      if (chain == null) path = services.exploreFolder = null;
    }
    // A search belongs to the place it was typed in.
    if (path != _lastPath) {
      _lastPath = path;
      _query = '';
      _searchEverywhere = false;
    }
    if (path == null) return _home(roots);
    final parent = chain != null && chain.length > 1
        ? chain[chain.length - 2].path
        : null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !backStepFirst(context)) _go(parent);
      },
      child: chain == null ? _all() : _folder(chain),
    );
  }

  Widget _home(List<MediaFolder<DocumentItem>> roots) {
    final library = DocumentScope.of(context).loadedLibrary!;
    final saved = [
      for (final item in library.items)
        if (item.folder == null) item,
    ].length;
    return ListView(
      key: const PageStorageKey('explore-home'),
      padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
      children: [
        const BriskExploreHeading(title: 'documents'),
        ListTile(
          leading: const Icon(Icons.library_books_outlined),
          title: const Text('All documents'),
          subtitle: Text(_count(library.items.length, 'file')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _go(allDocumentsKey),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Text(
            'Storage',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (roots.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              library.loading
                  ? 'Loading folders…'
                  : 'No document folders found yet.',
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
              '${_count(root.totalItems, 'document')} · ${root.path}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _go(root.path),
          ),
        if (saved > 0)
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: const Text('Saved in PORTA'),
            subtitle: Text(
              '${_count(saved, 'file')} opened or saved without a folder',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _SavedDocuments(onOpen: widget.onOpen),
              ),
            ),
          ),
      ],
    );
  }

  Widget _all() {
    final library = DocumentScope.of(context).loadedLibrary!;
    final searching = _query.trim().isNotEmpty;
    return DocumentListView(
      key: const PageStorageKey('explore:$allDocumentsKey'),
      items: searching ? searchDocuments(library.items, _query) : library.items,
      onOpen: widget.onOpen,
      sortKey: 'explore',
      emptyMessage: searching
          ? 'No documents match your search.'
          : 'No documents found yet.',
      above: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _breadcrumbs(const [], label: 'All documents'),
              _searchField('Search all documents'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _folder(List<MediaFolder<DocumentItem>> chain) {
    final library = DocumentScope.of(context).loadedLibrary!;
    final folder = chain.last;
    final searching = _query.trim().isNotEmpty;
    final colors = Theme.of(context).colorScheme;
    final quiet = TextStyle(color: colors.onSurfaceVariant);
    return DocumentListView(
      key: PageStorageKey('explore:${folder.path}'),
      items: searching
          ? searchDocuments(
              _searchEverywhere ? library.items : folder.descendants.toList(),
              _query,
            )
          : folder.items,
      onOpen: widget.onOpen,
      sortKey: 'explore',
      emptyMessage: searching
          ? 'No documents match your search.'
          : 'No documents directly in this folder.',
      above: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _breadcrumbs(chain),
              _searchField('Search in ${folder.name}'),
              if (searching)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        _searchEverywhere
                            ? 'Searching all documents.'
                            : 'Searching this folder and its subfolders.',
                        style: quiet,
                      ),
                      FilterChip(
                        label: const Text('All documents'),
                        selected: _searchEverywhere,
                        onSelected: (value) =>
                            setState(() => _searchEverywhere = value),
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            if (folder.folders.isNotEmpty)
                              _count(folder.folders.length, 'folder'),
                            _count(folder.items.length, 'document'),
                          ].join(' · '),
                          style: quiet,
                        ),
                      ),
                      if (folder.folders.isNotEmpty)
                        GridToggle(
                          folders: true,
                          grid: _grid,
                          onChanged: (next) => unawaited(
                            DocumentScope.of(context).store.setFolderGrid(next),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (!searching)
          if (_grid)
            SliverToBoxAdapter(child: _folderGrid(folder.folders))
          else
            SliverList.list(
              children: [
                for (final child in folder.folders)
                  ListTile(
                    leading: Icon(Icons.folder, color: colors.primary),
                    title: Text(child.name),
                    subtitle: Text(_count(child.totalItems, 'document')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _go(child.path),
                  ),
              ],
            ),
      ],
    );
  }

  Widget _folderGrid(List<MediaFolder<DocumentItem>> folders) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final child in folders)
            SizedBox(
              width: 150,
              child: Card(
                margin: EdgeInsets.zero,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _go(child.path),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.folder, color: colors.primary, size: 36),
                        const SizedBox(height: 8),
                        Text(
                          child.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          _count(child.totalItems, 'file'),
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _searchField(String hint) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: TextField(
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: hint,
      ),
      onChanged: (value) => setState(() => _query = value),
    ),
  );

  Widget _breadcrumbs(List<MediaFolder<DocumentItem>> chain, {String? label}) {
    final colors = Theme.of(context).colorScheme;
    final crumbs = <(String, String?)>[
      ('Explore', null),
      for (final folder in chain) (folder.name, folder.path),
      if (label != null) (label, allDocumentsKey),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          for (final (index, (name, path)) in crumbs.indexed) ...[
            if (index > 0)
              Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            TextButton(
              onPressed: index == crumbs.length - 1 ? null : () => _go(path),
              child: Text(name),
            ),
          ],
        ],
      ),
    );
  }
}

/// Documents opened or saved in PORTA that have no folder to browse to.
class _SavedDocuments extends StatelessWidget {
  const _SavedDocuments({required this.onOpen});

  final ValueChanged<DocumentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final library = services.loadedLibrary!;
    return Scaffold(
      appBar: AppBar(title: const Text('Saved in PORTA')),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          library,
          library.library,
          services.store,
        ]),
        builder: (context, _) => DocumentListView(
          items: [
            for (final item in library.items)
              if (item.folder == null) item,
          ],
          onOpen: onOpen,
          sortKey: 'explore',
          emptyMessage: 'Nothing is saved without a folder.',
        ),
      ),
    );
  }
}
