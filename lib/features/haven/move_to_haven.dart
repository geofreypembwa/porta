import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../library/local_library.dart';
import 'haven.dart';
import 'haven_files.dart';
import 'haven_screen.dart';

String havenFileCount(int count) => '$count ${count == 1 ? 'file' : 'files'}';

/// What a run over several files did.
class HavenRun {
  const HavenRun({required this.done, this.problem, this.cancelled = false});

  final int done;
  final String? problem;
  final bool cancelled;
}

/// Runs [each] over [items] behind a dialog with progress and Cancel. A file
/// that fails does not stop the rest.
Future<HavenRun> runWithProgress<T>(
  BuildContext context, {
  required String title,
  required List<T> items,
  required Future<void> Function(
    T item,
    void Function(double) progress,
    HavenCancel cancel,
  )
  each,
}) async {
  final progress = ValueNotifier<double>(0);
  final cancel = HavenCancel();
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialog = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        scrollable: true,
        title: Text(title),
        content: ValueListenableBuilder(
          valueListenable: progress,
          builder: (_, value, _) => LinearProgressIndicator(value: value),
        ),
        actions: [
          TextButton(onPressed: cancel.cancel, child: const Text('Cancel')),
        ],
      ),
    ),
  );
  unawaited(navigator.push(dialog));
  var done = 0;
  String? problem;
  var cancelled = false;
  try {
    for (final item in items) {
      final before = done;
      try {
        await each(
          item,
          (part) => progress.value = (before + part) / items.length,
          cancel,
        );
        done++;
      } on HavenMoveFailure catch (error) {
        problem = error.message;
      } on HavenCancelled {
        cancelled = true;
        break;
      }
    }
  } finally {
    // Locking may have closed it already.
    if (dialog.isActive) navigator.removeRoute(dialog);
  }
  return HavenRun(done: done, problem: problem, cancelled: cancelled);
}

/// Asks, opens Haven if it is locked, and moves [files] in. They leave
/// Favorites, collections and Recent in [library]. Returns whether any moved.
Future<bool> moveToHaven(
  BuildContext context, {
  required Haven haven,
  required List<LibraryFile> files,
  LocalLibrary? library,
  VoidCallback? onChanged,
}) async {
  if (files.isEmpty) return false;
  final single = files.length == 1;
  final sure = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text(
        single ? 'Move to Haven?' : 'Move ${files.length} files to Haven?',
      ),
      content: Text(
        '${single ? '“${files.single.details.name}” leaves' : 'They leave'} '
        'this folder and every list, and ${single ? 'opens' : 'open'} only in '
        'Haven, behind your PIN. '
        '${haven.lock.onComputer ? '${single ? 'It is' : 'They are'} encrypted: '
                  'if you lose both your PIN and your recovery code, '
                  '${single ? 'it' : 'they'} cannot be opened again.' : 'Uninstalling PORTA deletes what is in Haven.'}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Move to Haven'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final unlocked = haven.lock.isOpen || await unlockHaven(context, haven);
  if (!unlocked) return false;
  if (!context.mounted) {
    haven.lock.lock();
    return false;
  }
  final HavenRun run;
  try {
    run = await runWithProgress(
      context,
      title: 'Moving to Haven…',
      items: files,
      each: (file, progress, cancel) async {
        await haven.files.moveIn(
          file.reference,
          onProgress: progress,
          cancel: cancel,
        );
        try {
          await library?.removeReference(file.reference);
        } on Exception {
          // Favorites and Recent are tidied the next time they are saved.
        }
      },
    );
  } finally {
    // It was opened for this one move.
    haven.lock.lock();
  }
  if (run.done > 0) onChanged?.call();
  messenger?.say(
    [
      if (run.done > 0) 'Moved ${havenFileCount(run.done)} to Haven.',
      if (run.cancelled)
        run.done == 0 ? 'Nothing was moved.' : 'The rest stayed.',
      ?run.problem,
    ].join(' '),
  );
  return run.done > 0;
}
