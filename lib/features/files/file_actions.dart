import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show getDirectoryPath;
import 'package:material_ui/material_ui.dart';

import '../bin/bin.dart';
import '../bin/delete_files.dart';
import '../convert/convert_actions.dart';
import '../pdf/pdf_tools_sheet.dart';
import '../haven/haven_scope.dart';
import '../haven/move_to_haven.dart';
import '../library/local_library.dart';
import '../convert/document_plans.dart' show ConvertKind;
import 'file_operations.dart';
import 'file_printing.dart';
import 'file_sharing.dart';

/// What the actions sheet needs from the screen that shows it.
class FileActionHost {
  const FileActionHost({
    required this.library,
    required this.bin,
    required this.onOpen,
    this.onLocate,
    this.onChanged,
    this.chooseFolder,
  });

  final LocalLibrary library;

  /// Where deleted files wait. Whatever else is kept about a file follows it
  /// through a [BinFollower].
  final Bin bin;
  final ValueChanged<LibraryFile> onOpen;

  /// Shows the file's folder in Explore or Browse, when the screen can.
  final ValueChanged<LibraryFile>? onLocate;

  /// Called after a rename, move, copy or delete, so lists reload.
  final VoidCallback? onChanged;

  /// Asks where to copy or move to. The system's own chooser when null;
  /// tests give a fixed answer.
  final Future<String?> Function(BuildContext context)? chooseFolder;
}

void _tell(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// The actions for one file: open, favorite, collections, details, share,
/// locate and, for files PORTA reaches by path, rename, copy, move and delete.
Future<void> showFileActions(
  BuildContext context,
  LibraryFile file,
  FileActionHost host,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) =>
      _FileActionsSheet(file: file, host: host, parent: context),
);

class _FileActionsSheet extends StatelessWidget {
  const _FileActionsSheet({
    required this.file,
    required this.host,
    required this.parent,
  });

  final LibraryFile file;
  final FileActionHost host;
  final BuildContext parent;

  @override
  Widget build(BuildContext context) {
    final library = host.library;
    final canChange = FileOperations.canModify(file.reference);
    const why = 'Not available for files opened through the system picker.';
    Future<void> run(Future<void> Function() action) async {
      Navigator.pop(context);
      await action();
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(file.details.name, maxLines: 2),
              subtitle: Text(file.details.sizeLabel),
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('Open'),
              onTap: () => run(() async => host.onOpen(file)),
            ),
            ListTile(
              leading: Icon(
                library.isFavorite(file) ? Icons.star : Icons.star_outline,
              ),
              title: Text(
                library.isFavorite(file)
                    ? 'Remove from favorites'
                    : 'Add to favorites',
              ),
              onTap: () => run(() async {
                try {
                  await library.toggleFavorite(file);
                } on Exception catch (error) {
                  if (parent.mounted) _tell(parent, _libraryMessage(error));
                }
              }),
            ),
            if (library.recent.any(
              (entry) => entry.reference == file.reference,
            ))
              ListTile(
                leading: const Icon(Icons.history_outlined),
                title: const Text('Remove from Recent'),
                onTap: () => run(() async {
                  try {
                    await library.removeRecent(file.reference);
                  } on Exception catch (error) {
                    if (parent.mounted) _tell(parent, _libraryMessage(error));
                  }
                }),
              ),
            for (final name in library.collections)
              ListTile(
                leading: const Icon(Icons.collections_bookmark_outlined),
                title: Text(
                  library
                          .members(name)
                          .any((item) => item.reference == file.reference)
                      ? 'Remove from $name'
                      : 'Add to $name',
                ),
                onTap: () => run(() async {
                  try {
                    await library.toggleMember(name, file);
                  } on Exception catch (error) {
                    if (parent.mounted) _tell(parent, _libraryMessage(error));
                  }
                }),
              ),
            ListTile(
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: const Text('Choose or create a collection'),
              onTap: () => run(() => addToCollection(parent, [file], library)),
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Details'),
              onTap: () => run(() => showFileDetailsDialog(parent, file)),
            ),
            if (canShareFiles)
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('Share'),
                onTap: () => run(() async {
                  final shared = await shareFiles([file.reference]);
                  if (!shared && parent.mounted) {
                    _tell(parent, 'PORTA couldn’t open the share sheet.');
                  }
                }),
              ),
            if (canPrintFiles &&
                isPrintable(
                  file.details.extension,
                  byteLength: file.details.byteLength,
                ))
              ListTile(
                leading: const Icon(Icons.print_outlined),
                title: const Text('Print'),
                onTap: () => run(
                  () => runPrint(
                    parent,
                    file.reference,
                    name: file.details.name,
                    extension: file.details.extension,
                  ),
                ),
              ),
            if (canChange &&
                canConvert(
                  file.details.extension,
                  byteLength: file.details.byteLength,
                ) &&
                ConvertKind.of(file.details.extension) != null)
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: const Text('Convert to PDF'),
                subtitle: Text(ConvertKind.of(file.details.extension)!.keeps),
                onTap: () => run(
                  () => runConvertToPdf(
                    parent,
                    file.reference,
                    name: file.details.name,
                    onSaved: (_) => host.onChanged?.call(),
                  ),
                ),
              ),
            if (canChange && file.details.extension?.toLowerCase() == 'pdf')
              ListTile(
                leading: const Icon(Icons.handyman_outlined),
                title: const Text('PDF tools…'),
                subtitle: const Text('Split, make smaller, pictures, text.'),
                onTap: () => run(
                  () => showPdfTools(
                    parent,
                    reference: file.reference,
                    name: file.details.name,
                    onChanged: host.onChanged,
                  ),
                ),
              ),
            if (host.onLocate != null)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('Locate in storage'),
                onTap: () => run(() async => host.onLocate!(file)),
              ),
            const Divider(),
            ListTile(
              enabled: canChange,
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('Rename'),
              subtitle: canChange ? null : const Text(why),
              onTap: () => run(() => renameFile(parent, file, host)),
            ),
            ListTile(
              enabled: canChange,
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Copy to…'),
              onTap: () =>
                  run(() => transferFiles(parent, [file], host, move: false)),
            ),
            ListTile(
              enabled: canChange,
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('Move to…'),
              onTap: () =>
                  run(() => transferFiles(parent, [file], host, move: true)),
            ),
            if (HavenScope.read(parent) != null)
              ListTile(
                enabled: canChange,
                leading: const Icon(Icons.lock_outline),
                title: const Text('Move to Haven'),
                onTap: () => run(() => moveFilesToHaven(parent, [file], host)),
              ),
            ListTile(
              enabled: canChange,
              leading: Icon(
                Icons.delete_outline,
                color: canChange ? Theme.of(context).colorScheme.error : null,
              ),
              title: const Text('Delete'),
              onTap: () => run(() => deleteFiles(parent, [file], host)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks, then moves [files] into Haven. Returns whether any left.
Future<bool> moveFilesToHaven(
  BuildContext context,
  List<LibraryFile> files,
  FileActionHost host,
) async {
  final haven = HavenScope.read(context);
  if (haven == null) return false;
  return moveToHaven(
    context,
    haven: haven,
    files: files,
    library: host.library,
    onChanged: host.onChanged,
  );
}

String _libraryMessage(Object error) => error is LibraryFailure
    ? error.message
    : 'This list is full, or the name is already in use.';

/// Actions for several selected files. Returns true when the selection can
/// be cleared.
Future<bool> showBatchActions(
  BuildContext context,
  List<LibraryFile> files,
  FileActionHost host,
) async {
  if (files.isEmpty) return false;
  final library = host.library;
  final modifiable = files
      .where((file) => FileOperations.canModify(file.reference))
      .toList();
  final shareable = canShareFiles;
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text('${files.length} selected')),
          ListTile(
            leading: const Icon(Icons.star_outline),
            title: const Text('Add to Favorites'),
            onTap: () => Navigator.pop(sheet, 'favorite'),
          ),
          ListTile(
            leading: const Icon(Icons.star_border),
            title: const Text('Remove from Favorites'),
            onTap: () => Navigator.pop(sheet, 'unfavorite'),
          ),
          ListTile(
            leading: const Icon(Icons.collections_bookmark_outlined),
            title: const Text('Add to a collection'),
            onTap: () => Navigator.pop(sheet, 'collection'),
          ),
          if (shareable)
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('Share'),
              onTap: () => Navigator.pop(sheet, 'share'),
            ),
          const Divider(),
          ListTile(
            enabled: modifiable.isNotEmpty,
            leading: const Icon(Icons.copy_outlined),
            title: const Text('Copy to…'),
            subtitle: modifiable.length == files.length
                ? null
                : Text('${modifiable.length} of ${files.length} can be copied'),
            onTap: () => Navigator.pop(sheet, 'copy'),
          ),
          ListTile(
            enabled: modifiable.isNotEmpty,
            leading: const Icon(Icons.drive_file_move_outline),
            title: const Text('Move to…'),
            onTap: () => Navigator.pop(sheet, 'move'),
          ),
          if (HavenScope.read(context) != null)
            ListTile(
              enabled: modifiable.isNotEmpty,
              leading: const Icon(Icons.lock_outline),
              title: const Text('Move to Haven'),
              onTap: () => Navigator.pop(sheet, 'haven'),
            ),
          ListTile(
            enabled: modifiable.isNotEmpty,
            leading: Icon(
              Icons.delete_outline,
              color: modifiable.isEmpty
                  ? null
                  : Theme.of(sheet).colorScheme.error,
            ),
            title: const Text('Delete'),
            onTap: () => Navigator.pop(sheet, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return false;
  try {
    switch (action) {
      case 'favorite' || 'unfavorite':
        await library.setMembership(files, include: action == 'favorite');
        if (context.mounted) _tell(context, 'Favorites updated.');
        return true;
      case 'collection':
        return await addToCollection(context, files, library);
      case 'share':
        final shared = await shareFiles([for (final f in files) f.reference]);
        if (!shared && context.mounted) {
          _tell(context, 'PORTA couldn’t open the share sheet.');
        }
        return shared;
      case 'copy' || 'move':
        return await transferFiles(
          context,
          modifiable,
          host,
          move: action == 'move',
        );
      case 'haven':
        return await moveFilesToHaven(context, modifiable, host);
      case 'delete':
        return await deleteFiles(context, modifiable, host);
    }
  } on Exception catch (error) {
    if (context.mounted) _tell(context, _libraryMessage(error));
  }
  return false;
}

/// Asks which collection to add [files] to, or creates one.
Future<bool> addToCollection(
  BuildContext context,
  List<LibraryFile> files,
  LocalLibrary library,
) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: const Text('Add to a collection'),
      children: [
        for (final name in library.collections)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, name),
            child: Text(name),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(dialog, ''),
          child: const Row(
            children: [
              Icon(Icons.add),
              SizedBox(width: 8),
              Text('New collection…'),
            ],
          ),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  try {
    var name = choice;
    if (choice.isEmpty) {
      final created = await promptForName(
        context,
        title: 'New collection',
        label: 'Collection name',
        action: 'Create',
      );
      if (created == null || !context.mounted) return false;
      await library.createCollection(created);
      name = created.trim();
    }
    await library.setMembership(files, collection: name, include: true);
    if (context.mounted) _tell(context, 'Added to $name.');
    return true;
  } on Exception catch (error) {
    if (context.mounted) _tell(context, _libraryMessage(error));
    return false;
  }
}

/// A one-field dialog. The controller lives in the dialog's own state, so it
/// is disposed only after the dialog is gone.
Future<String?> promptForName(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _NamePrompt(title: title, label: label, action: action, initial: initial),
);

class _NamePrompt extends StatefulWidget {
  const _NamePrompt({
    required this.title,
    required this.label,
    required this.action,
    required this.initial,
  });

  final String title;
  final String label;
  final String action;
  final String initial;

  @override
  State<_NamePrompt> createState() => _NamePromptState();
}

class _NamePromptState extends State<_NamePrompt> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    final dot = widget.initial.lastIndexOf('.');
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: dot > 0 ? dot : widget.initial.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 255,
      decoration: InputDecoration(labelText: widget.label),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: Text(widget.action),
      ),
    ],
  );
}

Future<void> renameFile(
  BuildContext context,
  LibraryFile file,
  FileActionHost host,
) async {
  final name = await promptForName(
    context,
    title: 'Rename file',
    label: 'File name',
    action: 'Rename',
    initial: file.details.name,
  );
  if (name == null || !context.mounted) return;
  try {
    final moved = await FileOperations.rename(file.reference, name);
    final kept = await followMovedFile(
      host.bin,
      host.library,
      file.reference,
      LibraryFile(moved, file.details.copyWithName(name.trim())),
    );
    _changed(host);
    if (context.mounted) {
      _tell(
        context,
        'Renamed to ${name.trim()}.${kept ? '' : ' $movedButNotKept'}',
      );
    }
  } on FileOperationException catch (error) {
    if (context.mounted) _tell(context, error.message);
  } on Exception catch (error) {
    if (context.mounted) _tell(context, _libraryMessage(error));
  }
}

/// Added when a file was renamed or moved but its lists could not be saved.
const movedButNotKept = 'Some of what PORTA keeps about it could not be saved.';

/// After a file was renamed or moved: Favorites, Recent, collections and
/// everything the workspaces keep about it follow it to its new place. The
/// file itself is done by now, so a list that cannot be saved never makes the
/// change look failed. False when something could not be saved.
Future<bool> followMovedFile(
  Bin bin,
  LocalLibrary? library,
  Uri from,
  LibraryFile to,
) async {
  var kept = true;
  try {
    await library?.replaceReference(from, to);
  } on Exception {
    kept = false;
  }
  return await bin.announceMoved(from, to.reference) && kept;
}

/// Reloads the lists, after Android's index has been told where to look.
void _changed(FileActionHost host) {
  if (host.bin.device == null) {
    host.onChanged?.call();
  } else {
    unawaited(host.bin.findChanged().then((_) => host.onChanged?.call()));
  }
}

/// Copies or moves [files] into a folder the person chooses.
Future<bool> transferFiles(
  BuildContext context,
  List<LibraryFile> files,
  FileActionHost host, {
  required bool move,
}) async {
  if (files.isEmpty) return false;
  final chooser = host.chooseFolder;
  final folder = chooser != null
      ? await chooser(context)
      : await chooseDestinationFolder(
          context,
          suggestions: _foldersOf(host.library),
        );
  if (folder == null || !context.mounted) return false;
  var done = 0;
  var kept = true;
  String? problem;
  for (final file in files) {
    try {
      if (move) {
        final target = await FileOperations.move(file.reference, folder);
        if (!await followMovedFile(
          host.bin,
          host.library,
          file.reference,
          LibraryFile(target, file.details),
        )) {
          kept = false;
        }
      } else {
        await FileOperations.copy(file.reference, folder);
      }
      done++;
    } on FileOperationException catch (error) {
      problem = error.message;
    } on Exception {
      problem = FileOperationFailure.failed.message;
    }
  }
  _changed(host);
  if (context.mounted) {
    final verb = move ? 'Moved' : 'Copied';
    _tell(
      context,
      done == files.length
          ? '$verb $done ${done == 1 ? 'file' : 'files'}.'
                '${kept ? '' : ' $movedButNotKept'}'
          : '$verb $done of ${files.length}. $problem',
    );
  }
  return done > 0;
}

/// Asks how to delete [files]: to PORTA's bin, with an Undo, or for good.
Future<bool> deleteFiles(
  BuildContext context,
  List<LibraryFile> files,
  FileActionHost host,
) => confirmAndDelete(
  context,
  bin: host.bin,
  library: host.library,
  files: [for (final file in files) FileToDelete.of(file)],
  onChanged: host.onChanged,
);

List<String> _foldersOf(LocalLibrary library) {
  final folders = <String>{};
  for (final file in library.knownFiles) {
    if (file.reference.scheme != 'file') continue;
    final path = file.reference.toFilePath();
    final index = path.lastIndexOf(RegExp(r'[/\\]'));
    if (index > 0) folders.add(path.substring(0, index));
  }
  return folders.toList()..sort();
}

/// Chooses a destination folder. Desktop uses the system folder chooser.
/// Android has none that returns a path, so PORTA lists the standard shared
/// folders that exist and the folders of files it already knows.
Future<String?> chooseDestinationFolder(
  BuildContext context, {
  List<String> suggestions = const [],
}) async {
  if (!Platform.isAndroid) {
    try {
      return await getDirectoryPath(confirmButtonText: 'Choose folder');
    } on Exception {
      return null;
    }
  }
  const root = '/storage/emulated/0';
  final candidates = <String>[
    for (final name in [
      'Download',
      'Documents',
      'DCIM',
      'Pictures',
      'Movies',
      'Music',
    ])
      '$root/$name',
    ...suggestions,
  ];
  final existing = <String>[];
  for (final path in candidates.toSet()) {
    if (await Directory(path).exists()) existing.add(path);
  }
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: const Text('Choose a folder'),
      children: [
        if (existing.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'PORTA can only reach folders after shared storage access is allowed in Library & storage.',
            ),
          ),
        for (final path in existing)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, path),
            child: Text(
              path.startsWith(root) ? path.substring(root.length + 1) : path,
            ),
          ),
      ],
    ),
  );
}

/// Shows what PORTA knows about [file]. Facts that need the file to be
/// reachable by path are read only when it is.
Future<void> showFileDetailsDialog(
  BuildContext context,
  LibraryFile file,
) async {
  FileStat? stat;
  if (file.reference.scheme == 'file') {
    try {
      stat = await File.fromUri(file.reference).stat();
    } on FileSystemException {
      stat = null;
    }
  }
  if (!context.mounted) return;
  final details = file.details;
  final rows = <(String, String)>[
    ('Name', details.name),
    ('Type', details.extension?.toUpperCase() ?? 'Unknown'),
    ('Size', details.sizeLabel),
    if (stat != null && stat.type == FileSystemEntityType.file)
      ('Modified', stat.modified.toLocal().toString().split('.').first),
    if (file.reference.scheme == 'file')
      ('Location', File.fromUri(file.reference).parent.path)
    else
      ('Location', 'Chosen through the system picker'),
    if (details.mimeType != null) ('MIME type', details.mimeType!),
  ];
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('File details'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: Theme.of(dialog).textTheme.labelMedium?.copyWith(
                        color: Theme.of(dialog).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    SelectableText(value),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
