import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../data/audio_library.dart';
import '../data/audio_store.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import '../../settings/privacy_screen.dart';
import 'duplicates_screen.dart';
import 'hidden_tracks_screen.dart';
import 'recap_screen.dart';
import 'audio_workspace.dart' show addMusicFolder;

import 'package:file_selector/file_selector.dart';

import '../../../shared/messages.dart';
import '../../../shared/settings_heading.dart';

/// Audio settings. Every option here changes real behavior.
class AudioSettingsScreen extends StatelessWidget {
  const AudioSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    final library = audio.loadedLibrary;
    return Scaffold(
      appBar: AppBar(title: const Text('Audio settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, ?library]),
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const SettingsHeading('Playing'),
            ListTile(
              title: const Text('Default playback speed'),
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
              subtitle: const Text('Comes back paused next time.'),
              value: store.rememberQueue,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setRememberQueue(value)),
            ),
            SwitchListTile(
              title: const Text('Resume long recordings'),
              subtitle: const Text('Files of 10 minutes or more.'),
              value: store.resumePositions,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setResumePositions(value),
              ),
            ),
            ListTile(
              title: const Text('Crossfade tracks'),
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
              subtitle: const Text('No pause between tracks.'),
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
                'PORTA and other apps don’t pause each other.',
              ),
              value: store.mixWithOthers,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setMixWithOthers(value)),
            ),
            SwitchListTile(
              key: const ValueKey('go-on-switch'),
              title: const Text('Continue after other sounds'),
              subtitle: const Text(
                'After a call or another app’s short sound.',
              ),
              value: store.goOnAfterOtherSounds,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setGoOnAfterOtherSounds(value),
              ),
            ),
            ListTile(
              title: const Text('ReplayGain volume leveling'),
              subtitle: const Text('Only for files with ReplayGain tags.'),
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
            const Divider(),
            const SettingsHeading('Display'),
            SwitchListTile(
              title: const Text('Compact lists'),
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
            SwitchListTile(
              title: const Text('Show Continue listening'),
              value: store.continueRow,
              onChanged: (value) =>
                  runAudioAction(context, () => store.setContinueRow(value)),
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
                      : countLabel(library.tracks.length, 'audio file'),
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
              subtitle: const Text('From folders that also have music.'),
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
                      : null,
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
                onTap: () => addMusicFolder(context),
              ),
              ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: const Text('Exclude a subfolder'),
                onTap: () => _excludeFolder(context, audio, library),
              ),
              for (final folder in store.excludedMusicFolders)
                ListTile(
                  leading: const Icon(Icons.folder_off_outlined),
                  title: Text(folder),
                  subtitle: const Text('Excluded'),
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
            if (library != null) ...[
              ListTile(
                leading: const Icon(Icons.sell_outlined),
                title: const Text('Read song details again'),
                subtitle: const Text(
                  'Playlists, Favorites and history are kept.',
                ),
                onTap: () async {
                  if (await confirmAudioAction(
                    context,
                    title: 'Read song details again?',
                    message: 'This can take a while.',
                    confirm: 'Read again',
                  )) {
                    await library.rebuildMetadata();
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy_all_outlined),
                title: const Text('Find duplicate tracks'),
                subtitle: const Text('Nothing is changed or deleted.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openDuplicates(context),
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('Hidden tracks'),
                subtitle: store.hiddenTracks.isEmpty
                    ? null
                    : Text(
                        countLabel(store.hiddenTracks.length, 'hidden track'),
                      ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openHiddenTracks(context),
              ),
              ListTile(
                leading: const Icon(Icons.image_not_supported_outlined),
                title: const Text('Clear saved cover art'),
                onTap: () {
                  library.clearArtworkCache();
                  showMessage(context, 'Saved cover art cleared.');
                },
              ),
            ],
            const Divider(),
            const SettingsHeading('History'),
            SwitchListTile(
              title: const Text('Remember listening history'),
              value: store.rememberHistory,
              onChanged: (value) => runAudioAction(
                context,
                () => store.setRememberHistory(value),
              ),
            ),
            SwitchListTile(
              title: const Text('Count plays'),
              subtitle: const Text('For Most played and your recap.'),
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
              subtitle: store.recapYears.isEmpty && !store.countStatistics
                  ? const Text('Turn on Count plays to build your recap.')
                  : null,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openRecap(context),
            ),
            const ClearHistoryTile(HistoryKind.audio),
          ],
        ),
      ),
    );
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
