import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/brisk_library.dart';
import '../../../shared/dock_insets.dart';
import '../data/document_store.dart';
import '../document_services.dart';
import '../domain/document_item.dart';

/// Ways to order a document list. Missing values always sort last, and ties
/// fall back to the name and then the file reference, so the order is stable.
enum DocumentSort {
  name('Name'),
  modified('Date modified'),
  added('Date added'),
  lastRead('Last read'),
  size('Size'),
  type('Type');

  const DocumentSort(this.label);
  final String label;

  bool get descendingByDefault => this != name && this != type;
}

int _compareText(String a, String b) =>
    a.toLowerCase().compareTo(b.toLowerCase());

/// Sorts [items] by [sort]. Unknown values are placed last in either
/// direction rather than being treated as zero.
List<DocumentItem> sortDocuments(
  List<DocumentItem> items,
  DocumentSort sort, {
  required bool descending,
  required DocumentStore store,
}) {
  Comparable<Object>? key(DocumentItem item) => switch (sort) {
    DocumentSort.name => item.name.toLowerCase(),
    DocumentSort.modified => item.modified?.millisecondsSinceEpoch,
    DocumentSort.added =>
      store.firstSeen(item.reference)?.millisecondsSinceEpoch,
    DocumentSort.lastRead => _lastRead(store, item.reference),
    DocumentSort.size => item.details.byteLength,
    DocumentSort.type => (item.extension ?? '~'),
  } as Comparable<Object>?;

  final keyed = [for (final item in items) (item, key(item))];
  keyed.sort((a, b) {
    final (itemA, keyA) = a;
    final (itemB, keyB) = b;
    if (keyA == null && keyB != null) return 1;
    if (keyB == null && keyA != null) return -1;
    if (keyA != null && keyB != null) {
      final order = keyA.compareTo(keyB);
      if (order != 0) return descending ? -order : order;
    }
    final byName = _compareText(itemA.name, itemB.name);
    if (byName != 0) return byName;
    return itemA.reference.toString().compareTo(itemB.reference.toString());
  });
  return [for (final (item, _) in keyed) item];
}

int? _lastRead(DocumentStore store, Uri reference) {
  final position = store.position(reference)?.updated;
  final opened = store.history
      .where((entry) => entry.reference == reference)
      .firstOrNull
      ?.opened;
  final latest = switch ((position, opened)) {
    (final a?, final b?) => a.isAfter(b) ? a : b,
    (final a?, null) => a,
    (null, final b?) => b,
    _ => null,
  };
  return latest?.millisecondsSinceEpoch;
}

String sizeLabel(int? bytes) {
  if (bytes == null || bytes < 0) return '';
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value >= 10 ? value.round() : value.toStringAsFixed(1)} ${units[unit]}';
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String dateLabel(DateTime date) =>
    '${date.day} ${_months[date.month - 1]} ${date.year}';

/// A scrollable, sortable list of documents with selection. The sort and
/// action row floats: it scrolls away going down and returns on the first
/// reverse scroll. In selection mode a pinned bar replaces it.
class DocumentListView extends StatefulWidget {
  const DocumentListView({
    super.key,
    required this.items,
    required this.onOpen,
    this.sortKey,
    this.initialSort = DocumentSort.name,
    this.header,
    this.emptyMessage = 'No documents here yet.',
    this.emptyAction,
    this.detailOf,
    this.extraActions,
    this.before = const [],
  });

  final List<DocumentItem> items;
  final ValueChanged<DocumentItem> onOpen;

  /// Where this list's sort is saved. Null keeps the given order.
  final String? sortKey;
  final DocumentSort initialSort;
  final Widget? header;
  final String emptyMessage;
  final Widget? emptyAction;

  /// An extra line under a row, such as when it was opened.
  final String? Function(DocumentItem item)? detailOf;

  /// Context-specific actions for the overflow menu, such as Remove from
  /// Recently opened.
  final List<DocumentAction> Function(DocumentItem item)? extraActions;

  /// Slivers shown above the documents, such as folders in Explore.
  final List<Widget> before;

  @override
  State<DocumentListView> createState() => _DocumentListViewState();
}

class DocumentAction {
  const DocumentAction(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final Future<void> Function() run;
}

class _DocumentListViewState extends State<DocumentListView> {
  final _selected = <Uri>{};
  bool _selecting = false;

  (DocumentSort, bool) _sort(DocumentStore store) {
    final key = widget.sortKey;
    final saved = key == null ? null : store.sortFor(key);
    final sort = DocumentSort.values.asNameMap()[saved?.$1];
    if (sort == null) {
      return (
        widget.initialSort,
        widget.initialSort.descendingByDefault &&
            widget.initialSort != DocumentSort.name,
      );
    }
    return (sort, saved!.$2);
  }

  @override
  void didUpdateWidget(covariant DocumentListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the selection for documents that are still listed.
    final present = {for (final item in widget.items) item.reference};
    _selected.retainWhere(present.contains);
    if (_selected.isEmpty) _selecting = false;
  }

  void _toggle(DocumentItem item) => setState(() {
    if (!_selected.remove(item.reference)) _selected.add(item.reference);
    if (_selected.isEmpty) _selecting = false;
  });

  void _cancelSelection() => setState(() {
    _selected.clear();
    _selecting = false;
  });

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final store = services.store;
    final library = services.loadedLibrary?.library;
    return ListenableBuilder(
      listenable: Listenable.merge([store, ?library]),
      builder: (context, _) {
        final (sort, descending) = _sort(store);
        final items = widget.sortKey == null
            ? widget.items
            : sortDocuments(
                widget.items,
                sort,
                descending: descending,
                store: store,
              );
        return PopScope(
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _cancelSelection();
          },
          child: CustomScrollView(
            slivers: [
              if (_selecting)
                PinnedHeaderSliver(child: _selectionBar(context, items))
              else
                SliverFloatingHeader(
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ?widget.header,
                        _actions(context, items.length, sort, descending),
                      ],
                    ),
                  ),
                ),
              ...widget.before,
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.emptyMessage,
                            textAlign: TextAlign.center,
                          ),
                          if (widget.emptyAction case final action?) ...[
                            const SizedBox(height: 12),
                            action,
                          ],
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return DocumentTile(
                      item: item,
                      detail: widget.detailOf?.call(item),
                      selecting: _selecting,
                      selected: _selected.contains(item.reference),
                      onTap: () =>
                          _selecting ? _toggle(item) : widget.onOpen(item),
                      onLongPress: () => setState(() {
                        _selecting = true;
                        _selected.add(item.reference);
                      }),
                      onMore: () => showDocumentActions(
                        context,
                        item,
                        onOpen: widget.onOpen,
                        extra: widget.extraActions?.call(item) ?? const [],
                      ),
                    );
                  },
                ),
              SliverToBoxAdapter(
                child: SizedBox(height: 24 + bottomOverlayClearance(context)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _actions(
    BuildContext context,
    int count,
    DocumentSort sort,
    bool descending,
  ) => BriskLibraryListControls(
    title: count == 1 ? '1 document' : '$count documents',
    actions: [
      if (widget.sortKey != null)
        TextButton.icon(
          onPressed: () => _chooseSort(context, sort, descending),
          icon: Icon(
            descending ? Icons.arrow_downward : Icons.arrow_upward,
            size: 18,
          ),
          label: Text(sort.label),
        ),
      if (count > 0)
        IconButton(
          tooltip: 'Select documents',
          visualDensity: VisualDensity.compact,
          onPressed: () => setState(() => _selecting = true),
          icon: const Icon(Icons.checklist),
        ),
    ],
  );

  Future<void> _chooseSort(
    BuildContext context,
    DocumentSort current,
    bool descending,
  ) async {
    final store = DocumentScope.of(context).store;
    final key = widget.sortKey!;
    final chosen = await showModalBottomSheet<(DocumentSort, bool)>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Sort by')),
            for (final sort in DocumentSort.values)
              ListTile(
                leading: Icon(
                  sort == current
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                ),
                title: Text(sort.label),
                trailing: sort == current
                    ? Text(descending ? 'Descending' : 'Ascending')
                    : null,
                onTap: () => Navigator.pop(
                  context,
                  sort == current
                      ? (sort, !descending)
                      : (sort, sort.descendingByDefault),
                ),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                'Tap the current choice to reverse it. Documents without a value are listed last.',
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !context.mounted) return;
    try {
      await store.setSort(key, chosen.$1.name, chosen.$2);
    } on Exception {
      if (context.mounted) {
        showDocumentMessage(context, 'The sort order could not be saved.');
      }
    }
  }

  Widget _selectionBar(BuildContext context, List<DocumentItem> items) {
    final library = DocumentScope.of(context).loadedLibrary?.library;
    final selected = [
      for (final item in items)
        if (_selected.contains(item.reference)) item,
    ];
    final all = selected.length == items.length;
    final allFavorited =
        library != null &&
        selected.isNotEmpty &&
        selected.every((item) => library.isFavorite(item.file));
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              onPressed: _cancelSelection,
              icon: const Icon(Icons.close),
            ),
            Expanded(
              child: Text(
                '${selected.length} selected',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                if (all) {
                  _selected.clear();
                } else {
                  _selected.addAll(items.map((item) => item.reference));
                }
              }),
              child: Text(all ? 'Deselect all' : 'Select all ${items.length}'),
            ),
            if (library != null)
              IconButton(
                tooltip: allFavorited
                    ? 'Remove from Favorites'
                    : 'Add to Favorites',
                onPressed: selected.isEmpty
                    ? null
                    : () async {
                        final include = !allFavorited;
                        try {
                          await library.setMembership(
                            [for (final item in selected) item.file],
                            include: include,
                          );
                          if (context.mounted) {
                            showDocumentMessage(
                              context,
                              include
                                  ? 'Added to Favorites.'
                                  : 'Removed from Favorites.',
                            );
                          }
                        } on Object {
                          if (context.mounted) {
                            showDocumentMessage(
                              context,
                              'Favorites could not be updated. Favorites hold up to 100 files.',
                            );
                          }
                        }
                        _cancelSelection();
                      },
                icon: Icon(
                  allFavorited ? Icons.star : Icons.star_outline,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DocumentTile extends StatelessWidget {
  const DocumentTile({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.detail,
    this.selecting = false,
    this.selected = false,
  });

  final DocumentItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final String? detail;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final library = services.loadedLibrary?.library;
    final format = item.format;
    final colors = Theme.of(context).colorScheme;
    final position = services.store.position(item.reference);
    final favorite = library?.isFavorite(item.file) ?? false;
    final parts = [
      format == null
          ? (item.extension?.toUpperCase() ?? 'File')
          : (item.extension?.toUpperCase() ?? format.label),
      if (sizeLabel(item.details.byteLength) case final size
          when size.isNotEmpty)
        size,
      if (item.modified case final modified?) dateLabel(modified),
    ];
    final secondLine = [
      if (format != null && !format.tier.opens) 'Not supported yet',
      if (position != null && position.meaningful) position.label,
      ?detail,
    ];
    return ListTile(
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      leading: selecting
          ? Checkbox(value: selected, onChanged: (_) => onTap())
          : Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(item.family.icon, color: colors.onSurfaceVariant),
            ),
      title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          parts.join(' · '),
          if (secondLine.isNotEmpty) secondLine.join(' · '),
        ].join('\n'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: selecting
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (favorite)
                  Semantics(
                    label: 'Favorite',
                    child: Icon(Icons.star, size: 18, color: colors.primary),
                  ),
                if (onMore != null)
                  IconButton(
                    tooltip: 'More options for ${item.name}',
                    onPressed: onMore,
                    icon: const Icon(Icons.more_vert),
                  ),
              ],
            ),
    );
  }
}

void showDocumentMessage(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// The overflow menu shared by every document list.
Future<void> showDocumentActions(
  BuildContext context,
  DocumentItem item, {
  required ValueChanged<DocumentItem> onOpen,
  List<DocumentAction> extra = const [],
}) async {
  final services = DocumentScope.of(context);
  final store = services.store;
  final library = services.loadedLibrary?.library;
  final position = store.position(item.reference);
  final canOpen = item.format?.tier.opens ?? false;
  final chosen = await showModalBottomSheet<Future<void> Function()>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(item.family.icon),
              title: Text(item.name, maxLines: 2),
              subtitle: Text(item.format?.label ?? 'Document'),
            ),
            const Divider(height: 1),
            if (canOpen && position != null && position.meaningful) ...[
              ListTile(
                leading: const Icon(Icons.play_arrow_outlined),
                title: Text('Resume at ${position.label}'),
                onTap: () => Navigator.pop(sheet, () async => onOpen(item)),
              ),
              ListTile(
                leading: const Icon(Icons.restart_alt),
                title: const Text('Start over'),
                subtitle: const Text('Clears the saved position.'),
                onTap: () => Navigator.pop(sheet, () async {
                  await store.clearPosition(item.reference);
                  onOpen(item);
                }),
              ),
            ] else
              ListTile(
                leading: const Icon(Icons.open_in_new),
                title: const Text('Open'),
                subtitle: canOpen
                    ? null
                    : const Text('PORTA will explain what it can show.'),
                onTap: () => Navigator.pop(sheet, () async => onOpen(item)),
              ),
            if (library != null)
              ListTile(
                leading: Icon(
                  library.isFavorite(item.file)
                      ? Icons.star
                      : Icons.star_outline,
                ),
                title: Text(
                  library.isFavorite(item.file)
                      ? 'Remove from Favorites'
                      : 'Add to Favorites',
                ),
                onTap: () => Navigator.pop(
                  sheet,
                  () => library.toggleFavorite(item.file),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Document information'),
              onTap: () => Navigator.pop(sheet, () async {
                if (context.mounted) await showDocumentInfo(context, item);
              }),
            ),
            if (item.folder case final folder?)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('Locate in storage'),
                subtitle: Text(
                  folder,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(sheet, () async {
                  services.locate(folder);
                  if (context.mounted) {
                    Navigator.of(context).popUntil(
                      (route) =>
                          route.settings.name == documentsWorkspaceRoute ||
                          route.isFirst,
                    );
                  }
                }),
              ),
            if (position != null && position.meaningful)
              ListTile(
                leading: const Icon(Icons.bookmark_remove_outlined),
                title: const Text('Remove from Continue reading'),
                subtitle: const Text('The file is not changed.'),
                onTap: () => Navigator.pop(
                  sheet,
                  () => store.clearPosition(item.reference),
                ),
              ),
            for (final action in extra)
              ListTile(
                leading: Icon(action.icon),
                title: Text(action.label),
                onTap: () => Navigator.pop(sheet, action.run),
              ),
          ],
        ),
      ),
    ),
  );
  if (chosen == null) return;
  try {
    await chosen();
  } on Object {
    if (context.mounted) {
      showDocumentMessage(context, 'That change could not be saved.');
    }
  }
}

const documentsWorkspaceRoute = '/documents';

/// General, document and rendering details. Only known values are shown;
/// nothing is read from inside the document here.
Future<void> showDocumentInfo(BuildContext context, DocumentItem item) {
  final services = DocumentScope.of(context);
  final format = item.format;
  final added = services.store.firstSeen(item.reference);
  final position = services.store.position(item.reference);
  final rows = <(String, String)>[
    ('Name', item.name),
    ('Format', format?.label ?? (item.extension?.toUpperCase() ?? 'Unknown')),
    ('Size', sizeLabel(item.details.byteLength).ifEmpty('Unknown')),
    if (item.folder case final folder?) ('Folder', folder),
    if (item.volume case final volume?) ('Storage', volume),
    ('Modified', item.modified == null ? 'Unknown' : dateLabel(item.modified!)),
    if (added != null) ('Found by PORTA', dateLabel(added)),
    if (position != null && position.meaningful)
      ('Saved position', position.label),
    ('Viewer', format?.viewer ?? 'None'),
    ('Support', format?.tier.label ?? 'Not a recognized document'),
  ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.95,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text(
            'Document information',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 120,
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Expanded(child: SelectableText(value)),
                ],
              ),
            ),
          if (format != null && format.limits.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Known limitations',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            for (final limit in format.limits)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('• $limit'),
              ),
          ],
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(
                ClipboardData(
                  text: [for (final (label, value) in rows) '$label: $value']
                      .join('\n'),
                ),
              );
              Navigator.pop(sheet);
              showDocumentMessage(context, 'Information copied.');
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copy information'),
          ),
        ],
      ),
    ),
  );
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
