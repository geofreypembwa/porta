import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/video_library.dart';
import '../data/video_store.dart';
import '../video_services.dart';
import 'video_common.dart';
import 'video_sheets.dart' show showSubtitleStyleSheet;
import 'video_workspace.dart' show addVideoFolder;
import '../../../shared/messages.dart';
import '../../../shared/settings_heading.dart';

/// Video settings. Every option changes real behavior, and clearing data
/// never deletes videos, Favorites, playlists or PORTA's Recent files.
class VideoSettingsScreen extends StatelessWidget {
  const VideoSettingsScreen({super.key, this.onDeviceSettings});

  final VoidCallback? onDeviceSettings;

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final store = video.store;
    final library = video.loadedLibrary;
    return Scaffold(
      appBar: AppBar(title: const Text('Video settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, ?library]),
        builder: (context, _) {
          final settings = store.settings;
          Future<void> set(String key, Object? value) =>
              runVideoAction(context, () => store.updateSettings({key: value}));
          Widget toggle(
            String key,
            String title,
            bool value, {
            String? subtitle,
          }) => SwitchListTile(
            title: Text(title),
            subtitle: subtitle == null ? null : Text(subtitle),
            value: value,
            onChanged: (next) => set(key, next),
          );
          Widget choice<T>(
            String title,
            T value,
            List<(T, String)> options,
            ValueChanged<T> onChanged,
          ) {
            // Long options get a line of their own, so the title keeps its
            // room on a narrow screen.
            final long = options.any((option) => option.$2.length > 8);
            final menu = DropdownButton<T>(
              value: value,
              isExpanded: long,
              onChanged: (next) {
                if (next != null) onChanged(next);
              },
              items: [
                for (final (option, label) in options)
                  DropdownMenuItem(
                    value: option,
                    child: Text(label, overflow: TextOverflow.ellipsis),
                  ),
              ],
            );
            return ListTile(
              title: Text(title),
              subtitle: long ? menu : null,
              trailing: long ? null : menu,
            );
          }

          return ListView(
            padding: EdgeInsets.only(
              bottom: 32 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              const SettingsHeading('Playback'),
              choice<ResumeMode>(
                'When a video was left part-way',
                settings.resume,
                [for (final mode in ResumeMode.values) (mode, mode.label)],
                (mode) => set('resume', mode.name),
              ),
              toggle(
                'clipsUp',
                'Swipe clips up and down',
                settings.clipsUp,
                subtitle: 'Off: swipe clips sideways.',
              ),
              toggle(
                'clipAutoNext',
                'Play the next clip automatically',
                settings.clipAutoNext,
                subtitle: 'Off: each clip repeats until you swipe.',
              ),
              toggle(
                'countdown',
                'Countdown before the next video',
                settings.countdown,
                subtitle: 'In the full player, 5 seconds you can cancel.',
              ),
              toggle(
                'autoplay',
                'Play the next video automatically',
                settings.autoplay,
                subtitle: 'Playlists, Play all and Shuffle always continue. With this off, a single video stops at the end.',
              ),
              toggle(
                'miniFloating',
                'Floating video window',
                settings.miniFloating,
                subtitle: 'Drag it anywhere in PORTA and pinch to resize. Off: a bar at the bottom.',
              ),
              toggle(
                'skipIntro',
                'Offer to skip intros',
                settings.skipIntro,
                subtitle: 'In series. Mark where a season’s intro starts and ends in the player’s More panel; a chapter named Intro works by itself.',
              ),
              for (final folder in settings.hiddenFolders)
                ListTile(
                  title: Text('Hidden folder: ${folder.split('/').last}'),
                  subtitle: Text(
                    folder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: TextButton(
                    onPressed: () => unawaited(() async {
                      await video.store.setFolderHidden(folder, false);
                      await video.loadedLibrary?.reload();
                    }()),
                    child: const Text('Show'),
                  ),
                ),
              choice<int>('Skip back', settings.seekBack, [
                for (final s in const [5, 10, 15, 30]) (s, '$s s'),
              ], (value) => set('seekBack', value)),
              choice<int>('Skip forward', settings.seekForward, [
                for (final s in const [5, 10, 15, 30, 60]) (s, '$s s'),
              ], (value) => set('seekForward', value)),
              toggle(
                'keepScreenOn',
                'Keep the screen on while playing',
                settings.keepScreenOn,
              ),
              choice<String>(
                'When you leave PORTA',
                settings.backgroundPlay
                    ? 'audio'
                    : settings.autoPip && video.platform.android
                    ? 'popup'
                    : 'pause',
                [
                  if (video.platform.android) ('popup', 'Pop-up'),
                  ('audio', 'Audio only'),
                  ('pause', 'Pause'),
                ],
                (value) => unawaited(
                  runVideoAction(
                    context,
                    () => store.updateSettings({
                      'autoPip': value == 'popup',
                      'backgroundPlay': value == 'audio',
                    }),
                  ),
                ),
              ),
              const SettingsHeading('Player'),
              choice<int>('Hide controls after', settings.controlsTimeout, [
                (0, 'Never'),
                (3, '3 s'),
                (5, '5 s'),
                (10, '10 s'),
              ], (value) => set('controlsTimeout', value)),
              toggle(
                'doubleTapSeek',
                'Double-tap the sides',
                settings.doubleTapSeek,
              ),
              choice<bool>(
                'A double-tap on a side',
                settings.doubleTapNext,
                const [(false, 'Skips seconds'), (true, 'Changes video')],
                (value) => set('doubleTapNext', value),
              ),
              toggle('swipeSeek', 'Swipe sideways to seek', settings.swipeSeek),
              choice<double>(
                'Swipe sensitivity',
                settings.gestureSensitivity,
                const [
                  (0.5, 'Low'),
                  (1.0, 'Normal'),
                  (1.5, 'High'),
                  (2.0, 'Very high'),
                ],
                (value) => set('gestureSensitivity', value),
              ),
              toggle(
                'swapGestureSides',
                'Swap the volume and brightness sides',
                settings.swapGestureSides,
              ),
              if (video.platform.android)
                toggle(
                  'brightnessGesture',
                  'Swipe for brightness',
                  settings.brightnessGesture,
                  subtitle:
                      'Changes the screen brightness for the player only.',
                ),
              toggle(
                'volumeGesture',
                'Swipe for volume',
                settings.volumeGesture,
                subtitle:
                    'Changes PORTA’s volume, never above your system volume.',
              ),
              toggle('pinchZoom', 'Pinch to zoom', settings.pinchZoom),
              const SettingsHeading('Subtitles and audio'),
              toggle(
                'autoSubtitles',
                'Load matching subtitle files',
                settings.autoSubtitles,
                subtitle: 'Uses an .srt, .vtt, .ass or .ssa file named like the video in the same folder.',
              ),
              ListTile(
                title: const Text('Preferred subtitle language'),
                subtitle: Text(
                  settings.subtitleLanguage.isEmpty
                      ? 'None'
                      : settings.subtitleLanguage,
                ),
                onTap: () => _language(
                  context,
                  'subtitleLanguage',
                  settings.subtitleLanguage,
                ),
              ),
              ListTile(
                title: const Text('Preferred audio language'),
                subtitle: Text(
                  settings.audioLanguage.isEmpty
                      ? 'None'
                      : settings.audioLanguage,
                ),
                onTap: () =>
                    _language(context, 'audioLanguage', settings.audioLanguage),
              ),
              ListTile(
                title: const Text('Subtitle appearance'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showSubtitleStyleSheet(context),
              ),
              toggle(
                'resumeAudioAfterVideo',
                'Resume music after a video',
                settings.resumeAudioAfterVideo,
                subtitle: 'When a video paused Audio, Audio continues after the video closes.',
              ),
              const SettingsHeading('Decoding'),
              choice<DecoderMode>('Video decoding', settings.decoder, [
                for (final mode in DecoderMode.values) (mode, mode.label),
              ], (mode) => set('decoder', mode.name)),
              const ListTile(
                dense: true,
                title: Text(
                  'Automatic uses hardware when the engine considers it safe. If hardware decoding fails, PORTA tries software once and tells you. Software decoding can use more battery. Changes apply to the next video.',
                ),
              ),
              const SettingsHeading('Library'),
              if (library != null)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Refresh library'),
                  subtitle: Text(
                    library.loading
                        ? 'Refreshing…'
                        : '${plural(library.items.length, 'video')} known',
                  ),
                  onTap: library.loading ? null : library.refresh,
                ),
              if (library?.source == VideoLibrarySource.videoFolders) ...[
                for (final folder in store.videoFolders)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(folder),
                    trailing: IconButton(
                      tooltip: 'Remove folder from library',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: () async {
                        if (await runVideoAction(
                          context,
                          () => store.removeVideoFolder(folder),
                        )) {
                          await library?.reload();
                        }
                      },
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: const Text('Add video folder'),
                  subtitle: const Text('Files stay where they are.'),
                  onTap: () => addVideoFolder(context),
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
              if (library != null)
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Refresh video details'),
                  subtitle: const Text(
                    'Reads durations and resolutions again. Keeps history, titles and bookmarks.',
                  ),
                  onTap: library.refreshMetadata,
                ),
              if (video.platform.thumbnailsSupported) ...[
                toggle('thumbnails', 'Show thumbnails', settings.thumbnails),
                ListTile(
                  leading: const Icon(Icons.image_not_supported_outlined),
                  title: const Text('Clear thumbnails'),
                  subtitle: const Text(
                    'They are made again when shown. Videos are not changed.',
                  ),
                  onTap: () async {
                    await video.platform.clearThumbnails();
                    if (context.mounted) {
                      showMessage(context, 'Thumbnails cleared.');
                    }
                  },
                ),
              ],
              const SettingsHeading('Privacy and data'),
              toggle(
                'recordHistory',
                'Record watch history and views',
                settings.recordHistory,
                subtitle: 'Recently watched and Most watched. Stored only on this device.',
              ),
              toggle(
                'continueRow',
                'Show Continue watching',
                settings.continueRow,
                subtitle:
                    'Above the lists here. Home is set in Continue settings.',
              ),
              toggle(
                'savePositions',
                'Remember where videos were left',
                settings.savePositions,
                subtitle: 'Continue watching and resume. Separate from watch history.',
              ),
              _clear(
                context,
                'Clear watch history',
                'Recently watched is cleared.',
                store.clearHistory,
              ),
              _clear(
                context,
                'Clear view counts',
                'Most watched starts again.',
                () async => store.clearViewCounts(),
              ),
              _clear(
                context,
                'Clear saved positions',
                'Continue watching is emptied.',
                store.clearPositions,
              ),
              ListTile(
                leading: const Icon(Icons.search_off),
                title: const Text('Clear search history'),
                onTap: () {
                  video.recentSearches.clear();
                  showMessage(context, 'Search history cleared.');
                },
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  'Clearing data here never deletes videos, Favorites, playlists, bookmarks or PORTA’s Recent files.',
                ),
              ),
              const SettingsHeading('About playback'),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Text(
                  'PORTA plays video with the libmpv engine. What plays depends on the codec and your device, not just the file extension. Subtitles: SRT and WebVTT files, and text subtitle tracks inside videos. Styled ASS/SSA tracks show as plain text; image-based subtitles (PGS, VobSub) are not shown. Full container metadata is read on Android (MP4 and MOV duration is also read on desktop); offline thumbnails work on Android and desktop.',
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _clear(
    BuildContext context,
    String title,
    String message,
    Future<void> Function() action,
  ) => ListTile(
    leading: const Icon(Icons.delete_sweep_outlined),
    title: Text(title),
    onTap: () async {
      if (await confirmVideoAction(
            context,
            title: '$title?',
            message: message,
            confirm: 'Clear',
          ) &&
          context.mounted) {
        await runVideoAction(context, action, success: 'Cleared.');
      }
    },
  );

  Future<void> _language(
    BuildContext context,
    String key,
    String current,
  ) async {
    final store = VideoScope.of(context).store;
    final value = await askVideoText(
      context,
      title: 'Preferred language',
      label: 'Language code, such as en or sw (empty for none)',
      action: 'Save',
      initial: current,
      maxLength: 8,
    );
    if (value == null || !context.mounted) return;
    await runVideoAction(
      context,
      () => store.updateSettings({key: value.trim().toLowerCase()}),
    );
  }
}
