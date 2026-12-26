import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/dock_insets.dart';
import '../../shared/file_labels.dart';
import '../bin/bin.dart';
import '../bin/bin_screen.dart';
import '../bin/delete_files.dart';
import '../library/local_library.dart';
import 'clean_up_data.dart';

/// The biggest files of any kind. Nothing is chosen until the person chooses
/// it, and deleting asks the usual question.
class LargeFilesScreen extends StatefulWidget {
  const LargeFilesScreen({
    super.key,
    required this.data,
    required this.bin,
    required this.library,
    required this.onOpen,
    this.onChanged,
  });

  final CleanUpData data;
  final Bin bin;
  final LocalLibrary library;
  final ValueChanged<LibraryFile> onOpen;
  final VoidCallback? onChanged;

  @override
  State<LargeFilesScreen> createState() => _LargeFilesScreenState();
}

class _LargeFilesScreenState extends State<LargeFilesScreen> {
  FileKind? _kind;
  List<LibraryFile>? _files;
  final _chosen = <Uri>{};

  /// Whether something was deleted here, so the bin is pointed out.
  var _deleted = false;
  var _asked = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final asked = ++_asked;
    final files = await widget.data.largest(_kind);
    // A slower, older answer never replaces a newer one.
    if (mounted && asked == _asked) setState(() => _files = files);
  }

  void _show(FileKind? kind) {
    setState(() {
      _kind = kind;
      _files = null;
      _chosen.clear();
    });
    unawaited(_load());
  }

  Future<void> _delete() async {
    final files = [
      for (final file in _files ?? const <LibraryFile>[])
        if (_chosen.contains(file.reference)) FileToDelete.of(file),
    ];
    final deleted = await confirmAndDelete(
      context,
      bin: widget.bin,
      library: widget.library,
      files: files,
      onChanged: widget.onChanged,
    );
    if (!mounted || !deleted) return;
    setState(() {
      _deleted = true;
      _chosen.clear();
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    final kinds = [
      null,
      for (final kind in FileKind.values)
        if (widget.data.wholeStorage || kind != FileKind.other) kind,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Large files'),
        actions: [
          TextButton(
            onPressed: _chosen.isEmpty ? null : () => unawaited(_delete()),
            child: Text(
              _chosen.isEmpty ? 'Delete' : 'Delete (${_chosen.length})',
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 8,
              children: [
                for (final kind in kinds)
                  ChoiceChip(
                    label: Text(kind?.label ?? 'All'),
                    selected: _kind == kind,
                    onSelected: (_) => _show(kind),
                  ),
              ],
            ),
          ),
          if (_deleted)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text(
                'Files in the bin still take space until it is emptied.',
              ),
              trailing: TextButton(
                onPressed: () => unawaited(openBin(context, widget.bin)),
                child: const Text('Open bin'),
              ),
            ),
          Expanded(
            child: files == null
                ? const Center(child: CircularProgressIndicator())
                : files.isEmpty
                ? const Center(child: Text('Nothing here.'))
                : ListView.builder(
                    padding: EdgeInsets.only(
                      bottom: 24 + bottomOverlayClearance(context),
                    ),
                    itemCount: files.length,
                    itemBuilder: (context, index) => _row(files[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(LibraryFile file) {
    final uri = file.reference;
    final folder = uri.pathSegments.length > 1
        ? uri.pathSegments[uri.pathSegments.length - 2]
        : '';
    return ListTile(
      leading: Checkbox(
        value: _chosen.contains(uri),
        semanticLabel: 'Choose ${file.details.name}',
        onChanged: (on) =>
            setState(() => on == true ? _chosen.add(uri) : _chosen.remove(uri)),
      ),
      title: Text(
        file.details.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        folder.isEmpty
            ? sizeLabel(file.details.byteLength)
            : '${sizeLabel(file.details.byteLength)} · $folder',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => widget.onOpen(file),
    );
  }
}
