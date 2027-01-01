import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../data/audio_library.dart';
import '../data/audio_store.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import '../../bin/bin_screen.dart';
import 'duplicates_screen.dart';
import 'hidden_tracks_screen.dart';
import 'recap_screen.dart';
import 'audio_workspace.dart' show addMusicFolder;

import 'package:file_selector/file_selector.dart';

import '../../../shared/messages.dart';
import '../../../shared/settings_heading.dart';

/// Audio settings. Every option here changes real behavior; clearing data
/// never deletes original files or PORTA's other history and collections.
class AudioSettingsScreen extends StatelessWidget {
  const AudioSettingsScreen({super.key, this.onDeviceSettings});

  final VoidCallback? onDeviceSettings;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    final library = audio.loadedLibrary;
    return Scaffold(
      appBar: AppBar(title: const Text('Audio settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, audio.bin, ?library]),
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const SettingsHeading('Playback'),
            ListTile(
              title: const Text('Default playback speed'),
              subtitle: const Text('Used when PORTA starts.'),
              trailing: DropdownButton<double>(
                value: playbackSpeeds.contains(store.defaultSpeed)
                    ? store.defaultSpeed
                    : 1.0,
                onChanged: (value) {
                  if (value == null) return;
                  runAudioAction(context, () async {
                    await store.setDefaultSpeed(value);
                    await audio.controller.setRate(value);
                  });
                },
                items: [
                  for (final speed in playbackSpeeds)
                    DropdownMenuItem(value: speed, child: Text('$speed×')),
                ],
              ),
            ),
            ListTile(
              title: const Text('Skip back'),
              trailing: _seconds(
                store.skipBack.inSeconds,
                const [5, 10, 15, 30],
                (value) => runAudioAction(
                  context,
                  () => store.setSkipIntervals(back: value),
                ),
              ),
            ),
            ListTile(
              title: const Text('Skip forward'),
              trailing: _seconds(
                store.skipForward.inSeconds,
                const [10, 15, 30, 60],
                (value) => runAudioAction(
                  context,
                  () => store.setSkipIntervals(forward: value),
                ),
              ),
            ),
            SwitchListTile(
              title: const Text('Remember the queue'),
              subtitle: const Text(
                'Your queue, song and place are back, paused, when PORTA opens again.',
              ),
              value: store.rememberQueue,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setRememberQueue(value)),
            ),
            SwitchListTile(
              title: const Text('Show Continue listening'),
              subtitle: const Text(
                'Above your tracks. Home is set in Continue settings.',
              ),
              value: store.continueRow,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setContinueRow(value)),
            ),
            SwitchListTile(
              title: const Text('Resume long recordings'),
              subtitle: const Text(
                'Audiobooks, lectures and other files of 10 minutes or more continue where you left off.',
              ),
              value: store.resumePositions,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setResumePositions(value),
              ),
            ),
            ListTile(
              title: const Text('Crossfade tracks'),
              subtitle: const Text('Blend the end of one track into the next.'),
              trailing: DropdownButton<int>(
                value:
                    const [
                      0,
                      2,
                      4,
                      6,
                      8,
                      10,
                      12,
                    ].contains(store.crossfadeSeconds)
                    ? store.crossfadeSeconds
                    : 0,
                onChanged: (value) {
                  if (value == null) return;
                  runAudioAction(
                    context,
                    () => store.setCrossfadeSeconds(value),
                  );
                },
                items: [
                  for (final seconds in const [0, 2, 4, 6, 8, 10, 12])
                    DropdownMenuItem(
                      value: seconds,
                      child: Text(seconds == 0 ? 'Off' : '$seconds s'),
                    ),
                ],
              ),
            ),
            SwitchListTile(
              key: const ValueKey('gapless-switch'),
              title: const Text('Gapless playback'),
              subtitle: const Text(
                'Gets the next track ready early, so albums flow without a pause. Crossfade takes over when it is on.',
              ),
              value: store.gapless,
              onChanged: (value) => runAudioAction(
                context,
                () => audio.controller.setGapless(value),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('mix-switch'),
              title: const Text('Play together with other apps'),
              subtitle: const Text(
                'PORTA no longer pauses other apps’ audio, and they no longer pause PORTA. Applies from the next track.',
              ),
              value: store.mixWithOthers,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setMixWithOthers(value)),
            ),
            SwitchListTile(
              key: const ValueKey('go-on-switch'),
              title: const Text('Continue after other sounds'),
              subtitle: const Text(
                'When a call or another app’s short sound stops the music, it goes on by itself.',
              ),
              value: store.goOnAfterOtherSounds,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setGoOnAfterOtherSounds(value),
              ),
            ),
            ListTile(
              title: const Text('ReplayGain volume leveling'),
              subtitle: const Text(
                'Balances loudness using embedded ReplayGain tags (applies on next track).',
              ),
              trailing: DropdownButton<ReplayGainMode>(
                value: store.replayGain,
                onChanged: (value) {
                  if (value == null) return;
                  runAudioAction(
                    context,
                    () => audio.controller.setReplayGain(value),
                  );
                },
                items: [
                  for (final mode in ReplayGainMode.values)
                    DropdownMenuItem(value: mode, child: Text(mode.label)),
                ],
              ),
            ),
            if (store.replayGain != ReplayGainMode.off)
              ListTile(
                title: const Text('ReplayGain preamp'),
                subtitle: const Text('Extra gain applied to tagged tracks.'),
                trailing: DropdownButton<double>(
                  value:
                      const [
                        -6.0,
                        -3.0,
                        0.0,
                        3.0,
                        6.0,
                      ].contains(store.replayGainPreampDb)
                      ? store.replayGainPreampDb
                      : 0.0,
                  onChanged: (value) {
                    if (value == null) return;
                    runAudioAction(
                      context,
                      () => audio.controller.setReplayGain(
                        store.replayGain,
                        preampDb: value,
                      ),
                    );
                  },
                  items: [
                    for (final db in const [-6.0, -3.0, 0.0, 3.0, 6.0])
                      DropdownMenuItem(
                        value: db,
                        child: Text('${db > 0 ? '+' : ''}${db.round()} dB'),
                      ),
                  ],
                ),
              ),
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Audio engine'),
              subtitle: Text(
                'Speed changes keep the original pitch. Playback pauses when headphones disconnect.',
              ),
            ),
            const Divider(),
            const SettingsHeading('Appearance'),
            SwitchListTile(
              title: const Text('Compact lists'),
              subtitle: const Text('Fits more tracks on screen.'),
              value: store.compactList,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setCompactList(value)),
            ),
            ListTile(
              title: const Text('Lyrics text'),
              subtitle: Text(
                '${(store.lyricsScale * 100).round()}% · '
                '${store.lyricsCentered ? 'Centered' : 'Left-aligned'}',
              ),
              trailing: TextButton(
                onPressed: () => runAudioAction(
                  context,
                  () => store.setLyricsStyle(scale: 1, centered: false),
                ),
                child: const Text('Reset'),
              ),
            ),
            const Divider(),
            const SettingsHeading('Library'),
            if (library != null)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Refresh library'),
                subtitle: Text(
                  library.loading
                      ? 'Refreshing…'
                      : '${countLabel(library.tracks.length, 'audio file')} known',
                ),
                onTap: library.loading
                    ? null
                    : () async {
                        // New files on the device when PORTA may read it,
                        // otherwise PORTA's own index is re-read.
                        if (await library.device?.rescan() ?? false) return;
                        await library.reload();
                      },
              ),
            SwitchListTile(
              title: const Text('Include music videos in Audio'),
              subtitle: const Text(
                'Videos in folders that also contain audio appear as MVs.',
              ),
              value: store.includeMusicVideos,
              onChanged: (value) async {
                final changed = await runAudioAction(
                  context,
                  () => store.setIncludeMusicVideos(value),
                );
                if (changed) await library?.reload();
              },
            ),
            if (library?.source == AudioLibrarySource.musicFolders) ...[
              for (final folder in store.musicFolders)
                ListTile(
                  leading: Icon(
                    library?.unavailableMusicFolders.contains(folder) == true
                        ? Icons.folder_off_outlined
                        : Icons.folder_outlined,
                  ),
                  title: Text(folder),
                  subtitle:
                      library?.unavailableMusicFolders.contains(folder) == true
                      ? const Text('Unavailable. Reconnect it, then refresh.')
                      : const Text('Included in music scans'),
                  trailing: IconButton(
                    tooltip: 'Remove folder from library',
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () async {
                      final removed = await runAudioAction(
                        context,
                        () => store.removeMusicFolder(folder),
                      );
                      if (removed) await library?.reload();
                    },
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('Add music folder'),
                subtitle: const Text('Files stay where they are.'),
                onTap: () => addMusicFolder(context),
              ),
              ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('Exclude a subfolder'),
                subtitle: const Text(
                  'Ignore downloads, voice notes or duplicate folders during scans.',
                ),
                onTap: () => _excludeFolder(context, audio, library),
              ),
              for (final folder in store.excludedMusicFolders)
                ListTile(
                  leading: const Icon(Icons.folder_off_outlined),
                  title: Text(folder),
                  subtitle: const Text('Excluded from music scans'),
                  trailing: IconButton(
                    tooltip: 'Include folder in library',
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: () async {
                      final included = await runAudioAction(
                        context,
                        () => store.includeMusicFolder(folder),
                      );
                      if (included) await library?.reload();
                    },
                  ),
                ),
            ],
            if (onDeviceSettings != null)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('Library & storage'),
                subtitle: const Text(
                  'Storage access, scanning, hidden files and the device index.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: onDeviceSettings,
              ),
            if (library != null) ...[
              ListTile(
                leading: const Icon(Icons.sell_outlined),
                title: const Text('Rebuild audio metadata'),
                subtitle: const Text(
                  'Reads tags again from your files. Playlists, Favorites, history and play counts are kept.',
                ),
                onTap: () async {
                  if (await confirmAudioAction(
                    context,
                    title: 'Rebuild audio metadata?',
                    message: 'PORTA reads tags from every audio file again. This can take a while on large libraries.',
                    confirm: 'Rebuild',
                  )) {
                    await library.rebuildMetadata();
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_all_outlined),
                title: const Text('Find duplicate tracks'),
                subtitle: const Text(
                  'Lists tracks that look like the same recording. Nothing is changed.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openDuplicates(context),
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('Hidden tracks'),
                subtitle: Text(
                  store.hiddenTracks.isEmpty
                      ? 'Tracks you hide from the library appear here.'
                      : countLabel(store.hiddenTracks.length, 'hidden track'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openHiddenTracks(context),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Bin'),
                subtitle: Text(
                  audio.bin.items.isEmpty
                      ? 'Files you delete wait here before they are removed.'
                      : '${countLabel(audio.bin.items.length, 'file')} in the bin',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openBin(context, audio.bin),
              ),
              ListTile(
                leading: const Icon(Icons.image_not_supported_outlined),
                title: const Text('Clear artwork cache'),
                subtitle: const Text('Covers are read again when shown.'),
                onTap: () {
                  library.clearArtworkCache();
                  showMessage(context, 'Artwork cache cleared.');
                },
              ),
            ],
            const Divider(),
            const SettingsHeading('Privacy and data'),
            SwitchListTile(
              title: const Text('Remember listening history'),
              subtitle: const Text(
                'Recently played. Stored only on this device.',
              ),
              value: store.rememberHistory,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setRememberHistory(value),
              ),
            ),
            SwitchListTile(
              title: const Text('Count plays'),
              subtitle: const Text(
                'Most played. A play counts after 30 seconds, or half of a shorter track.',
              ),
              value: store.countStatistics,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setCountStatistics(value),
              ),
            ),
            ListTile(
              key: const ValueKey('open-recap'),
              leading: const Icon(Icons.insights_outlined),
              title: const Text('Listening recap'),
              subtitle: Text(
                store.recapYears.isEmpty && !store.countStatistics
                    ? 'Turn on Count plays to build your recap.'
                    : 'Your year in music, kept on this device.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openRecap(context),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Clear listening history'),
              subtitle: const Text('Keeps PORTA’s Recent files.'),
              onTap: () => _confirmed(
                context,
                'Clear listening history?',
                'Recently played in Audio is cleared.',
                store.clearHistory,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bar_chart),
              title: const Text('Clear playback statistics'),
              subtitle: const Text(
                'Resets Most played and the listening recap.',
              ),
              onTap: () => _confirmed(
                context,
                'Clear playback statistics?',
                'All play counts and the listening recap are reset.',
                () async => store.clearStatistics(),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('Clear history and statistics'),
              subtitle: const Text(
                'Empties Recently played and resets Most played.',
              ),
              onTap: () => _confirmed(context, 'Clear history and statistics?', 'Recently played is emptied and every play count is reset. Audio files, playlists and Favorites are kept.', () async {
                await store.clearHistory();
                store.clearStatistics();
              }),
            ),
            if (store.overrideCount > 0)
              ListTile(
                leading: const Icon(Icons.edit_off_outlined),
                title: const Text('Reset edited track details'),
                subtitle: Text(
                  '${countLabel(store.overrideCount, 'track')} edited in PORTA. Files were never changed.',
                ),
                onTap: () => _confirmed(
                  context,
                  'Reset edited track details?',
                  'Every track shows the details from its file again.',
                  () async {
                    await store.clearOverrides();
                    library?.refreshOverrides();
                  },
                ),
              ),
            ListTile(
              leading: const Icon(Icons.bookmark_remove_outlined),
              title: const Text('Clear saved positions'),
              subtitle: Text(
                '${countLabel(store.savedPositionCount, 'recording')} with a saved position.',
              ),
              onTap: () => _confirmed(
                context,
                'Clear saved positions?',
                'Long recordings will start from the beginning.',
                store.clearPositions,
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Text(
                'Clearing data here never deletes audio files, playlists, Favorites or collections.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmed(
    BuildContext context,
    String title,
    String message,
    Future<void> Function() action,
  ) async {
    if (await confirmAudioAction(
          context,
          title: title,
          message: message,
          confirm: 'Clear',
        ) &&
        context.mounted) {
      await runAudioAction(context, action, success: 'Cleared.');
    }
  }

  Future<void> _excludeFolder(
    BuildContext context,
    AudioServices audio,
    AudioLibrary? library,
  ) async {
    final path = await getDirectoryPath(confirmButtonText: 'Exclude folder');
    if (path == null || !context.mounted) return;
    final excluded = await runAudioAction(
      context,
      () => audio.store.excludeMusicFolder(path),
    );
    if (excluded) await library?.reload();
  }

  Widget _seconds(int value, List<int> options, ValueChanged<int> changed) =>
      DropdownButton<int>(
        value: options.contains(value) ? value : options.first,
        onChanged: (value) {
          if (value != null) changed(value);
        },
        items: [
          for (final option in options)
            DropdownMenuItem(value: option, child: Text('$option s')),
        ],
      );
}
