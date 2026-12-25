import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../bin/delete_files.dart';
import '../../files/file_action_list.dart';
import '../../files/file_actions.dart';
import '../../files/file_operations.dart';
import '../../files/file_sharing.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';
import 'audio_workspace.dart' show locateInExplore;
import 'now_playing_sheets.dart' show showTrackInfo;
import '../../../shared/messages.dart';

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

/// What the shared file actions need to know about Audio.
FileActionHost trackActionHost(AudioServices audio) => FileActionHost(
  library: audio.localLibrary,
  bin: audio.bin,
  noun: 'song',
  keepsType: true,
  known: () => [
    for (final track in audio.loadedLibrary?.tracks ?? const <AudioTrack>[])
      track.libraryFile,
  ],
  // The song now belongs to another folder in every grouping.
  onChanged: () => unawaited(audio.loadedLibrary?.reload()),
);

/// The shared file actions for [tracks], with what Audio does its own way:
/// playlists instead of collections, and songs named by their title.
FileActions trackFileActions(
  BuildContext context,
  List<AudioTrack> tracks, {
  bool selection = false,
}) {
  final host = trackActionHost(AudioScope.of(context));
  final actions = fileActions(
    context,
    [for (final track in tracks) track.libraryFile],
    host,
    selection: selection,
  )..remove(FileAction.collection);
  if (tracks.every(canFavorite)) {
    actions[FileAction.playlist] = () async {
      await addToPlaylist(context, tracks);
      return true;
    };
  }
  if (actions.containsKey(FileAction.delete)) {
    actions[FileAction.delete] = () => deleteTrackFiles(context, [
      for (final track in tracks)
        if (FileOperations.canModify(track.reference)) track,
    ]);
  }
  if (selection) return actions;
  final track = tracks.single;
  if (actions.containsKey(FileAction.openWith)) {
    actions[FileAction.openWith] = () => openWithOrSay(
      context,
      track.reference,
      mimeType:
          track.details.mimeType ?? (track.isVideo ? 'video/*' : 'audio/*'),
    );
  }
  if (actions.containsKey(FileAction.rename)) {
    actions[FileAction.rename] = () => renameFile(
      context,
      track.libraryFile,
      host,
      // With no title tag the song is listed by its file name, so the new
      // name shows. Otherwise the tags decide what is listed.
      note: track.tags.title == null
          ? null
          : 'Title, artist and album are unchanged: use Edit track details '
                'to change those.',
    );
  }
  if (track.folder != null) {
    actions[FileAction.locate] = () async {
      locateInExplore(context, track);
      return true;
    };
  }
  actions[FileAction.info] = () async {
    await showTrackInfo(context, track);
    return true;
  };
  return actions;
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
    showMessage(context, couldNotShare);
  }
}
