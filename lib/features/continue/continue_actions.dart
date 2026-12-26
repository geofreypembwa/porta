import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../documents/reading_tracker.dart';
import '../files/file_action_list.dart';
import '../files/file_actions.dart';
import '../library/local_library.dart';
import 'continue_entries.dart';

/// The actions that reach every section, offered by Home while it is alive, so
/// a section's See all can list the other kinds too.
abstract final class ContinueHost {
  static ContinueActions? actions;
}

/// What a Continue card does, the same on Home, in a section and in See all.
class ContinueActions {
  const ContinueActions({
    required this.source,
    required this.open,
    this.locate,
  });

  final ContinueSource source;

  /// Opens a file in its viewer.
  final Future<void> Function(LibraryFile file) open;

  /// Shows the file's folder, where the platform can.
  final void Function(LibraryFile file)? locate;

  /// Goes straight to the saved place.
  void resume(BuildContext context, ContinueEntry entry) {
    final reference = entry.file.reference;
    switch (entry.kind) {
      case ContinueKind.listening:
        final audio = source.audio!;
        if (reference == audio.controller.track?.reference) {
          unawaited(audio.controller.play());
          return;
        }
        final track = audio.loadedLibrary?.track(reference);
        if (track != null) {
          unawaited(audio.controller.playTracks([track]));
          _offerStartOver(context, entry.title);
          return;
        }
      case ContinueKind.watching:
        source.video!.playback.resumeNext(reference);
      case ContinueKind.reading:
        ReadingTracker.resumeNext(reference);
    }
    unawaited(open(entry.file));
  }

  /// A long recording continues by itself; this is the way back to its start.
  void _offerStartOver(BuildContext context, String title) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Continuing $title.'),
          persist: false,
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Start over',
            onPressed: () =>
                unawaited(source.audio!.controller.seek(Duration.zero)),
          ),
        ),
      );
  }

  /// Forgets the saved place and opens the file from its beginning.
  Future<void> startOver(BuildContext context, ContinueEntry entry) async {
    final reference = entry.file.reference;
    switch (entry.kind) {
      case ContinueKind.listening:
        final audio = source.audio!;
        await audio.store.savePosition(reference, null);
        if (reference == audio.controller.track?.reference) {
          await audio.controller.seek(Duration.zero);
          await audio.controller.play();
          return;
        }
        final track = audio.loadedLibrary?.track(reference);
        if (track != null) {
          await audio.controller.playTracks([track]);
          return;
        }
      case ContinueKind.watching:
        await source.video!.playback.rewind(reference);
        await source.video!.store.clearPosition(reference);
      case ContinueKind.reading:
        await source.documents!.store.clearPosition(reference);
    }
    await open(entry.file);
  }

  /// Says, later, whether a file resting now has been taken up since.
  bool Function() _resumedSince(ContinueEntry entry) {
    final reference = entry.file.reference;
    final video = entry.kind == ContinueKind.watching ? source.video : null;
    Object? saved() => switch (entry.kind) {
      ContinueKind.watching => video?.store.position(reference)?.savedAt,
      ContinueKind.reading =>
        source.documents?.store.position(reference)?.updated,
      ContinueKind.listening => null,
    };
    bool playing() =>
        video != null &&
        video.playback.playing &&
        video.playback.item?.reference == reference;
    if (playing()) return () => false;
    final before = saved();
    return () => playing() || saved() != before;
  }

  Future<void> _forget(ContinueEntry entry, {required bool watched}) async {
    final reference = entry.file.reference;
    switch (entry.kind) {
      case ContinueKind.listening:
        if (entry.queue) {
          final controller = source.audio!.controller;
          // Only the queue that was on the card: not music started since,
          // while Undo was still offered.
          if (controller.playing || controller.track?.reference != reference) {
            return;
          }
          await controller.stop();
        }
        await source.audio!.store.savePosition(reference, null);
      case ContinueKind.watching:
        await source.video!.playback.letGo(reference);
        if (watched) {
          await source.video!.store.setWatched([reference], true);
        } else {
          await source.video!.store.clearPosition(reference);
        }
      case ContinueKind.reading:
        await source.documents!.store.clearPosition(reference);
    }
  }

  /// Takes [entries] off Continue, with an Undo. The files are not touched.
  void remove(
    BuildContext context,
    List<ContinueEntry> entries,
    String message, {
    bool watched = false,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (entries.isEmpty || messenger == null) return;
    final removals = ContinueRemovals.instance..hide(entries);
    final resumed = {for (final entry in entries) entry: _resumedSince(entry)};
    messenger.hideCurrentSnackBar();
    final shown = messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        persist: false,
        duration: const Duration(seconds: 8),
        action: SnackBarAction(label: 'Undo', onPressed: () {}),
      ),
    );
    unawaited(
      shown.closed.then((reason) async {
        if (reason != SnackBarClosedReason.action) {
          try {
            for (final entry in entries) {
              // Watched again while Undo was offered: it stays.
              if (resumed[entry]!()) continue;
              await _forget(entry, watched: watched);
            }
          } on Exception {
            messenger.say('PORTA couldn’t save this change. Try again.');
          }
        }
        removals.show(entries);
      }),
    );
  }

  /// The card's ⋮ menu.
  Future<void> menu(BuildContext context, ContinueEntry entry) async {
    final choice = await showModalBottomSheet<VoidCallback>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) {
        Widget item(IconData icon, String label, VoidCallback run) => ListTile(
          leading: Icon(icon),
          title: Text(label),
          onTap: () => Navigator.pop(sheet, run),
        );
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(entry.detail),
              ),
              const Divider(height: 1),
              item(Icons.play_arrow, 'Resume', () => resume(context, entry)),
              item(
                Icons.replay,
                'Start over',
                () => unawaited(startOver(context, entry)),
              ),
              item(
                Icons.close,
                'Remove from Continue',
                () => remove(context, [entry], 'Removed from Continue.'),
              ),
              if (entry.kind == ContinueKind.watching)
                item(
                  Icons.done_all,
                  'Mark as watched',
                  () => remove(
                    context,
                    [entry],
                    'Marked as watched.',
                    watched: true,
                  ),
                ),
              if (locate case final show?)
                item(
                  FileAction.locate.icon,
                  FileAction.locate.label,
                  () => show(entry.file),
                ),
              item(
                FileAction.info.icon,
                FileAction.info.label,
                () => unawaited(showFileInformationFor(context, entry.file)),
              ),
            ],
          ),
        );
      },
    );
    if (context.mounted) choice?.call();
  }
}
