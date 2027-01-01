import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/file_labels.dart';
import '../../settings/privacy_screen.dart';
import '../data/video_library.dart';
import '../data/video_store.dart';
import '../video_services.dart';
import 'video_common.dart';
import 'video_sheets.dart' show showSubtitleStyleSheet;
import 'video_workspace.dart' show addVideoFolder;
import '../../../shared/messages.dart';
import '../../../shared/settings_heading.dart';

/// Video settings. Every option changes real behavior.
class VideoSettingsScreen extends StatelessWidget {
  const VideoSettingsScreen({super.key});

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
              const SettingsHeading('Playing'),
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
                subtitle: '5 seconds in the full player. You can cancel.',
              ),
              toggle(
                'autoplay',
                'Play the next video automatically',
                settings.autoplay,
                subtitle: 'Playlists, Play all and Shuffle always continue.',
              ),
              toggle(
                'skipIntro',
                'Offer to skip intros',
                settings.skipIntro,
                subtitle:
                    'For series. Mark the intro from the player’s More menu.',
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
              const SettingsHeading('Gestures and controls', minor: true),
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
                  subtitle: 'In the player only.',
                ),
              toggle(
                'volumeGesture',
                'Swipe for volume',
                settings.volumeGesture,
                subtitle: 'PORTA’s own volume, not the phone’s.',
              ),
              toggle('pinchZoom', 'Pinch to zoom', settings.pinchZoom),
              const SettingsHeading('Subtitles and audio', minor: true),
              toggle(
                'autoSubtitles',
                'Load matching subtitle files',
                settings.autoSubtitles,
                subtitle: 'With the video’s name, in the same folder.',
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
              ),
              const SettingsHeading('Decoding', minor: true),
              choice<DecoderMode>('Video decoding', settings.decoder, [
                for (final mode in DecoderMode.values) (mode, mode.label),
              ], (mode) => set('decoder', mode.name)),
              const ListTile(
                dense: true,
                title: Text(
                  'Keep Automatic unless a video plays badly. Changes apply to the '
                  'next video.',
                ),
              ),
              const SettingsHeading('Display'),
              toggle(
                'miniFloating',
                'Floating video window',
                settings.miniFloating,
                subtitle: 'Off: a bar at the bottom.',
              ),
              if (video.platform.thumbnailsSupported)
                toggle('thumbnails', 'Show thumbnails', settings.thumbnails),
              toggle(
                'continueRow',
                'Show Continue watching',
                settings.continueRow,
              ),
              const SettingsHeading('Library'),
              if (library != null)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Refresh library'),
                  subtitle: Text(
                    library.loading
                        ? 'Refreshing…'
                        : plural(library.items.length, 'video'),
                  ),
                  onTap: library.loading ? null : library.refresh,
                ),
              for (final folder in settings.hiddenFolders)
                ListTile(
                  title: Text('Hidden folder: ${folderTitle(folder)}'),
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
              if (library != null)
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Refresh video details'),
                  subtitle: const Text('History and bookmarks are kept.'),
                  onTap: library.refreshMetadata,
                ),
              if (video.platform.thumbnailsSupported) ...[
                ListTile(
                  leading: const Icon(Icons.image_not_supported_outlined),
                  title: const Text('Clear thumbnails'),
                  onTap: () async {
                    await video.platform.clearThumbnails();
                    if (context.mounted) {
                      showMessage(context, 'Thumbnails cleared.');
                    }
                  },
                ),
              ],
              const SettingsHeading('History'),
              toggle(
                'recordHistory',
                'Record watch history and views',
                settings.recordHistory,
                subtitle: 'For Recently watched and Most watched.',
              ),
              toggle(
                'savePositions',
                'Remember where videos were left',
                settings.savePositions,
                subtitle: 'For resume and Continue watching.',
              ),
              const ClearHistoryTile(HistoryKind.video),
            ],
          );
        },
      ),
    );
  }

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
