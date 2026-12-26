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
import 'file_action_list.dart';
import 'file_operations.dart';
import 'file_printing.dart';
import 'file_sharing.dart';
import '../../shared/file_labels.dart';
import '../../shared/messages.dart';
import '../../shared/text_prompt_dialog.dart';

/// What the file actions need from the screen that offers them.
class FileActionHost {
  const FileActionHost({
    required this.library,
    required this.bin,
    this.onOpen,
    this.onLocate,
    this.onInfo,
    this.onChanged,
    this.onMoved,
    this.chooseFolder,
    this.known,
    this.noun = 'file',
    this.keepsType = false,
  });

  /// Favorites and collections. Null before a section has loaded.
  final LocalLibrary? library;

  /// Where deleted files wait. Whatever else is kept about a file follows it
  /// through a [BinFollower].
  final Bin bin;
  final ValueChanged<LibraryFile>? onOpen;

  /// Shows the file's folder in Explore or Browse, when the screen can.
  final ValueChanged<LibraryFile>? onLocate;

  /// Shows what the section knows about the file. The general facts when null.
  final Future<void> Function(LibraryFile file)? onInfo;

  /// Called after a rename, move, copy or delete, so lists reload.
  final VoidCallback? onChanged;

  /// For a screen that is showing the file while it is renamed or moved.
  /// Whatever is stored about it follows by itself.
  final void Function(Uri from, LibraryFile to)? onMoved;

  /// Asks where to copy or move to. [chooseDestinationFolder] when null;
  /// tests give a fixed answer.
  final Future<String?> Function(BuildContext context)? chooseFolder;

  /// The section's files. Their folders are offered as places to copy or move
  /// to, beside those of the files in [library].
  final Iterable<LibraryFile> Function()? known;

  /// What one file is called in questions and messages: "song", "video".
  final String noun;

  /// Whether a new name always keeps the old extension. Where a file without
  /// its type would drop out of the list, as in Audio, it does.
  final bool keepsType;
}

/// The actions that work for [files] everywhere in PORTA. A section adds or
/// replaces what it does differently, and shows them with [fileActionTiles].
///
/// With [selection], only the actions that make sense for several files.
FileActions fileActions(
  BuildContext context,
  List<LibraryFile> files,
  FileActionHost host, {
  bool selection = false,
}) {
  final library = host.library;
  final single = selection ? null : files.single;
  final details = single?.details;
  final changeable = [
    for (final file in files)
      if (FileOperations.canModify(file.reference)) file,
  ];
  // A link or a stream has nothing that could be kept in a list.
  final listed = files.every(
    (file) => const {'file', 'content'}.contains(file.reference.scheme),
  );
  Future<bool> favorite(bool include) =>
      markFavorite(context, files, library!, include: include);
  final marked = single != null && (library?.isFavorite(single) ?? false);

  return {
    if (library != null && listed) ...{
      if (!marked) FileAction.favorite: () => favorite(true),
      if (marked || selection) FileAction.unfavorite: () => favorite(false),
      FileAction.collection: () => addToCollection(context, files, library),
    },
    if (canShareFiles) ...{
      FileAction.share: () =>
          shareOrSay(context, [for (final file in files) file.reference]),
      if (single != null)
        FileAction.openWith: () => openWithOrSay(
          context,
          single.reference,
          mimeType: details!.mimeType,
        ),
    },
    if (single != null &&
        canPrintFiles &&
        isPrintable(details!.extension, byteLength: details.byteLength))
      FileAction.print: () async {
        await runPrint(
          context,
          single.reference,
          name: details.name,
          extension: details.extension,
        );
        return true;
      },
    if (single != null && changeable.isNotEmpty) ...{
      if (canConvert(details!.extension, byteLength: details.byteLength) &&
          ConvertKind.of(details.extension) != null)
        FileAction.convert: () async {
          await runConvertToPdf(
            context,
            single.reference,
            name: details.name,
            onSaved: (_) => host.onChanged?.call(),
          );
          return true;
        },
      if (details.extension == 'pdf')
        FileAction.pdfTools: () async {
          await showPdfTools(
            context,
            reference: single.reference,
            name: details.name,
            onChanged: host.onChanged,
          );
          return true;
        },
      FileAction.rename: () => renameFile(context, single, host),
    },
    if (changeable.isNotEmpty) ...{
      FileAction.copy: () =>
          transferFiles(context, changeable, host, move: false),
      FileAction.move: () =>
          transferFiles(context, changeable, host, move: true),
      if (HavenScope.read(context) != null)
        FileAction.haven: () => moveFilesToHaven(context, changeable, host),
      FileAction.delete: () => deleteFiles(context, changeable, host),
    },
    if (single != null) ...{
      if (host.onLocate != null && single.reference.scheme == 'file')
        FileAction.locate: () async {
          host.onLocate!(single);
          return true;
        },
      FileAction.info: () async {
        await (host.onInfo?.call(single) ??
            showFileInformationFor(context, single));
        return true;
      },
    },
  };
}

/// The second lines that depend on the file.
Map<FileAction, String> fileActionNotes(LibraryFile file) => {
  FileAction.convert: ?ConvertKind.of(file.details.extension)?.keeps,
  if (file.reference.scheme == 'file')
    FileAction.locate: File.fromUri(file.reference).parent.path,
};

/// Adds [files] to Favorites, or takes them out, and says so.
Future<bool> markFavorite(
  BuildContext context,
  List<LibraryFile> files,
  LocalLibrary library, {
  required bool include,
}) async {
  String message;
  var done = false;
  try {
    await library.setMembership(files, include: include);
    message = include ? 'Added to Favorites.' : 'Removed from Favorites.';
    done = true;
  } on LibraryLimit {
    message = 'Favorites is full. Remove some favorites first.';
  } on LibraryFailure catch (error) {
    message = error.message;
  }
  if (context.mounted) showMessage(context, message);
  return done;
}

/// Opens the system share sheet, or says that it did not open.
Future<bool> shareOrSay(BuildContext context, List<Uri> files) async {
  final shared = await shareFiles(files);
  if (!shared && context.mounted) showMessage(context, couldNotShare);
  return shared;
}

const couldNotShare = 'PORTA couldn’t open the share sheet.';

/// Offers a file to other apps, or says that none can open it.
Future<bool> openWithOrSay(
  BuildContext context,
  Uri file, {
  String? mimeType,
}) async {
  final opened = await openFileWith(file, mimeType: mimeType);
  if (!opened && context.mounted) {
    showMessage(context, 'No other app on this device can open this file.');
  }
  return opened;
}

/// The menu for one file in Browse, Recent, Favorites and collections.
Future<void> showFileActions(
  BuildContext context,
  LibraryFile file,
  FileActionHost host,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    final library = host.library;
    void close() => Navigator.pop(sheet);
    Future<void> change(Future<void> Function() action) async {
      close();
      try {
        await action();
      } on Exception catch (error) {
        if (context.mounted) showMessage(context, _libraryMessage(error));
      }
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .85,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(file.details.name, maxLines: 2),
              subtitle: Text(file.details.sizeLabel),
            ),
            const Divider(height: 1),
            if (host.onOpen case final open?)
              ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: const Text('Open'),
                onTap: () {
                  close();
                  open(file);
                },
              ),
            if (library != null) ...[
              if (library.recent.any(
                (entry) => entry.reference == file.reference,
              ))
                ListTile(
                  leading: const Icon(Icons.history_outlined),
                  title: const Text('Remove from Recent'),
                  onTap: () =>
                      change(() => library.removeRecent(file.reference)),
                ),
              for (final name in library.collections)
                if (library
                    .members(name)
                    .any((item) => item.reference == file.reference))
                  ListTile(
                    leading: const Icon(Icons.bookmark_remove_outlined),
                    title: Text('Remove from $name'),
                    onTap: () => change(() => library.toggleMember(name, file)),
                  ),
            ],
            ...fileActionTiles(
              sheet,
              fileActions(context, [file], host),
              notes: fileActionNotes(file),
              close: close,
            ),
          ],
        ),
      ),
    );
  },
);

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

/// Something a section can do with a selection besides the shared actions,
/// such as Play or Merge. Answers whether the selection can end.
class SelectionAction {
  const SelectionAction(this.icon, this.label, this.run);

  final IconData icon;
  final String label;
  final Future<bool> Function() run;
}

/// Actions for several selected files: the section's [own] first, then the
/// shared ones, or [actions] where a section replaces some. Returns true when
/// the selection can be cleared.
Future<bool> showBatchActions(
  BuildContext context,
  List<LibraryFile> files,
  FileActionHost host, {
  List<SelectionAction> own = const [],
  FileActions? actions,
}) async {
  if (files.isEmpty) return false;
  final shared = actions ?? fileActions(context, files, host, selection: true);
  final changeable = files
      .where((file) => FileOperations.canModify(file.reference))
      .length;
  final action = await showModalBottomSheet<Future<bool> Function()>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .85,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('${files.length} selected'),
              subtitle: changeable == files.length
                  ? null
                  : Text(
                      changeable == 0
                          ? 'PORTA cannot copy, move or delete these.'
                          : 'PORTA can copy, move or delete '
                                '$changeable of them.',
                    ),
            ),
            const Divider(height: 1),
            for (final action in own)
              ListTile(
                leading: Icon(action.icon),
                title: Text(action.label),
                onTap: () => Navigator.pop(sheet, action.run),
              ),
            ...fileActionTiles(sheet, {
              for (final MapEntry(:key, :value) in shared.entries)
                key: () async {
                  Navigator.pop(sheet, value);
                  return true;
                },
            }, close: () {}),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return false;
  return action();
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
    if (context.mounted) showMessage(context, 'Added to $name.');
    return true;
  } on Exception catch (error) {
    if (context.mounted) showMessage(context, _libraryMessage(error));
    return false;
  }
}

/// Asks for the name of a file or a collection.
Future<String?> promptForName(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  String? Function(String text)? check,
}) => showTextPrompt(
  context,
  title: title,
  label: label,
  action: action,
  initial: initial,
  maxLength: 255,
  fileName: true,
  check: check,
);

/// Asks for a new name for [file], then gives it that name. [note] is added
/// to the message when it worked.
Future<bool> renameFile(
  BuildContext context,
  LibraryFile file,
  FileActionHost host, {
  String? note,
}) async {
  final old = file.details.name;
  final typed = await promptForName(
    context,
    title: 'Rename file',
    label: 'File name',
    action: 'Rename',
    initial: old,
    check: (text) => text.trim() == old
        ? null
        : FileOperations.checkName(
            nameToUse(old, text, keepsType: host.keepsType),
          )?.message,
  );
  if (typed == null || typed.trim() == old || !context.mounted) return false;
  String message;
  var done = false;
  try {
    final (moved, kept) = await renameFileTo(file, typed, host);
    message = [
      'Renamed to ${moved.details.name}.',
      if (!kept) movedButNotKept,
      ?note,
    ].join(' ');
    done = true;
  } on FileOperationException catch (error) {
    message = error.message;
  }
  if (context.mounted) showMessage(context, message);
  return done;
}

/// The name [file] gets when [typed] was entered: the extension comes back
/// when it was left off, so a file never loses its type by accident.
String nameToUse(String old, String typed, {bool keepsType = false}) {
  final name = typed.trim();
  final dot = old.lastIndexOf('.');
  if (name.isEmpty || dot <= 0 || dot == old.length - 1) return name;
  final extension = old.substring(dot);
  if (name.toLowerCase().endsWith(extension.toLowerCase())) return name;
  // "notes.md" says what it is; "Track 1.5" and "Mr. Smith" do not.
  final typedOne = RegExp(r'[^.]\.(?=\w*[A-Za-z])[A-Za-z0-9]{1,8}$');
  return !keepsType && typedOne.hasMatch(name) ? name : '$name$extension';
}

/// Renames [file] and lets everything PORTA knows about it follow. Returns
/// the renamed file, and whether all of that could be saved. Throws a
/// [FileOperationException] when the file itself could not be renamed.
Future<(LibraryFile, bool kept)> renameFileTo(
  LibraryFile file,
  String typed,
  FileActionHost host,
) async {
  final name = nameToUse(file.details.name, typed, keepsType: host.keepsType);
  final result = await _follow(
    file,
    await FileOperations.rename(file.reference, name),
    host,
  );
  _changed(host);
  return result;
}

/// Moves [file] into [folder], never over another file. Otherwise as
/// [renameFileTo]; the caller reloads the lists after its last file.
Future<(LibraryFile, bool kept)> moveFileTo(
  LibraryFile file,
  String folder,
  FileActionHost host,
) async =>
    _follow(file, await FileOperations.move(file.reference, folder), host);

Future<(LibraryFile, bool kept)> _follow(
  LibraryFile file,
  Uri to,
  FileActionHost host,
) async {
  final moved = LibraryFile(
    to,
    file.details.copyWithName(to.pathSegments.last),
  );
  final kept = await followMovedFile(
    host.bin,
    host.library,
    file.reference,
    moved,
  );
  host.onMoved?.call(file.reference, moved);
  return (moved, kept);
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
  final from = foldersOf(files);
  final chooser = host.chooseFolder;
  final folder = chooser != null
      ? await chooser(context)
      : await chooseDestinationFolder(
          context,
          title: move ? 'Move to' : 'Copy to',
          suggestions: foldersOf([
            ...?host.known?.call(),
            ...?host.library?.knownFiles,
          ]),
          // Moving files to where they all are would change nothing.
          except: move && from.length == 1 ? from.single : null,
        );
  if (folder == null || !context.mounted) return false;
  var done = 0;
  var kept = true;
  String? problem;
  for (final file in files) {
    try {
      if (move) {
        final (_, all) = await moveFileTo(file, folder, host);
        kept = kept && all;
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
    final what = files.length == 1 ? '' : '$done ${host.noun}s ';
    showMessage(
      context,
      done == files.length
          ? '$verb ${what}to ${_lastPart(folder)}.'
                '${kept ? '' : ' $movedButNotKept'}'
          : files.length == 1
          ? problem!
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
  noun: host.noun,
  onChanged: host.onChanged,
);

String _lastPart(String path) => path
    .split(RegExp(r'[/\\]'))
    .lastWhere((p) => p.isNotEmpty, orElse: () => path);

/// The folders that hold [files], sorted by path. Files PORTA cannot reach by
/// path have none.
List<String> foldersOf(Iterable<LibraryFile> files) => {
  for (final file in files)
    if (file.reference.scheme == 'file')
      File.fromUri(file.reference).parent.path,
}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

/// Chooses a destination folder: the standard shared folders on Android, and
/// the folders of files PORTA already knows. Computers can also choose any
/// other folder; Android has no chooser that returns a path.
Future<String?> chooseDestinationFolder(
  BuildContext context, {
  String title = 'Choose a folder',
  List<String> suggestions = const [],
  String? except,
}) async {
  const root = '/storage/emulated/0';
  final folders = <String>{
    if (Platform.isAndroid)
      for (final name in const [
        'Download',
        'Documents',
        'DCIM',
        'Pictures',
        'Movies',
        'Music',
      ])
        '$root/$name',
    ...suggestions,
  }.where((path) => path != except && Directory(path).existsSync()).toList();
  const other = '';
  final chosen = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (folders.isEmpty && Platform.isAndroid)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'PORTA can only reach folders after shared storage access is allowed in Library & storage.',
                ),
              ),
            for (final path in folders)
              ListTile(
                key: ValueKey('destination-$path'),
                leading: const Icon(Icons.folder_outlined),
                title: Text(_lastPart(path), maxLines: 1),
                subtitle: Text(
                  path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(dialog, path),
              ),
            if (!Platform.isAndroid)
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('Another folder…'),
                onTap: () => Navigator.pop(dialog, other),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
  if (chosen != other) return chosen;
  try {
    return await getDirectoryPath(confirmButtonText: 'Choose folder');
  } on Exception {
    return null;
  }
}

/// Shows what PORTA knows about [file]. Facts that need the file to be
/// reachable by path are read only when it is.
Future<void> showFileInformationFor(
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
      ('Modified', dateTimeLabel(stat.modified)),
    if (file.reference.scheme == 'file')
      ('Location', File.fromUri(file.reference).parent.path)
    else
      ('Location', 'Chosen through the system picker'),
    if (details.mimeType != null) ('MIME type', details.mimeType!),
  ];
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('File information'),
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
