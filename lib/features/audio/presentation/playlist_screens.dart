import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/library_floating_header.dart';
import '../../../shared/sticky_hero_scroll_view.dart';
import '../../files/file_details.dart';
import '../../files/system_file_picker.dart';
import '../../library/local_library.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../data/audio_store.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import '../domain/m3u.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import '../../../shared/messages.dart';
import '../../online/online_services.dart';
import 'album_lyrics_screen.dart';

class PlaylistsView extends StatelessWidget {
  const PlaylistsView({super.key});

  @override
  Widget build(BuildContext context) => libraryBuilder(context, (
    context,
    library,
  ) {
    final store = AudioScope.of(context).store;
    final dockInset = bottomOverlayClearance(context);
    return CustomScrollView(
      key: const PageStorageKey('playlists'),
      slivers: [
        const LibraryTabTop(),
        SliverPadding(
          padding: EdgeInsets.only(bottom: 24 + dockInset),
          sliver: SliverList.list(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text(
                  'Listening collections',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final collection in ListeningCollection.values)
                ListTile(
                  leading: Icon(collection.icon),
                  title: Text(collection.label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openCollection(context, collection),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your playlists',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!Platform.isIOS)
                          TextButton.icon(
                            icon: const Icon(Icons.file_open_outlined),
                            label: const Text('Import'),
                            onPressed: () => importPlaylist(context),
                          ),
                        const GroupSortButton(
                          storeKey: 'playlists',
                          options: [
                            GroupSort.created,
                            GroupSort.name,
                            GroupSort.tracks,
                          ],
                          fallback: GroupSort.created,
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.add),
                          label: const Text('New playlist'),
                          onPressed: () async {
                            final name = await askForText(
                              context,
                              title: 'New playlist',
                              label: 'Playlist name',
                              action: 'Create',
                            );
                            if (name != null && context.mounted) {
                              await runAudioAction(
                                context,
                                () => store.createPlaylist(name),
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (store.playlists.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Create a playlist, then add tracks from their menu or by selecting several.',
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final playlist in (() {
                final (sort, descending) = groupSortFor(
                  store,
                  'playlists',
                  GroupSort.created,
                );
                return sortGroups(
                  store.playlists,
                  sort,
                  descending,
                  name: (playlist) => playlist.name,
                  count: (playlist) => playlist.entries.length,
                );
              })())
                ListTile(
                  leading: const Icon(Icons.queue_music_outlined),
                  title: Text(playlist.name),
                  subtitle: Text(
                    playlist.description.isEmpty
                        ? countLabel(playlist.entries.length, 'track')
                        : '${countLabel(playlist.entries.length, 'track')} · ${playlist.description}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => PlaylistScreen(playlistId: playlist.id),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  });
}

/// Imports an M3U or M3U8 file chosen by the listener.
Future<void> importPlaylist(BuildContext context) async {
  final audio = AudioScope.of(context);
  final ({String name, String text, String? playlistPath})? file;
  try {
    file = await pickPlaylistTextFile();
  } on FormatException {
    if (context.mounted) {
      showMessage(
        context,
        'PORTA couldn’t read this playlist file. M3U8 files must be UTF-8.',
      );
    }
    return;
  } on Exception {
    if (context.mounted) {
      showMessage(
        context,
        'PORTA couldn’t read this playlist file. M3U8 files must be UTF-8.',
      );
    }
    return;
  }
  if (file == null || !context.mounted) return;
  final parsed = parseM3u(file.text, playlistPath: file.playlistPath);
  final files = [
    for (final reference in parsed.references.take(
      AudioStore.maxPlaylistEntries,
    ))
      audio.loadedLibrary?.track(reference)?.libraryFile ??
          LibraryFile(
            reference,
            FileDetails(
              name: reference.pathSegments.lastOrNull ?? 'Unnamed file',
            ),
          ),
  ];
  final dot = file.name.lastIndexOf('.');
  final name = dot > 0 ? file.name.substring(0, dot) : file.name;
  if (!context.mounted) return;
  final notes = <String>[
    if (parsed.skippedRemote > 0)
      '${countLabel(parsed.skippedRemote, 'web address', 'web addresses')} skipped; PORTA doesn’t fetch online entries.',
    if (parsed.skippedRelative > 0)
      '${countLabel(parsed.skippedRelative, 'relative entry', 'relative entries')} skipped without a folder path.',
  ];
  await runAudioAction(
    context,
    () async {
      var candidate = name;
      for (var attempt = 2; ; attempt++) {
        try {
          await audio.store.createPlaylist(candidate, files: files);
          return;
        } on AudioStoreLimit {
          if (attempt > 20 ||
              audio.store.playlists.length >= AudioStore.maxPlaylists) {
            rethrow;
          }
          candidate = '$name ($attempt)';
        }
      }
    },
    success: notes.isEmpty
        ? 'Playlist imported.'
        : 'Playlist imported. ${notes.join(' ')}',
  );
}

class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) => libraryBuilder(context, (
    context,
    library,
  ) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    final playlist = store.playlist(widget.playlistId);
    if (playlist == null) {
      return const AudioPage(
        title: 'Playlist',
        body: ListNotice('This playlist was deleted.'),
      );
    }
    final tracks = [
      for (final entry in playlist.entries) library.resolveFile(entry),
    ];
    // A reference is unavailable when the library has loaded without it.
    // Android content references are not in the index and stay available.
    bool unavailable(AudioTrack track) =>
        library.loaded &&
        track.reference.scheme == 'file' &&
        library.track(track.reference) == null &&
        !(library.source == AudioLibrarySource.musicFolders &&
            File.fromUri(track.reference).existsSync());
    final filtering = _query.trim().isNotEmpty;
    final shown = filtering ? library.search(_query, within: tracks) : tracks;
    final playable = [
      for (final track in tracks)
        if (!unavailable(track)) track,
    ];
    final colors = Theme.of(context).colorScheme;
    return AudioPage(
      title: playlist.name,
      actions: [_menu(context, audio, playlist, tracks)],
      body: StickyHeroScrollView(
        hero: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (playlist.description.isNotEmpty) Text(playlist.description),
              Text(
                [
                  countLabel(playlist.entries.length, 'track'),
                  if (knownDuration(tracks) case final total?)
                    totalLabel(total),
                ].join(' · '),
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        body: CustomScrollView(
          primary: true,
          slivers: [
            SliverFloatingHeader(
              child: Material(
                color: colors.surface,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(),
                            onPressed: playable.isEmpty
                                ? null
                                : () => audio.controller.playTracks(
                                    playable,
                                    sourceLabel: playlist.name,
                                  ),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Play'),
                          ),
                          OutlinedButton.icon(
                            onPressed: playable.isEmpty
                                ? null
                                : () => audio.controller.playTracks(
                                    playable,
                                    shuffle: true,
                                    sourceLabel: playlist.name,
                                  ),
                            icon: const Icon(Icons.shuffle),
                            label: const Text('Shuffle'),
                          ),
                          OutlinedButton.icon(
                            onPressed: playable.isEmpty
                                ? null
                                : () {
                                    unawaited(
                                      audio.controller.addToQueue(playable),
                                    );
                                    showMessage(context, 'Added to queue.');
                                  },
                            icon: const Icon(Icons.queue_music),
                            label: const Text('Add to queue'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search in this playlist',
                        ),
                        onChanged: (value) => setState(() => _query = value),
                      ),
                      if (filtering)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Reordering is available when the search is empty.',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (tracks.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                    'This playlist is empty. Add tracks from their menu in Audio.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else if (filtering)
              SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (context, index) => TrackTile(
                  track: shown[index],
                  unavailable: unavailable(shown[index]),
                  onTap: () => audio.controller.playTracks(
                    shown,
                    start: index,
                    sourceLabel: playlist.name,
                  ),
                ),
              )
            else
              SliverReorderableList(
                itemCount: tracks.length,
                onReorderItem: (from, to) => runAudioAction(
                  context,
                  () => store.movePlaylistEntry(playlist.id, from, to),
                ),
                itemBuilder: (context, index) {
                  final track = tracks[index];
                  final missing = unavailable(track);
                  return Material(
                    key: ValueKey('${playlist.id}:$index:${track.reference}'),
                    type: MaterialType.transparency,
                    child: Row(
                      children: [
                        Expanded(
                          child: TrackTile(
                            track: track,
                            unavailable: missing,
                            onTap: missing
                                ? () => _missing(context, playlist, index)
                                : () => audio.controller.playTracks(
                                    playable,
                                    start: playable.indexOf(track),
                                    sourceLabel: playlist.name,
                                  ),
                            onMenu: () => showTrackActions(
                              context,
                              track,
                              extra: [
                                TrackAction(
                                  Icons.playlist_remove,
                                  'Remove from playlist',
                                  () => runAudioAction(
                                    context,
                                    () => store.removeFromPlaylist(
                                      playlist.id,
                                      index,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        ReorderableDragStartListener(
                          index: index,
                          child: Semantics(
                            label: 'Reorder ${track.title}',
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  });

  Future<void> _missing(
    BuildContext context,
    Playlist playlist,
    int index,
  ) async {
    final remove = await confirmAudioAction(
      context,
      title: 'File unavailable',
      message: 'This file was moved, deleted, or is on storage that isn’t available. The playlist keeps the reference so it works again if the file returns.',
      confirm: 'Remove from playlist',
    );
    if (remove && context.mounted) {
      await runAudioAction(
        context,
        () =>
            AudioScope.of(context).store.removeFromPlaylist(playlist.id, index),
      );
    }
  }

  Widget _menu(
    BuildContext context,
    AudioServices audio,
    Playlist playlist,
    List<AudioTrack> tracks,
  ) {
    final store = audio.store;
    return PopupMenuButton<String>(
      tooltip: 'Playlist options',
      onSelected: (value) async {
        switch (value) {
          case 'rename':
            final name = await askForText(
              context,
              title: 'Rename playlist',
              label: 'Playlist name',
              action: 'Rename',
              initial: playlist.name,
            );
            if (name != null && context.mounted) {
              await runAudioAction(
                context,
                () => store.renamePlaylist(playlist.id, name),
              );
            }
          case 'describe':
            final text = await askForText(
              context,
              title: 'Playlist description',
              label: 'Description',
              action: 'Save',
              initial: playlist.description,
              maxLength: 500,
              maxLines: 4,
            );
            if (text != null && context.mounted) {
              await runAudioAction(
                context,
                () => store.describePlaylist(playlist.id, text),
              );
            }
          case 'lyrics':
            openBatchLyrics(context, title: playlist.name, tracks: tracks);
          case 'export':
            await _export(context, playlist, tracks);
          case 'delete':
            final confirmed = await confirmAudioAction(
              context,
              title: 'Delete “${playlist.name}”?',
              message: 'Only the playlist is deleted. The audio files stay on your device.',
              confirm: 'Delete playlist',
            );
            if (confirmed && context.mounted) {
              final deleted = await runAudioAction(
                context,
                () => store.deletePlaylist(playlist.id),
              );
              if (deleted && context.mounted) Navigator.maybePop(context);
            }
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        const PopupMenuItem(value: 'describe', child: Text('Edit description')),
        if (OnlineScope.read(context) != null && tracks.isNotEmpty)
          const PopupMenuItem(
            value: 'lyrics',
            child: Text('Find lyrics for all songs'),
          ),
        if (!Platform.isIOS)
          const PopupMenuItem(value: 'export', child: Text('Export as M3U8')),
        const PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
      ],
    );
  }

  Future<void> _export(
    BuildContext context,
    Playlist playlist,
    List<AudioTrack> tracks,
  ) async {
    final safeName = playlist.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final (text, skipped) = formatM3u(tracks);
    try {
      final saved = await saveTextDocument(
        suggestedName: '$safeName.m3u8',
        extensions: const ['m3u8'],
        mimeType: 'application/vnd.apple.mpegurl',
        contents: text,
      );
      if (!saved || !context.mounted) return;
      showMessage(
        context,
        skipped == 0
            ? 'Playlist exported.'
            : 'Playlist exported. ${countLabel(skipped, 'entry', 'entries')} without a local path left out.',
      );
    } on FileSystemException {
      if (context.mounted) {
        showMessage(context, 'PORTA couldn’t write the playlist file.');
      }
    } on PlatformException {
      if (context.mounted) {
        showMessage(context, 'PORTA couldn’t write the playlist file.');
      }
    }
  }
}
