import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../preview/preview_key.dart';
import '../preview/file_preview.dart';
import '../../shared/name_search.dart';
import '../../shared/back_steps.dart';
import '../../shared/grid_toggle.dart';
import '../../shared/list_notice.dart';
import '../../shared/messages.dart';
import '../../shared/selection_bar.dart';
import '../../shared/sort_sheet.dart';
import '../files/file_details.dart';
import 'browse_preferences.dart';
import 'local_library.dart';

enum LibraryCategory {
  images('Images', Icons.image_outlined),
  videos('Videos', Icons.play_circle_outline),
  audio('Audio', Icons.music_note_outlined),
  documents('Documents', Icons.description_outlined);

  const LibraryCategory(this.label, this.icon);
  final String label;
  final IconData icon;

  static LibraryCategory of(LibraryFile file) =>
      switch (file.details.category) {
        FileCategory.images => images,
        FileCategory.videos => videos,
        FileCategory.audio => audio,
        _ => documents,
      };
}

/// The orders for Recent, Favorites and collections. The first keeps the order
/// the list came in, such as last opened first.
enum _ListSort implements SortChoice {
  original('Default order', SortWords.position),
  name('Name', SortWords.text),
  size('Size', SortWords.size),
  type('File type', SortWords.text);

  const _ListSort(this.label, this.words);

  @override
  final String label;
  @override
  final SortWords words;
}

class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.files,
    required this.onOpen,
    required this.onMenu,
    required this.emptyMessage,
    this.filter = true,
    this.search = true,
    this.openPicker,
    this.query = '',
    this.onBatch,
    this.list = 'files',
  });

  final List<LibraryFile> files;
  final ValueChanged<LibraryFile> onOpen;
  final ValueChanged<LibraryFile> onMenu;
  final String emptyMessage;
  final bool filter;
  final bool search;
  final VoidCallback? openPicker;
  final String query;
  final Future<bool> Function(List<LibraryFile>)? onBatch;

  /// Which list this is, so that each keeps its own sort.
  final String list;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  late String _query = widget.query;

  /// What is listed now, in order, for the preview to move through.
  List<LibraryFile> _listed = const [];
  LibraryCategory? _category;

  /// One choice for all these lists, kept across restarts.
  bool get _grid => BrowsePreferences.shared.listGrid;

  Future<void> _remember(String sort, bool descending) async {
    try {
      await BrowsePreferences.shared.setOrder(widget.list, sort, descending);
    } on Exception {
      if (mounted) showMessage(context, 'The sort order could not be saved.');
    }
  }

  Future<void> _setGrid(bool grid) async {
    try {
      final saved = BrowsePreferences.shared.update(listGrid: grid);
      setState(() {});
      await saved;
    } on Exception {
      if (mounted) showMessage(context, 'Couldn’t save the layout.');
    }
  }

  late _ListSort _sort =
      _ListSort.values.asNameMap()[BrowsePreferences.shared
          .orderFor(widget.list)
          ?.$1] ??
      _ListSort.original;
  late bool _descending =
      BrowsePreferences.shared.orderFor(widget.list)?.$2 ?? false;
  final _selected = <Uri, LibraryFile>{};
  bool _updating = false;

  /// Set by the Select button, before anything is chosen.
  bool _picking = false;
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

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final filtered = widget.files
        .where(
          (file) =>
              matchesWords(query, [file.details.name]) &&
              (_category == null || LibraryCategory.of(file) == _category),
        )
        .toList();
    int byName(LibraryFile a, LibraryFile b) =>
        a.details.name.toLowerCase().compareTo(b.details.name.toLowerCase());
    if (_sort != _ListSort.original) {
      filtered.sort((a, b) {
        final order = switch (_sort) {
          _ListSort.size => compareKnown<num>(
            a.details.byteLength,
            b.details.byteLength,
            descending: _descending,
          ),
          _ListSort.type => compareKnown(
            a.details.extension,
            b.details.extension,
            descending: _descending,
          ),
          _ => _descending ? byName(b, a) : byName(a, b),
        };
        return order != 0 ? order : byName(a, b);
      });
    }
    final shown = _sort == _ListSort.original && _descending
        ? filtered.reversed.toList()
        : filtered;
    _listed = shown;
    final all = filtered.every((file) => _selected.containsKey(file.reference));
    return BackHold(
      active: _choosing,
      child: PopScope(
        canPop: !_choosing,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _choosing && !_updating) _endChoosing();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_choosing)
              SelectionBar(
                count: _selected.length,
                allSelected: all && filtered.isNotEmpty,
                onCancel: _updating ? null : _endChoosing,
                onToggleAll: _updating
                    ? null
                    : () => setState(() {
                        for (final file in filtered) {
                          all
                              ? _selected.remove(file.reference)
                              : _selected[file.reference] = file;
                        }
                      }),
                onActions: _updating || _selected.isEmpty ? null : _apply,
              ),
            if (widget.search)
              TextFormField(
                initialValue: widget.query,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: 'Search these files',
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            if (widget.filter)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: _category == null,
                      onSelected: (_) => setState(() => _category = null),
                    ),
                    for (final category in LibraryCategory.values)
                      ChoiceChip(
                        label: Text(category.label),
                        selected: _category == category,
                        onSelected: (_) => setState(() => _category = category),
                      ),
                  ],
                ),
              ),
            if (filtered.isNotEmpty)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SortButton(
                    options: _ListSort.values,
                    sort: _sort,
                    descending: _descending,
                    changed: _sort != _ListSort.original || _descending,
                    onChanged: (sort, descending) {
                      setState(() {
                        _sort = sort;
                        _descending = descending;
                      });
                      unawaited(_remember(sort.name, descending));
                    },
                  ),
                  ListenableBuilder(
                    listenable: BrowsePreferences.shared,
                    builder: (context, _) => GridToggle(
                      grid: _grid,
                      onChanged: (next) => unawaited(_setGrid(next)),
                    ),
                  ),
                  if (widget.onBatch != null)
                    IconButton(
                      tooltip: 'Select files',
                      icon: const Icon(Icons.checklist),
                      onPressed: _choosing
                          ? null
                          : () => setState(() => _picking = true),
                    ),
                ],
              ),
            if (filtered.isEmpty)
              ListNotice(
                query.isNotEmpty || _category != null
                    ? 'No matching files.'
                    : widget.emptyMessage,
                actions: [
                  if (widget.openPicker != null)
                    TextButton(
                      onPressed: widget.openPicker,
                      child: const Text('Choose a file'),
                    ),
                ],
              )
            else if (_grid)
              LayoutBuilder(
                builder: (context, bounds) {
                  final count = (bounds.maxWidth / 190).floor().clamp(1, 5);
                  final width = (bounds.maxWidth - (count - 1) * 8) / count;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final file in shown)
                        SizedBox(width: width, child: fileRow(file)),
                    ],
                  );
                },
              )
            else
              for (final file in shown) fileRow(file),
          ],
        ),
      ),
    );
  }

  void _preview(LibraryFile file) => previewFiles(
    context,
    files: _listed.contains(file) ? _listed : [file],
    index: _listed.contains(file) ? _listed.indexOf(file) : 0,
    open: widget.onOpen,
    select: widget.onBatch == null ? null : _toggle,
    menu: widget.onMenu,
  );

  Widget fileRow(LibraryFile file) => LibraryRow(
    file: file,
    onOpen: _choosing ? () => _toggle(file) : () => widget.onOpen(file),
    onMenu: () => widget.onMenu(file),
    onSelect: widget.onBatch == null ? null : () => _toggle(file),
    // Holding looks inside; while selecting it picks, as before.
    onHold: () => _choosing ? _toggle(file) : _preview(file),
    choosing: _choosing,
    selected: _selected.containsKey(file.reference),
  );
}

class LibraryRow extends StatelessWidget {
  const LibraryRow({
    super.key,
    required this.file,
    required this.onOpen,
    required this.onMenu,
    this.onSelect,
    this.onHold,
    this.selected = false,
    this.choosing = false,
    this.location,
  });
  final LibraryFile file;
  final VoidCallback onOpen;
  final VoidCallback onMenu;
  final VoidCallback? onSelect;
  final VoidCallback? onHold;
  final bool selected;

  /// Whether files are being chosen: only then does the row have a box.
  final bool choosing;
  final String? location;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PreviewKey(
      onPreview: onHold,
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 10, right: 2),
        selected: selected,
        leading: onSelect == null || !choosing
            ? Icon(LibraryCategory.of(file).icon, color: colors.primary)
            : IconButton(
                tooltip:
                    '${selected ? 'Deselect' : 'Select'} ${file.details.name}',
                onPressed: onSelect,
                icon: Icon(
                  selected ? Icons.check_box : Icons.check_box_outline_blank,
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
            if (file.details.byteLength != null) file.details.sizeLabel,
            if (location?.isNotEmpty == true) location,
          ].nonNulls.join(' · '),
        ),
        trailing: IconButton(
          tooltip: 'More options for ${file.details.name}',
          onPressed: onMenu,
          icon: const Icon(Icons.more_vert),
        ),
        onTap: onOpen,
        onLongPress: onHold ?? onSelect,
      ),
    );
  }
}
