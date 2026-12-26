import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../files/file_operations.dart';
import '../library/local_library.dart';
import 'bin.dart';
import 'bin_item.dart';

/// One file to delete, with what the bin should remember about it.
class FileToDelete {
  const FileToDelete(
    this.reference, {
    required this.label,
    this.bytes,
    this.title,
    this.artist,
    this.onlyIfEmpty = false,
  });

  FileToDelete.of(LibraryFile file)
    : this(
        file.reference,
        label: file.details.name,
        bytes: file.details.byteLength,
      );

  final Uri reference;

  /// The person chose it as an empty file, so one that has content by now
  /// stays.
  final bool onlyIfEmpty;

  /// What the question calls it: a file name, or a song's title.
  final String label;
  final int? bytes;
  final String? title;
  final String? artist;
}

/// What happened to a group of files, for the message after it.
class DeleteOutcome {
  const DeleteOutcome({
    this.done = 0,
    this.skipped = 0,
    this.gone = 0,
    this.problem,
    this.binned = const [],
  });

  /// How many files were moved to the bin or removed.
  final int done;

  /// How many were already missing from the device. Their leftover list
  /// entries were removed.
  final int gone;

  /// How many could not be changed because PORTA cannot reach their file.
  final int skipped;

  /// The reason the last failure gave, when any file failed.
  final String? problem;

  /// What went into the bin, for Undo.
  final List<BinItem> binned;
}

/// Moves [files] to the bin, or with [forGood] removes them from the device.
/// They leave Favorites, collections and Recent in [library] either way.
Future<DeleteOutcome> removeFiles(
  Bin bin,
  LocalLibrary? library,
  List<FileToDelete> files, {
  bool forGood = false,
}) async {
  final binned = <BinItem>[];
  var done = 0;
  var skipped = 0;
  var gone = 0;
  String? problem;
  for (final file in files) {
    if (!FileOperations.canModify(file.reference)) {
      skipped++;
      continue;
    }
    try {
      if (file.onlyIfEmpty) {
        final there = File.fromUri(file.reference);
        if (there.existsSync() && there.lengthSync() > 0) {
          problem = '${file.label} is not empty any more, so it was kept.';
          continue;
        }
      }
      if (forGood) {
        await bin.deleteForGood(file.reference);
        done++;
      } else {
        try {
          binned.add(
            await bin.moveIn(
              file.reference,
              bytes: file.bytes,
              title: file.title,
              artist: file.artist,
            ),
          );
          done++;
        } on FileOperationException catch (error) {
          if (error.failure != FileOperationFailure.missing) rethrow;
          // A leftover entry for a file that is already gone: tidy it away.
          await bin.deleteForGood(file.reference);
          gone++;
        }
      }
    } on FileOperationException catch (error) {
      problem = error.message;
      continue;
    } on BinFailure catch (error) {
      problem = error.message;
      continue;
    }
    try {
      await library?.removeReference(file.reference);
    } on Exception {
      // Favorites and Recent are tidied the next time they are saved.
    }
  }
  return DeleteOutcome(
    done: done,
    skipped: skipped,
    gone: gone,
    problem: problem,
    binned: binned,
  );
}

enum _DeleteChoice { bin, forever }

/// Asks how to delete [files], then does it: to the bin, with an Undo, or for
/// good after a second question. [noun] is what one of them is called.
/// [onChanged] runs after files left. Returns whether any did.
Future<bool> confirmAndDelete(
  BuildContext context, {
  required Bin bin,
  required LocalLibrary? library,
  required List<FileToDelete> files,
  String noun = 'file',
  VoidCallback? onChanged,

  /// Offers only the bin, for tools that pick files for the person.
  bool binOnly = false,
}) async {
  if (files.isEmpty) return false;
  final single = files.length == 1;
  final choice = await showDialog<_DeleteChoice>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(
        single ? 'Delete this $noun?' : 'Delete ${files.length} ${noun}s?',
      ),
      content: Text(
        single
            ? '“${files.single.label}” moves to PORTA’s bin, where you can '
                  'restore it for ${BinItem.keepDays} days. Bin is under More, '
                  'or in the sidebar on a wide screen. Or delete it for good.'
            : 'They move to PORTA’s bin, where you can restore them for '
                  '${BinItem.keepDays} days. Bin is under More, or in the '
                  'sidebar on a wide screen. Or delete them for good.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        if (!binOnly)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialog).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(dialog, _DeleteChoice.forever),
            child: const Text('Delete for good'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, _DeleteChoice.bin),
          child: const Text('Move to bin'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  final forGood = choice == _DeleteChoice.forever;
  if (forGood) {
    final sure = await confirmRemoval(
      context,
      title: 'Delete for good?',
      message: single
          ? '“${files.single.label}” will be removed from this device. '
                'This cannot be undone.'
          : '${files.length} ${noun}s will be removed from this device. '
                'This cannot be undone.',
      confirm: 'Delete for good',
    );
    if (!sure || !context.mounted) return false;
  }
  // Kept from before the work: the row or sheet that asked may be gone after.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final outcome = await removeFiles(bin, library, files, forGood: forGood);
  final left = outcome.done + outcome.gone > 0;
  if (left) onChanged?.call();
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(_message(outcome, files.length, noun, forGood: forGood)),
        persist: false,
        duration: const Duration(seconds: 6),
        action: outcome.binned.isEmpty
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => unawaited(
                  _undo(bin, outcome.binned, messenger, noun, onChanged),
                ),
              ),
      ),
    );
  return left;
}

Future<void> _undo(
  Bin bin,
  List<BinItem> items,
  ScaffoldMessengerState messenger,
  String noun,
  VoidCallback? onChanged,
) async {
  var failed = 0;
  for (final item in items) {
    try {
      await bin.restore(item);
    } on Exception {
      failed++;
    }
  }
  onChanged?.call();
  if (failed == 0 || !messenger.mounted) return;
  messenger.say(
    '$failed ${failed == 1 ? noun : '${noun}s'} could not be put back. '
    'Look in the bin.',
  );
}

String _message(
  DeleteOutcome outcome,
  int total,
  String noun, {
  required bool forGood,
}) {
  if (outcome.done == 0 && outcome.skipped == 0 && outcome.gone == 0) {
    return outcome.problem ?? FileOperationFailure.failed.message;
  }
  final verb = forGood ? 'Deleted' : 'Moved';
  final where = forGood ? '' : ' to the bin';
  return [
    if (outcome.done > 0)
      outcome.done + outcome.gone == total
          ? '$verb ${outcome.done} ${outcome.done == 1 ? noun : '${noun}s'}$where.'
          : '$verb ${outcome.done} of $total ${noun}s$where.',
    if (outcome.gone > 0)
      outcome.gone == 1
          ? 'One $noun was already gone from the device and was removed from the list.'
          : '${outcome.gone} ${noun}s were already gone from the device and were removed from the lists.',
    if (outcome.skipped > 0)
      '${outcome.skipped} could not be changed here: PORTA can only change ${noun}s it reaches by path.',
    ?outcome.problem,
  ].join(' ');
}

/// A yes-or-no question before files are removed for good.
Future<bool> confirmRemoval(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ??
    false;
