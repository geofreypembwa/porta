import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/file_labels.dart';
import '../../../shared/messages.dart';
import '../../bin/delete_files.dart';
import '../../library/local_library.dart';
import '../domain/image_item.dart';
import '../image_services.dart';
import '../image_thumbnail.dart';
import 'clean_up.dart';

/// Finds what takes up space among the pictures. Nothing is deleted without
/// being chosen and confirmed, and one of every set of copies always stays.
class CleanUpScreen extends StatefulWidget {
  const CleanUpScreen({
    super.key,
    required this.items,
    required this.library,
    required this.onOpen,
    this.onChanged,
  });

  final List<ImageItem> items;
  final LocalLibrary library;
  final ValueChanged<LibraryFile> onOpen;

  /// Called after files were deleted, so lists reload.
  final VoidCallback? onChanged;

  @override
  State<CleanUpScreen> createState() => _CleanUpScreenState();
}

class _CleanUpScreenState extends State<CleanUpScreen>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(() => setState(_chosen.clear));
  final _chosen = <Uri>{};
  final _gone = <Uri>{};
  List<List<ImageItem>>? _sets;
  var _deleting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    final sets = await findSameImages(widget.items, stop: () => !mounted);
    if (mounted) setState(() => _sets = sets);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<List<ImageItem>> get _copies => [
    for (final set in _sets ?? const <List<ImageItem>>[])
      [
        for (final item in set)
          if (!_gone.contains(item.reference)) item,
      ],
  ]..removeWhere((set) => set.length < 2);

  /// Only what has a path: nothing else can be deleted from here.
  List<ImageItem> get _largest => largestImages([
    for (final item in widget.items)
      if (item.hasLocalPath && !_gone.contains(item.reference)) item,
  ]);

  void _toggle(ImageItem item) => setState(() {
    if (!_chosen.remove(item.reference)) _chosen.add(item.reference);
  });

  void _chooseExtras() => setState(() {
    _chosen.clear();
    for (final set in _copies) {
      _chosen.addAll(set.skip(1).map((item) => item.reference));
    }
  });

  /// One delete at a time: checking the files takes a while.
  Future<void> _delete(List<ImageItem> items) async {
    if (_deleting) return;
    _deleting = true;
    try {
      await _checkAndDelete(items);
    } finally {
      _deleting = false;
    }
  }

  Future<void> _checkAndDelete(List<ImageItem> items) async {
    // What was chosen when Delete was pressed, whatever is ticked meanwhile.
    final picked = {for (final item in items) item.reference};
    final bin = ImageScope.of(context).bin;
    if (_tabs.index == 0) {
      for (final set in _copies) {
        final staying = [
          for (final item in set)
            if (!picked.contains(item.reference)) item,
        ];
        if (staying.isEmpty) {
          showMessage(context, 'Keep at least one copy of each picture.');
          return;
        }
        // The files may have changed since they were compared.
        for (final item in set) {
          if (!picked.contains(item.reference)) continue;
          var same = false;
          try {
            same = await sameContents(
              File.fromUri(staying.first.reference),
              File.fromUri(item.reference),
            );
          } on FileSystemException {
            same = false;
          }
          if (!mounted) return;
          if (!same) {
            showMessage(
              context,
              '${item.name} is not the same any more. Nothing was deleted.',
            );
            return;
          }
        }
      }
    }
    final files = [for (final item in items) item.file];
    final deleted = await confirmAndDelete(
      context,
      bin: bin,
      library: widget.library,
      files: [for (final file in files) FileToDelete.of(file)],
      noun: 'image',
      onChanged: widget.onChanged,
    );
    if (!mounted || !deleted) return;
    setState(() {
      // What could not be deleted stays listed.
      _gone.addAll([
        for (final item in items)
          if (!File.fromUri(item.reference).existsSync()) item.reference,
      ]);
      _chosen.clear();
    });
  }

  Widget _row(ImageItem item, {String? note}) => ListTile(
    key: ValueKey(item.reference),
    selected: _chosen.contains(item.reference),
    leading: Semantics(
      button: true,
      label: 'Open ${item.name}',
      child: InkWell(
        onTap: () => widget.onOpen(item.file),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(
            dimension: 52,
            child: ImageThumbnail(file: item.file, version: item.signature),
          ),
        ),
      ),
    ),
    title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [
        item.details.sizeLabel,
        if (item.date case final date?) dateLabel(date),
        ?note,
        ?item.folder,
      ].join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Checkbox(
      value: _chosen.contains(item.reference),
      onChanged: (_) => _toggle(item),
    ),
    onTap: () => _toggle(item),
  );

  Widget _copiesList() {
    if (_sets == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [CircularProgressIndicator(), Text('Comparing pictures…')],
        ),
      );
    }
    final sets = _copies;
    if (sets.isEmpty) {
      return const ListNotice('No identical copies found.');
    }
    final rows = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: _chooseExtras,
            child: const Text('Select the extra copies'),
          ),
        ),
      ),
      for (final set in sets) ...[
        const Divider(),
        for (final (index, item) in set.indexed)
          _row(item, note: index == 0 ? 'suggested to keep' : null),
      ],
    ];
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (_, index) => rows[index],
    );
  }

  @override
  Widget build(BuildContext context) {
    final largest = _largest;
    final shown = _tabs.index == 0 ? _copies.expand((set) => set) : largest;
    final chosen = [
      for (final item in shown)
        if (_chosen.contains(item.reference)) item,
    ];
    final bytes = chosen.fold(
      0,
      (total, item) => total + (item.details.byteLength ?? 0),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Clean up pictures'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Same pictures', height: 40),
            Tab(text: 'Largest', height: 40),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: TabBarView(
          controller: _tabs,
          children: [
            _copiesList(),
            largest.isEmpty
                ? const ListNotice('No pictures here yet.')
                : ListView.builder(
                    itemCount: largest.length,
                    itemBuilder: (_, index) => _row(largest[index]),
                  ),
          ],
        ),
      ),
      bottomNavigationBar: chosen.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton.icon(
                  onPressed: () => unawaited(_delete(chosen)),
                  icon: const Icon(Icons.delete_outline),
                  label: Text('Delete ${chosen.length} (${sizeLabel(bytes)})…'),
                ),
              ),
            ),
    );
  }
}
