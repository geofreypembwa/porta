import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/library_floating_header.dart';
import '../../../shared/scroll_peek.dart';
import '../../device_library/device_library.dart' show StorageVolumeKind;
import '../../media/folder_tree.dart';
import '../document_services.dart';
import '../domain/document_item.dart';
import 'document_list_view.dart';

/// Folders in Documents work the way they do in Audio: the Folders tab lists
/// every folder that directly holds documents, storage by storage, and
/// choosing one opens it with the other folders a swipe away.

String _count(int count, String singular) =>
    '$count ${count == 1 ? singular : '${singular}s'}';

/// The key of the page for documents kept only in PORTA.
const savedDocumentsKey = 'saved-in-porta';

/// One folder in the folder pager.
class DocumentFolderPage {
  const DocumentFolderPage({
    required this.key,
    required this.label,
    required this.where,
    required this.items,
    this.kind,
    this.path,
  });

  /// Stays the same while the folder does, so a page keeps its place.
  final String key;
  final String label;

  /// "Internal storage · Documents/Reports".
  final String where;
  final List<DocumentItem> items;
  final StorageVolumeKind? kind;

  /// The folder's path, or null for documents kept only in PORTA.
  final String? path;
}

/// Every folder, storage by storage, in the order the Folders tab shows them,
/// then the documents kept only in PORTA.
List<DocumentFolderPage> buildDocumentFolderPages(
  List<StorageFolderSection<DocumentItem>> sections,
  Iterable<DocumentItem> allItems,
) {
  final named = <String, int>{};
  for (final section in sections) {
    for (final folder in section.folders) {
      named.update(folder.name, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final pages = <DocumentFolderPage>[
    for (final section in sections)
      for (final folder in section.folders)
        DocumentFolderPage(
          key: folder.path,
          // Two folders with one name say which storage each is on.
          label: named[folder.name]! > 1
              ? '${folder.name} (${section.label})'
              : folder.name,
          where: '${section.label} · ${folder.relativePath}',
          items: folder.items,
          kind: sections.length > 1 ? section.kind : null,
          path: folder.path,
        ),
  ];
  final saved = [
    for (final item in allItems)
      if (item.folder == null) item,
  ];
  if (saved.isNotEmpty) {
    pages.add(
      DocumentFolderPage(
        key: savedDocumentsKey,
        label: 'Saved in PORTA',
        where: 'Saved in PORTA',
        items: saved,
      ),
    );
  }
  return pages;
}

/// The Folders tab of the library.
class DocumentFoldersTab extends StatelessWidget {
  const DocumentFoldersTab({super.key, required this.onOpen});

  final ValueChanged<DocumentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final library = DocumentScope.of(context).loadedLibrary!;
    final sections = library.storageFolders;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final saved = [
      for (final item in library.items)
        if (item.folder == null) item,
    ];
    final inset = LibraryHeaderScope.maybeOf(context)?.height ?? 0;
    if (sections.isEmpty && saved.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 24 + inset, 24, 24),
          child: Text(
            library.loaded
                ? 'No document folders found yet.'
                : 'Loading your document folders…',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    // Each folder is a card of its own with room around it, so they never
    // touch.
    const gap = EdgeInsets.symmetric(horizontal: 4, vertical: 4);
    return CustomScrollView(
      key: const PageStorageKey('document-folders'),
      slivers: [
        // Room for the Library's tabs and chips, which float over the list.
        const LibraryTabTop(),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            12,
            8,
            12,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.list(
            children: [
              for (final section in sections) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
                  child: Row(
                    children: [
                      Icon(
                        switch (section.kind) {
                          StorageVolumeKind.internal =>
                            Icons.phone_android_outlined,
                          StorageVolumeKind.sdCard => Icons.sd_card_outlined,
                          StorageVolumeKind.connected => Icons.usb_outlined,
                          null => Icons.folder_outlined,
                        },
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(section.label, style: text.titleMedium),
                      ),
                      Text(
                        _count(section.folders.length, 'folder'),
                        style: text.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                for (final folder in section.folders)
                  Card(
                    margin: gap,
                    child: ListTile(
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        folder.relativePath == folder.name
                            ? _count(folder.items.length, 'document')
                            : '${_count(folder.items.length, 'document')} · ${folder.relativePath}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => unawaited(
                        openDocumentFolder(context, folder.path, onOpen),
                      ),
                    ),
                  ),
              ],
              if (saved.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bookmark_outline,
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('Saved in PORTA', style: text.titleMedium),
                      ),
                    ],
                  ),
                ),
                Card(
                  margin: gap,
                  child: ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: const Text('Saved documents'),
                    subtitle: Text(_count(saved.length, 'document')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => unawaited(
                      openDocumentFolder(context, savedDocumentsKey, onOpen),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Opens the folder with [key] and lets the listener sweep to the others.
Future<void> openDocumentFolder(
  BuildContext context,
  String key,
  ValueChanged<DocumentItem> onOpen,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => DocumentFoldersScreen(initialKey: key, onOpen: onOpen),
  ),
);

/// A folder's documents, with the other folders in a strip above. Swiping the
/// list, or the strip, moves to the next folder, like the tabs of a file app.
class DocumentFoldersScreen extends StatefulWidget {
  const DocumentFoldersScreen({
    super.key,
    required this.initialKey,
    required this.onOpen,
  });

  final String initialKey;
  final ValueChanged<DocumentItem> onOpen;

  @override
  State<DocumentFoldersScreen> createState() => _DocumentFoldersScreenState();
}

class _DocumentFoldersScreenState extends State<DocumentFoldersScreen>
    with TickerProviderStateMixin {
  TabController? _controller;
  List<DocumentFolderPage> _pages = const [];

  /// Follows the library: a refresh can add or remove folders while this is
  /// open. The folder being looked at stays chosen while it exists.
  void _sync(List<DocumentFolderPage> pages) {
    final old = _controller;
    final keep = old == null || _pages.isEmpty
        ? widget.initialKey
        : _pages[old.index.clamp(0, _pages.length - 1)].key;
    final same =
        old != null &&
        [for (final page in pages) page.key].join('\n') ==
            [for (final page in _pages) page.key].join('\n');
    _pages = pages;
    if (same) return;
    old?.dispose();
    if (pages.isEmpty) {
      _controller = null;
      return;
    }
    final index = pages.indexWhere((page) => page.key == keep);
    _controller = TabController(
      length: pages.length,
      vsync: this,
      initialIndex: index < 0 ? 0 : index,
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final library = services.loadedLibrary!;
    return ListenableBuilder(
      listenable: Listenable.merge([library, library.library, services.store]),
      builder: (context, _) {
        _sync(buildDocumentFolderPages(library.storageFolders, library.items));
        final controller = _controller;
        final colors = Theme.of(context).colorScheme;
        if (controller == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Folders')),
            body: const ListNotice('No document folders found.'),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('Folders'),
            actions: [
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final page =
                      _pages[controller.index.clamp(0, _pages.length - 1)];
                  final path = page.path;
                  return IconButton(
                    tooltip: 'Show in Explore',
                    icon: const Icon(Icons.travel_explore_outlined),
                    onPressed: path == null
                        ? null
                        : () {
                            services.locate(path);
                            Navigator.of(context).pop();
                          },
                  );
                },
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(44),
              child: ScrollPeek(
                peekId: 'document-folders',
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TabBar(
                    controller: controller,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    dividerColor: colors.outlineVariant,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 16),
                    tabs: [
                      for (final page in _pages)
                        Tab(
                          height: 44,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (page.kind == StorageVolumeKind.sdCard ||
                                  page.kind == StorageVolumeKind.connected) ...[
                                Icon(
                                  page.kind == StorageVolumeKind.sdCard
                                      ? Icons.sd_card_outlined
                                      : Icons.usb_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(page.label),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          body: SafeArea(
            bottom: false,
            child: TabBarView(
              controller: controller,
              children: [
                for (final page in _pages)
                  DocumentListView(
                    key: ValueKey(page.key),
                    items: page.items,
                    onOpen: widget.onOpen,
                    sortKey: 'folder-detail',
                    emptyMessage: 'No documents remain in this folder.',
                    header: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text(
                        page.where,
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
