import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/list_notice.dart';
import '../preview/preview_key.dart';
import '../preview/file_preview.dart';
import '../../shared/dock_insets.dart';
import '../../shared/file_labels.dart';
import '../../shared/messages.dart';
import '../bin/bin.dart';
import '../bin/delete_files.dart';
import '../files/file_actions.dart' show followMovedFile, movedButNotKept;
import '../files/file_operations.dart';
import '../library/local_library.dart';
import 'bin_note.dart';
import 'clean_up_data.dart' show CardTarget;
import 'move_to_card.dart';
import 'smaller_copy.dart';

/// One way of looking at a list: its chip and where the files come from.
typedef FileChoice = (String label, Future<List<LibraryFile>> Function() load);

/// A list of files to choose from. Nothing is chosen until the person chooses
/// it, and deleting asks the usual question.
class FileListScreen extends StatefulWidget {
  const FileListScreen({
    super.key,
    required this.title,
    required this.choices,
    required this.bin,
    required this.library,
    required this.onOpen,
    this.onChanged,
    this.shrink,
    this.onlyEmpty = false,
    this.initial = 0,
    this.card,
  });

  final String title;

  /// The list is of empty files, so one that has content by now stays.
  final bool onlyEmpty;

  /// At least one. Chips are shown when there are several.
  final List<FileChoice> choices;

  /// The choice shown first.
  final int initial;

  /// Where files can be moved to, when there is a memory card.
  final CardTarget? card;
  final Bin bin;
  final LocalLibrary library;
  final ValueChanged<LibraryFile> onOpen;
  final VoidCallback? onChanged;

  /// Saves a smaller copy of a file where [canShrink] allows one, and gives
  /// where it is.
  final Future<Uri?> Function(BuildContext context, LibraryFile file)? shrink;

  @override
  State<FileListScreen> createState() => _FileListScreenState();
}

class _FileListScreenState extends State<FileListScreen> {
  late var _choice = widget.initial;
  List<LibraryFile>? _files;
  final _chosen = <Uri>{};

  /// Whether something was deleted here, so the bin is pointed out.
  var _deleted = false;
  var _asked = 0;
  var _shrinking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final asked = ++_asked;
    final files = await widget.choices[_choice].$2();
    // A slower, older answer never replaces a newer one.
    if (mounted && asked == _asked) setState(() => _files = files);
  }

  void _show(int choice) {
    setState(() {
      _choice = choice;
      _files = null;
      _chosen.clear();
    });
    unawaited(_load());
  }

  Future<void> _delete() async {
    final files = [
      for (final file in _files ?? const <LibraryFile>[])
        if (_chosen.contains(file.reference))
          FileToDelete(
            file.reference,
            label: file.details.name,
            bytes: file.details.byteLength,
            onlyIfEmpty: widget.onlyEmpty,
          ),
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

  /// The chosen files, when every one of them is on the phone.
  List<LibraryFile>? get _movable {
    final card = widget.card;
    if (card == null || _chosen.isEmpty) return null;
    final files = [
      for (final file in _files ?? const <LibraryFile>[])
        if (_chosen.contains(file.reference)) file,
    ];
    final onPhone = files.every(
      (file) => file.reference.toFilePath().startsWith('${card.phone}/'),
    );
    return onPhone && files.isNotEmpty ? files : null;
  }

  Future<void> _move() async {
    final card = widget.card!;
    final files = _movable!;
    final bytes = files.fold(
      0,
      (sum, file) => sum + (file.details.byteLength ?? 0),
    );
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          'Move ${files.length} ${files.length == 1 ? 'file' : 'files'} to '
          '${card.name}?',
        ),
        content: Text(
          '${sizeLabel(bytes)}. Each is copied and checked, then removed from '
          'the phone. Nothing is overwritten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Move'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;

    final done = ValueNotifier(0);
    var stop = false;
    final navigator = Navigator.of(context, rootNavigator: true);
    final progress = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: ValueListenableBuilder(
            valueListenable: done,
            builder: (_, count, _) => Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                const LinearProgressIndicator(),
                Text('Moving ${count + 1} of ${files.length}'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => stop = true,
              child: const Text('Stop after this one'),
            ),
          ],
        ),
      ),
    );
    unawaited(navigator.push(progress));

    var moved = 0;
    var kept = true;
    String? problem;
    for (final (index, file) in files.indexed) {
      if (stop) break;
      done.value = index;
      try {
        final from = file.reference;
        final to = await moveVerified(
          from,
          cardFolder(
            File.fromUri(from).parent.path,
            phone: card.phone,
            card: card.card,
          ),
        );
        moved++;
        // Favorites, playlists and the rest follow the file.
        kept =
            await followMovedFile(
              widget.bin,
              widget.library,
              from,
              LibraryFile(to, file.details.copyWithName(to.pathSegments.last)),
            ) &&
            kept;
      } on FileOperationException catch (error) {
        problem = error.message;
      }
    }
    navigator.removeRoute(progress);
    if (moved > 0) {
      await widget.bin.findChanged();
      widget.onChanged?.call();
    }
    if (!mounted) return;
    showMessage(
      context,
      [
        'Moved $moved of ${files.length} to ${card.name}.',
        ?problem,
        if (!kept) movedButNotKept,
      ].join(' '),
    );
    _chosen.clear();
    await _load();
  }

  Future<void> _makeSmaller(LibraryFile file) async {
    if (_shrinking) return;
    _shrinking = true;
    try {
      await _offerSmaller(file);
    } finally {
      _shrinking = false;
    }
  }

  Future<void> _offerSmaller(LibraryFile file) async {
    final saved = await widget.shrink!(context, file);
    if (saved == null || !mounted) return;
    widget.onChanged?.call();
    final before = file.details.byteLength ?? 0;
    final after = File.fromUri(saved).lengthSync();
    if (after >= before) {
      showMessage(
        context,
        'The copy is not smaller (${sizeLabel(after)}). Both are kept.',
      );
    } else {
      final replace = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Smaller copy saved'),
          content: SingleChildScrollView(
            child: Text(
              '“${file.details.name}” is ${sizeLabel(before)} and the copy is '
              '${sizeLabel(after)}.\n\n${copyLoses(file)}\n\n'
              'Delete the original?',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Keep both'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Delete original…'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (replace == true) {
        final deleted = await confirmAndDelete(
          context,
          bin: widget.bin,
          library: widget.library,
          files: [FileToDelete.of(file)],
          onChanged: widget.onChanged,
        );
        if (!mounted) return;
        if (deleted) setState(() => _deleted = true);
      }
    }
    _chosen.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.card case final card? when !widget.onlyEmpty)
            IconButton(
              tooltip: 'Move to ${card.name}',
              icon: const Icon(Icons.sd_card_outlined),
              onPressed: _movable == null ? null : () => unawaited(_move()),
            ),
          TextButton(
            onPressed: _chosen.isEmpty ? null : () => unawaited(_delete()),
            child: Text(
              _chosen.isEmpty ? 'Delete' : 'Delete (${_chosen.length})',
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.choices.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 8,
                children: [
                  for (final (index, (label, _)) in widget.choices.indexed)
                    ChoiceChip(
                      label: Text(label),
                      selected: _choice == index,
                      onSelected: (_) => _show(index),
                    ),
                ],
              ),
            ),
          if (_deleted) BinNote(widget.bin),
          Expanded(
            child: files == null
                ? const Center(child: CircularProgressIndicator())
                : files.isEmpty
                ? const ListNotice('Nothing to clear here.')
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
          folder.isEmpty
              ? sizeLabel(file.details.byteLength)
              : '${sizeLabel(file.details.byteLength)} · $folder',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: widget.shrink != null && canShrink(file)
            ? IconButton(
                tooltip: 'Make a smaller copy',
                icon: const Icon(Icons.compress),
                onPressed: () => unawaited(_makeSmaller(file)),
              )
            : null,
        onTap: () => widget.onOpen(file),
        // Holding looks inside before anything is chosen.
        onLongPress: look,
      ),
    );
  }
}
