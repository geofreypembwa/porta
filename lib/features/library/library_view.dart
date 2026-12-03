import 'package:material_ui/material_ui.dart';

import '../files/file_details.dart';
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

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  late String _query = widget.query;
  LibraryCategory? _category;
  bool _grid = false;
  bool _alphabetical = false;
  final _selected = <Uri, LibraryFile>{};
  bool _updating = false;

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
        setState(_selected.clear);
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
              file.details.name.toLowerCase().contains(query) &&
              (_category == null || LibraryCategory.of(file) == _category),
        )
        .toList();
    if (_alphabetical) {
      filtered.sort(
        (a, b) => a.details.name.toLowerCase().compareTo(
          b.details.name.toLowerCase(),
        ),
      );
    }
    return PopScope(
      canPop: _selected.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selected.isNotEmpty && !_updating) {
          setState(_selected.clear);
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_selected.isNotEmpty)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${_selected.length} selected'),
                TextButton(
                  onPressed: _updating || filtered.isEmpty
                      ? null
                      : () => setState(() {
                          _selected
                            ..clear()
                            ..addEntries(
                              filtered.map(
                                (file) => MapEntry(file.reference, file),
                              ),
                            );
                        }),
                  child: const Text('Select all'),
                ),
                TextButton(
                  onPressed: _updating ? null : _apply,
                  child: const Text('Actions'),
                ),
                TextButton(
                  onPressed: _updating ? null : () => setState(_selected.clear),
                  child: const Text('Cancel selection'),
                ),
              ],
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
                IconButton(
                  tooltip: _alphabetical
                      ? 'Use original order'
                      : 'Sort by name',
                  onPressed: () =>
                      setState(() => _alphabetical = !_alphabetical),
                  icon: Icon(
                    _alphabetical ? Icons.history : Icons.sort_by_alpha,
                  ),
                ),
                IconButton(
                  tooltip: _grid ? 'List view' : 'Grid view',
                  onPressed: () => setState(() => _grid = !_grid),
                  icon: Icon(
                    _grid ? Icons.view_list_outlined : Icons.grid_view_outlined,
                  ),
                ),
              ],
            ),
          if (filtered.isEmpty)
            LibraryEmpty(
              message: query.isNotEmpty || _category != null
                  ? 'No matching files.'
                  : widget.emptyMessage,
              onOpen: widget.openPicker,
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
                    for (final file in filtered)
                      SizedBox(width: width, child: fileRow(file)),
                  ],
                );
              },
            )
          else
            for (final file in filtered) fileRow(file),
        ],
      ),
    );
  }

  Widget fileRow(LibraryFile file) => LibraryRow(
    file: file,
    onOpen: _selected.isEmpty ? () => widget.onOpen(file) : () => _toggle(file),
    onMenu: () => widget.onMenu(file),
    onSelect: widget.onBatch == null ? null : () => _toggle(file),
    selected: _selected.containsKey(file.reference),
    selecting: _selected.isNotEmpty,
  );
}

class LibraryRow extends StatelessWidget {
  const LibraryRow({
    super.key,
    required this.file,
    required this.onOpen,
    required this.onMenu,
    this.onSelect,
    this.selected = false,
    this.selecting = false,
    this.location,
  });
  final LibraryFile file;
  final VoidCallback onOpen;
  final VoidCallback onMenu;
  final VoidCallback? onSelect;
  final bool selected;

  /// Whether any row in the list is selected. Rows show their file type
  /// until then, and checkboxes while selecting.
  final bool selecting;
  final String? location;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final type = Icon(LibraryCategory.of(file).icon, color: colors.primary);
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 10, right: 2),
      selected: selected,
      leading: onSelect == null
          ? type
          : IconButton(
              tooltip: selected ? 'Deselect file' : 'Select file',
              onPressed: onSelect,
              icon: selecting || selected
                  ? Icon(
                      selected
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                    )
                  : type,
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
        tooltip: 'File actions',
        onPressed: onMenu,
        icon: const Icon(Icons.more_vert),
      ),
      onTap: onOpen,
      onLongPress: onSelect,
    );
  }
}

class LibraryEmpty extends StatelessWidget {
  const LibraryEmpty({super.key, required this.message, this.onOpen});
  final String message;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        children: [
          Icon(
            Icons.folder_open_outlined,
            color: colors.onSurfaceVariant,
            size: 32,
          ),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          if (onOpen != null)
            TextButton(onPressed: onOpen, child: const Text('Choose a file')),
        ],
      ),
    );
  }
}
