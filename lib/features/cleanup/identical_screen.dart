import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../preview/preview_key.dart';
import '../preview/file_preview.dart';
import '../../shared/dock_insets.dart';
import '../../shared/file_labels.dart';
import '../../shared/messages.dart';
import '../bin/bin.dart';
import '../bin/delete_files.dart';
import '../library/local_library.dart';
import 'bin_note.dart';
import 'clean_up_data.dart';
import 'same_files.dart';

/// Files of any kind kept more than once. Nothing is chosen until the person
/// chooses it, and one copy of every set always stays.
class IdenticalScreen extends StatefulWidget {
  const IdenticalScreen({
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
  State<IdenticalScreen> createState() => _IdenticalScreenState();
}

class _IdenticalScreenState extends State<IdenticalScreen> {
  List<List<LibraryFile>>? _sets;
  var _truncated = false;
  var _deleted = false;
  var _deleting = false;
  (int, int)? _progress;
  final _chosen = <Uri>{};

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    final found = await widget.data.identical(
      widget.library,
      stop: () => !mounted,
      onProgress: (done, total) {
        if (mounted) setState(() => _progress = (done, total));
      },
    );
    if (!mounted) return;
    setState(() {
      _sets = found.sets;
      _truncated = found.truncated;
    });
  }

  void _chooseExtras() => setState(() {
    _chosen.clear();
    for (final set in _sets!) {
      _chosen.addAll(set.skip(1).map((file) => file.reference));
    }
  });

  Future<void> _delete() async {
    if (_deleting) return;
    _deleting = true;
    try {
      await _checkAndDelete();
    } finally {
      _deleting = false;
    }
  }

  Future<void> _checkAndDelete() async {
    // What was chosen when Delete was pressed, whatever is ticked meanwhile.
    final picked = {..._chosen};
    final files = <FileToDelete>[];
    for (final set in _sets!) {
      final chosen = [
        for (final file in set)
          if (picked.contains(file.reference)) file,
      ];
      if (chosen.isEmpty) continue;
      final staying = [
        for (final file in set)
          if (!picked.contains(file.reference)) file,
      ];
      if (staying.isEmpty) {
        showMessage(context, 'Keep at least one copy of each file.');
        return;
      }
      // The files may have changed since they were compared.
      for (final file in chosen) {
        var same = false;
        try {
          same = await sameContents(
            File.fromUri(staying.first.reference),
            File.fromUri(file.reference),
          );
        } on FileSystemException {
          same = false;
        }
        if (!mounted) return;
        if (!same) {
          showMessage(
            context,
            '${file.details.name} is not the same any more. '
            'Nothing was deleted.',
          );
          return;
        }
        files.add(FileToDelete.of(file));
      }
    }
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
      for (final set in _sets!) {
        set.removeWhere((file) => !File.fromUri(file.reference).existsSync());
      }
      _sets!.removeWhere((set) => set.length < 2);
      _chosen.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final sets = _sets;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Identical copies'),
        actions: [
          TextButton(
            onPressed: _chosen.isEmpty ? null : () => unawaited(_delete()),
            child: Text(
              _chosen.isEmpty ? 'Delete' : 'Delete (${_chosen.length})',
            ),
          ),
        ],
      ),
      body: sets == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  const CircularProgressIndicator(),
                  Text(switch (_progress) {
                    (final done, final total) =>
                      'Comparing ${done + 1} of $total',
                    null => 'Looking for copies…',
                  }),
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Outside the list, so it is seen wherever the list is.
                if (_deleted) BinNote(widget.bin),
                Expanded(child: _list(context, sets)),
              ],
            ),
    );
  }

  Widget _list(BuildContext context, List<List<LibraryFile>> sets) => ListView(
    padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
    children: [
      if (_truncated)
        const ListTile(
          title: Text(
            'There are very many files of equal size, so only the '
            'biggest were compared.',
          ),
        ),
      if (sets.isEmpty)
        const ListTile(title: Text('No identical copies found.'))
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: _chooseExtras,
              child: const Text('Select extra copies'),
            ),
          ),
        ),
      for (final set in sets) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            '${set.length} copies · '
            '${sizeLabel(set.first.details.byteLength)} each',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final (index, file) in set.indexed)
          _row(file, suggested: index == 0),
      ],
    ],
  );

  Widget _row(LibraryFile file, {required bool suggested}) {
    final uri = file.reference;
    final path = uri.toFilePath();
    void look() => previewFiles(
      context,
      files: [file],
      index: 0,
      open: widget.onOpen,
      select: (file) => setState(() => _chosen.add(file.reference)),
    );
    return PreviewKey(
      onPreview: look,
      child: ListTile(
        leading: Checkbox(
          value: _chosen.contains(uri),
          semanticLabel: 'Choose ${file.details.name}',
          onChanged: (on) => setState(
            () => on == true ? _chosen.add(uri) : _chosen.remove(uri),
          ),
        ),
        title: Text(
          file.details.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${suggested ? 'Suggested to keep · ' : ''}'
          '${File(path).parent.path}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () => widget.onOpen(file),
        // Holding looks inside before anything is chosen.
        onLongPress: look,
      ),
    );
  }
}
