import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../bin/delete_files.dart';
import '../../files/file_actions.dart' show promptForName;
import '../../haven/haven_scope.dart';
import '../../haven/move_to_haven.dart';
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

List<FileToDelete> _toDelete(List<AudioTrack> tracks) => [
  for (final track in tracks)
    FileToDelete(
      track.reference,
      label: track.title,
      bytes: track.details.byteLength,
      title: track.tags.title,
      artist: track.tags.artist,
    ),
];

/// Moves [tracks] to PORTA's bin. The songs leave every list and the queue,
/// and PORTA keeps what it knows about them (playlists, play counts, edits)
/// until they are removed for good, so Restore brings everything back.
Future<DeleteOutcome> moveTracksToBin(
  AudioServices audio,
  List<AudioTrack> tracks,
) => removeFiles(audio.bin, audio.localLibrary, _toDelete(tracks));

/// Removes [tracks] from the device for good. This cannot be undone.
Future<DeleteOutcome> deleteTracksForGood(
  AudioServices audio,
  List<AudioTrack> tracks,
) => removeFiles(
  audio.bin,
  audio.localLibrary,
  _toDelete(tracks),
  forGood: true,
);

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

// Screens and dialogs ------------------------------------------------------

/// Asks how to delete [tracks], then does it. Returns whether any song left.
Future<bool> deleteTrackFiles(BuildContext context, List<AudioTrack> tracks) {
  final audio = AudioScope.of(context);
  return confirmAndDelete(
    context,
    bin: audio.bin,
    library: audio.localLibrary,
    files: _toDelete(tracks),
    noun: 'song',
  );
}

/// Asks, then moves [tracks] into Haven. Returns whether any song left.
Future<bool> moveTracksToHaven(
  BuildContext context,
  List<AudioTrack> tracks,
) async {
  final haven = HavenScope.read(context);
  if (haven == null) return false;
  return moveToHaven(
    context,
    haven: haven,
    files: [for (final track in tracks) track.libraryFile],
    library: AudioScope.of(context).localLibrary,
  );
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
