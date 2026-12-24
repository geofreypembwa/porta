import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../files/file_actions.dart' show promptForName;
import '../../library/local_library.dart';
import '../../files/file_operations.dart';
import '../../files/file_sharing.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../data/track_files.dart';
import '../domain/audio_groups.dart' show splitPath;
import '../domain/audio_track.dart';
import 'audio_common.dart';

/// Tells Android's file index that PORTA changed these files, so lists and
/// counts do not wait for the next scan. [find] asks the index to look again,
/// for files that now live somewhere else.
Future<void> _syncIndex(
  AudioServices audio, {
  Iterable<Uri> gone = const [],
  bool find = false,
}) async {
  final device = audio.loadedLibrary?.device;
  if (device == null) return;
  try {
    await device.forget([
      for (final file in gone)
        if (file.scheme == 'file') file.toFilePath(),
    ]);
    if (find) await device.refresh();
  } on Exception {
    // The next scan corrects the index.
  }
}

/// What happened to a group of songs, for the message after it.
class TrackFileOutcome {
  const TrackFileOutcome({
    this.done = 0,
    this.skipped = 0,
    this.gone = 0,
    this.problem,
  });

  /// How many songs were changed.
  final int done;

  /// How many were already missing from the device. Their leftover list
  /// entries were removed.
  final int gone;

  /// How many could not be changed because PORTA cannot reach their file.
  final int skipped;

  /// The reason the last failure gave, when any song failed.
  final String? problem;
}

/// Moves [tracks] to PORTA's bin: the files go to a hidden folder on the same
/// storage, the songs leave every list and the queue, and PORTA keeps what it
/// knows about them (playlists, play counts, edits) until they are removed for
/// good, so Restore brings everything back.
Future<TrackFileOutcome> moveTracksToBin(
  AudioServices audio,
  List<AudioTrack> tracks,
) async {
  var done = 0;
  var skipped = 0;
  var gone = 0;
  String? problem;
  for (final track in tracks) {
    if (!TrackFiles.canChange(track)) {
      skipped++;
      continue;
    }
    try {
      final item = await TrackFiles.moveToBin(track);
      try {
        await audio.store.addToBin(item);
      } on Exception {
        // The bin could not record the file: put it back where it was.
        await TrackFiles.restore(item);
        rethrow;
      }
      await _leave(audio, track.reference, forget: false);
      done++;
    } on FileOperationException catch (error) {
      if (error.failure == FileOperationFailure.missing) {
        // A leftover entry for a file that is already gone: tidy it away.
        await _leave(audio, track.reference, forget: true);
        gone++;
        continue;
      }
      problem = error.message;
    } on AudioStoreLimit catch (error) {
      problem = error.message;
    } on Exception {
      problem = FileOperationFailure.failed.message;
    }
  }
  return TrackFileOutcome(
    done: done,
    skipped: skipped,
    gone: gone,
    problem: problem,
  );
}

/// Removes [tracks] from the device for good. This cannot be undone.
Future<TrackFileOutcome> deleteTracksForGood(
  AudioServices audio,
  List<AudioTrack> tracks,
) async {
  var done = 0;
  var skipped = 0;
  var gone = 0;
  String? problem;
  for (final track in tracks) {
    if (!TrackFiles.canChange(track)) {
      skipped++;
      continue;
    }
    try {
      await TrackFiles.deleteForever(track.reference);
      await _leave(audio, track.reference, forget: true);
      done++;
    } on FileOperationException catch (error) {
      problem = error.message;
    } on Exception {
      problem = FileOperationFailure.failed.message;
    }
  }
  return TrackFileOutcome(
    done: done,
    skipped: skipped,
    gone: gone,
    problem: problem,
  );
}

/// Takes a song out of the lists, the queue and Favorites, and with [forget]
/// out of everything PORTA remembers about it.
Future<void> _leave(
  AudioServices audio,
  Uri reference, {
  required bool forget,
}) async {
  await audio.controller.removeTrack(reference);
  audio.loadedLibrary?.removeNow(reference);
  await _syncIndex(audio, gone: [reference]);
  try {
    await audio.localLibrary?.removeReference(reference);
  } on Exception {
    // Favorites and Recent are tidied the next time they are saved.
  }
  if (forget) {
    try {
      await audio.store.forgetTrack(reference);
    } on Exception {
      // A leftover note about a missing file is harmless.
    }
  }
}

/// Renames the file behind [track] and moves everything PORTA knows about it
/// to the new name. Returns the new location, or throws a
/// [FileOperationException] that says what went wrong.
Future<Uri> renameTrackFile(
  AudioServices audio,
  AudioTrack track,
  String name,
) async {
  final moved = await TrackFiles.rename(track, name);
  await _trackMoved(audio, track, moved);
  return moved;
}

/// Moves everything PORTA knows about [track] to its new place at [moved].
Future<void> _trackMoved(
  AudioServices audio,
  AudioTrack track,
  Uri moved, {
  String? folder,
}) async {
  final newName = moved.pathSegments.last;
  await audio.store.moveTrack(track.reference, moved, newName);
  final renamed = audio.loadedLibrary?.renameNow(
    track.reference,
    moved,
    newName,
    folder: folder,
  );
  if (renamed != null) audio.controller.renameTrack(track.reference, renamed);
  await _syncIndex(audio, gone: [track.reference], find: true);
  try {
    await audio.localLibrary?.replaceReference(
      track.reference,
      renamed?.libraryFile ??
          LibraryFile(moved, track.details.copyWithName(newName)),
    );
  } on Exception {
    // Favorites and Recent keep the old place until they are next saved.
  }
}

/// Moves the song's file into [folder], keeping playlists, favorites,
/// bookmarks and the queue pointing at it. Never overwrites a file there.
/// Returns the new location, or throws a [FileOperationException].
Future<Uri> moveTrackFile(
  AudioServices audio,
  AudioTrack track,
  String folder,
) async {
  final moved = await FileOperations.move(track.reference, folder);
  await _trackMoved(audio, track, moved, folder: folder);
  // The song now belongs to another folder in every grouping.
  unawaited(audio.loadedLibrary?.reload());
  return moved;
}

/// Copies the song's file into [folder] under a name that is free there. The
/// original stays where it is. Returns the copy.
Future<Uri> copyTrackFile(
  AudioServices audio,
  AudioTrack track,
  String folder,
) async {
  final copy = await FileOperations.copy(track.reference, folder);
  await _syncIndex(audio, find: true);
  unawaited(audio.loadedLibrary?.reload());
  return copy;
}

/// The folders a song can be copied or moved to: every folder PORTA lists
/// music from, by path, without [except]. Sorted by name.
List<String> destinationFolders(Iterable<AudioTrack> tracks, {String? except}) {
  final folders = <String>{
    for (final track in tracks)
      if (track.reference.scheme == 'file' && track.folder != null)
        track.folder!,
  }..remove(except);
  return folders.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// Asks where to put [track], then copies or moves it there.
Future<bool> copyOrMoveTrackDialog(
  BuildContext context,
  AudioTrack track, {
  required bool move,
}) async {
  final audio = AudioScope.of(context);
  final folders = destinationFolders(
    audio.loadedLibrary?.tracks ?? [track],
    except:
        track.folder ??
        (track.reference.scheme == 'file'
            ? splitPath(track.reference.toFilePath()).$1
            : null),
  );
  final folder = await showDialog<String>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(move ? 'Move to' : 'Copy to'),
      children: [
        SizedBox(
          width: double.maxFinite,
          height: 320,
          child: folders.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No other music folder to choose from.'),
                )
              : ListView(
                  children: [
                    for (final path in folders)
                      ListTile(
                        key: ValueKey('destination-$path'),
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(splitPath(path).$2, maxLines: 1),
                        subtitle: Text(path, maxLines: 1),
                        onTap: () => Navigator.of(dialog).pop(path),
                      ),
                  ],
                ),
        ),
      ],
    ),
  );
  if (folder == null || !context.mounted) return false;
  try {
    if (move) {
      await moveTrackFile(audio, track, folder);
    } else {
      await copyTrackFile(audio, track, folder);
    }
    if (context.mounted) {
      showAudioMessage(
        context,
        '${move ? 'Moved' : 'Copied'} to ${splitPath(folder).$2}.',
      );
    }
    return true;
  } on FileOperationException catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  } on AudioStoreFailure catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  }
  return false;
}

/// Puts a binned song back and returns where it landed.
Future<Uri> restoreBinned(AudioServices audio, BinnedTrack item) async {
  final restored = await TrackFiles.restore(item);
  await audio.store.removeFromBin([item.stored]);
  if (restored != item.original) {
    final name = restored.pathSegments.last;
    await audio.store.moveTrack(item.original, restored, name);
  }
  await _syncIndex(audio, find: true);
  unawaited(audio.loadedLibrary?.reload());
  return restored;
}

/// Removes binned songs for good, and what PORTA knew about them.
Future<void> removeBinnedForGood(
  AudioServices audio,
  Iterable<BinnedTrack> items,
) async {
  final list = items.toList();
  for (final item in list) {
    await TrackFiles.deleteForever(item.stored);
  }
  await audio.store.removeFromBin([for (final item in list) item.stored]);
  for (final item in list) {
    await audio.store.forgetTrack(item.original);
  }
}

/// Removes songs that have been in the bin longer than the keep time.
Future<int> purgeExpiredBin(AudioServices audio, {DateTime? now}) async {
  final cutoff = now ?? DateTime.now();
  final old = [
    for (final item in audio.store.bin)
      if (!item.expires.isAfter(cutoff)) item,
  ];
  if (old.isEmpty) return 0;
  try {
    await removeBinnedForGood(audio, old);
  } on Exception {
    return 0;
  }
  return old.length;
}

// Screens and dialogs ------------------------------------------------------

String _outcomeMessage(
  TrackFileOutcome outcome,
  String verb,
  int total, {
  String? where,
}) {
  final what = outcome.done == 1 ? 'song' : 'songs';
  final head = outcome.done == 0
      ? ''
      : outcome.done + outcome.gone == total
      ? '$verb ${outcome.done} $what${where == null ? '' : ' $where'}.'
      : '$verb ${outcome.done} of $total $what.';
  final tail = [
    if (outcome.gone > 0)
      outcome.gone == 1
          ? 'One song was already gone from the device and was removed from the list.'
          : '${outcome.gone} songs were already gone from the device and were removed from the lists.',
    if (outcome.skipped > 0)
      '${outcome.skipped} could not be changed here: PORTA can only change songs it reaches by path.',
    if (outcome.problem != null) outcome.problem!,
  ];
  return [if (head.isNotEmpty) head, ...tail].join(' ');
}

enum _DeleteChoice { bin, forever }

/// Asks how to delete [tracks], then does it. Returns whether any song left.
Future<bool> deleteTrackFiles(
  BuildContext context,
  List<AudioTrack> tracks,
) async {
  if (tracks.isEmpty) return false;
  final audio = AudioScope.of(context);
  final single = tracks.length == 1;
  final choice = await showDialog<_DeleteChoice>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(
        single ? 'Delete this song?' : 'Delete ${tracks.length} songs?',
      ),
      content: Text(
        single
            ? '“${tracks.single.title}” moves to PORTA’s bin, where you can '
                  'restore it for ${AudioStore.binKeepDays} days. Find the bin '
                  'under Bin at the top of Audio. Or delete it for good.'
            : 'They move to PORTA’s bin, where you can restore them for '
                  '${AudioStore.binKeepDays} days. Find the bin under Bin at '
                  'the top of Audio. Or delete them for good.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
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
  if (choice == _DeleteChoice.forever) {
    final sure = await confirmAudioAction(
      context,
      title: 'Delete for good?',
      message: single
          ? '“${tracks.single.title}” will be removed from this device. '
                'This cannot be undone.'
          : '${tracks.length} songs will be removed from this device. '
                'This cannot be undone.',
      confirm: 'Delete for good',
    );
    if (!sure || !context.mounted) return false;
    final outcome = await deleteTracksForGood(audio, tracks);
    if (context.mounted) {
      showAudioMessage(
        context,
        outcome.done == 0 && outcome.skipped == 0 && outcome.gone == 0
            ? (outcome.problem ?? FileOperationFailure.failed.message)
            : _outcomeMessage(outcome, 'Deleted', tracks.length),
      );
    }
    return outcome.done > 0;
  }
  final binned = [for (final track in tracks) track.reference];
  final outcome = await moveTracksToBin(audio, tracks);
  if (!context.mounted) return outcome.done > 0;
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          outcome.done == 0 && outcome.skipped == 0 && outcome.gone == 0
              ? (outcome.problem ?? FileOperationFailure.failed.message)
              : _outcomeMessage(
                  outcome,
                  'Moved',
                  tracks.length,
                  where: 'to the bin',
                ),
        ),
        persist: false,
        duration: const Duration(seconds: 6),
        action: outcome.done == 0
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => unawaited(_undoBin(audio, binned)),
              ),
      ),
    );
  return outcome.done > 0;
}

Future<void> _undoBin(AudioServices audio, List<Uri> originals) async {
  for (final item in audio.store.bin) {
    if (!originals.contains(item.original)) continue;
    try {
      await restoreBinned(audio, item);
    } on Exception {
      // The song stays in the bin; Restore is also in Audio settings.
    }
  }
}

/// Asks for a new name and renames the file behind [track].
Future<bool> renameTrackDialog(BuildContext context, AudioTrack track) async {
  final audio = AudioScope.of(context);
  final name = track.details.name;
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final entered = await promptForName(
    context,
    title: 'Rename file',
    label: 'File name',
    action: 'Rename',
    initial: stem,
  );
  if (entered == null || entered.trim() == stem || !context.mounted) {
    return false;
  }
  try {
    await renameTrackFile(audio, track, entered);
    if (context.mounted) {
      showAudioMessage(
        context,
        // With no title tag the song is listed by its file name, so the new
        // name shows. Otherwise the tags decide what is listed.
        track.tags.title == null
            ? 'Renamed.'
            : 'Renamed. Title, artist and album are unchanged: use Edit '
                  'track details to change those.',
      );
    }
    return true;
  } on FileOperationException catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  } on AudioStoreFailure catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  }
  return false;
}

/// Opens the system share sheet for one song.
Future<void> shareTrack(BuildContext context, AudioTrack track) async {
  final shared = await shareFiles([track.reference]);
  if (!shared && context.mounted) {
    showAudioMessage(context, 'This device could not open the share sheet.');
  }
}

/// The text shared by "Share track info": what the song is, never where the
/// file is kept on this device.
///
/// Example: `Antenna\nZuchu · Album name\n2021 · Afrobeats\n4:05 · MP3`.
String trackInfoText(AudioTrack track, {Duration? duration}) {
  final tags = track.tags;
  final lines = <String>[
    track.title,
    [
      if (tags.artist case final value? when value.isNotEmpty) value,
      if (tags.album case final value? when value.isNotEmpty) value,
    ].join(' · '),
    [
      if (tags.year case final value?) '$value',
      if (tags.genre case final value? when value.isNotEmpty) value,
    ].join(' · '),
    [
      if ((duration ?? track.duration) case final value?
          when value > Duration.zero)
        durationLabel(value),
      ?track.format,
    ].join(' · '),
  ];
  return lines.where((line) => line.isNotEmpty).join('\n');
}

/// Shares a song's title, artist, album and length as plain text.
Future<void> shareTrackInfo(BuildContext context, AudioTrack track) async {
  final audio = AudioScope.of(context);
  final resolved = audio.loadedLibrary?.resolve(track) ?? track;
  final current = audio.controller.track?.reference == track.reference;
  final shared = await shareText(
    trackInfoText(
      resolved,
      duration: current ? audio.controller.state.duration : null,
    ),
  );
  if (!shared && context.mounted) {
    showAudioMessage(context, 'This device could not open the share sheet.');
  }
}

/// Offers one song to other apps through the system "Open with" list.
Future<void> openTrackWith(BuildContext context, AudioTrack track) async {
  final opened = await openFileWith(
    track.reference,
    mimeType: track.details.mimeType ?? (track.isVideo ? 'video/*' : 'audio/*'),
  );
  if (!opened && context.mounted) {
    showAudioMessage(
      context,
      'No other app on this device can open this song.',
    );
  }
}
