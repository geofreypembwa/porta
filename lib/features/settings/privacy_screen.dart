import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/audio_services.dart';
import '../documents/document_services.dart';
import '../haven/haven_scope.dart';
import '../images/image_services.dart';
import '../video/video_services.dart';
import '../library/browse_preferences.dart';
import 'settings_host.dart';
import '../../shared/messages.dart';

/// A kind of file that has history of its own.
enum HistoryKind {
  audio('Audio'),
  video('Video'),
  documents('Documents');

  const HistoryKind(this.label);

  final String label;
}

/// The one link on a kind of file's settings to clearing what is remembered
/// about it.
class ClearHistoryTile extends StatelessWidget {
  const ClearHistoryTile(this.kind, {super.key});

  final HistoryKind kind;

  @override
  Widget build(BuildContext context) => ListTile(
    key: const Key('clear-history'),
    leading: const Icon(Icons.delete_sweep_outlined),
    title: const Text('Clear history and data'),
    subtitle: const Text('Your files, Favorites and playlists are kept.'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => PrivacyScreen(kind: kind))),
  );
}

/// Saved history and data. Each thing is cleared on its own, with the number
/// of items affected, and never touches an original file. With a [kind] only
/// that kind's are shown; without one, everything, which needs the [host].
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key, this.host, this.kind})
    : assert(host != null || kind != null);

  final SettingsHost? host;
  final HistoryKind? kind;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final video = VideoScope.of(context);
    final documents = DocumentScope.of(context);
    final images = ImageScope.of(context);
    final host = this.host;
    final library = host?.library;
    bool shows(HistoryKind of) => kind == null || kind == of;
    int count() =>
        audio.recentSearches.length +
        video.recentSearches.length +
        (host?.searchHistory?.entries.length ?? 0);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          kind == null ? 'History & data' : '${kind!.label} history and data',
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          ?library,
          audio.store,
          video.store,
          documents.store,
          images.store,
          ?host?.searchHistory,
          BrowsePreferences.shared,
        ]),
        builder: (context, _) {
          final searches = count();
          return ListView(
            padding: EdgeInsets.only(
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              if (library != null) ...[
                const ListTile(
                  leading: Icon(Icons.shield_outlined),
                  title: Text('Everything stays on this device'),
                  subtitle: Text(
                    'PORTA has no account, ads or analytics, and previews local files without using the network. Online features, such as looking up lyrics, are off unless you turn them on in Settings. All files access, if you allow it in Android, is used only to find and open your files on this device. Clearing data here never deletes your original files, Favorites, collections or playlists.',
                  ),
                ),
                if (HavenScope.of(context) case final haven?)
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Files in Haven'),
                    subtitle: Text(
                      haven.lock.onComputer
                          ? 'Haven keeps files encrypted in PORTA’s own storage, '
                                'behind your Haven PIN. If you lose both the PIN '
                                'and the recovery code they are lost. PORTA’s '
                                'Favorites and history may still name a file you '
                                'moved in. They are never backed up. Nothing on '
                                'this page changes them.'
                          : 'Haven keeps files in PORTA’s own storage, behind your '
                                'Haven PIN. Other apps cannot open them on a normal phone. '
                                'They are not encrypted: someone with root access could '
                                'read them. They are never backed up, and uninstalling '
                                'PORTA or clearing its data in Android deletes them. '
                                'Nothing on this page changes them.',
                    ),
                  ),
                const _Section('Recent files'),
                SwitchListTile(
                  title: const Text('Keep recent files'),
                  subtitle: const Text(
                    'Turning this off also clears recent history.',
                  ),
                  value: library.rememberRecent,
                  onChanged: (value) async {
                    try {
                      await library.clearRecent(remember: value);
                    } on Exception {
                      if (context.mounted) {
                        showMessage(
                          context,
                          'Couldn’t save this setting. Try again.',
                        );
                      }
                    }
                  },
                ),
                _Item(
                  title: 'Clear recent files',
                  detail: '${library.recent.length} files',
                  empty: library.recent.isEmpty,
                  message:
                      'The Recent list is emptied. Files stay where they are.',
                  run: () => library.clearRecent(),
                ),
              ] else
                const ListTile(
                  leading: Icon(Icons.shield_outlined),
                  title: Text(
                    'Clearing data here never deletes your files, Favorites, collections or playlists.',
                  ),
                ),
              if (shows(HistoryKind.audio)) ...[
                const _Section('Audio'),
                _Item(
                  title: 'Clear listening history',
                  detail: '${audio.store.history.length} entries',
                  empty: audio.store.history.isEmpty,
                  message: 'Recently played is emptied.',
                  run: audio.store.clearHistory,
                ),
                _Item(
                  title: 'Clear play counts',
                  detail: 'Most played',
                  message: 'Every play count is reset.',
                  run: () async => audio.store.clearStatistics(),
                ),
                _Item(
                  title: 'Clear the music queue',
                  detail: '${audio.controller.queue.length} songs',
                  empty: !audio.controller.active,
                  message: 'Playback stops and the queue is forgotten.',
                  run: audio.controller.stop,
                ),
                _Item(
                  title: 'Clear saved positions',
                  detail: '${audio.store.savedPositionCount} saved',
                  empty: audio.store.savedPositionCount == 0,
                  message: 'Long recordings start from the beginning.',
                  run: audio.store.clearPositions,
                ),
                _Item(
                  title: 'Clear audio bookmarks',
                  detail: '${audio.store.bookmarkCount} bookmarks',
                  empty: audio.store.bookmarkCount == 0,
                  message: 'Every bookmark in a recording is removed.',
                  run: audio.store.clearBookmarks,
                ),
                _Item(
                  title: 'Clear artwork cache',
                  detail: 'Re-read when needed',
                  message: 'Cover art is read again from your files.',
                  run: () async => audio.loadedLibrary?.clearArtworkCache(),
                ),
                _Item(
                  title: 'Clear history and statistics',
                  detail: 'Recently played and Most played',
                  message: 'Recently played is emptied and every play count is reset.',
                  run: () async {
                    await audio.store.clearHistory();
                    audio.store.clearStatistics();
                  },
                ),
                if (audio.store.overrideCount > 0)
                  _Item(
                    title: 'Reset edited track details',
                    detail:
                        '${audio.store.overrideCount} edited in PORTA. Files were never changed.',
                    message:
                        'Every track shows the details from its file again.',
                    run: () async {
                      await audio.store.clearOverrides();
                      audio.loadedLibrary?.refreshOverrides();
                    },
                  ),
                if (kind == HistoryKind.audio)
                  _Item(
                    title: 'Clear search history',
                    detail:
                        '${audio.recentSearches.length} searches this session',
                    empty: audio.recentSearches.isEmpty,
                    message: 'Recent searches in Audio are forgotten.',
                    run: () async => audio.recentSearches.clear(),
                  ),
              ],
              if (shows(HistoryKind.video)) ...[
                const _Section('Video'),
                _Item(
                  title: 'Clear watch history',
                  detail: '${video.store.history.length} entries',
                  empty: video.store.history.isEmpty,
                  message: 'Recently watched is emptied.',
                  run: video.store.clearHistory,
                ),
                _Item(
                  title: 'Clear view counts',
                  detail: 'Most watched',
                  message: 'Every watch count is reset.',
                  run: () async => video.store.clearViewCounts(),
                ),
                _Item(
                  title: 'Clear saved positions',
                  detail: '${video.store.positions.length} saved',
                  empty: video.store.positions.isEmpty,
                  message: 'Continue watching is emptied.',
                  run: video.store.clearPositions,
                ),
                _Item(
                  title: 'Clear video bookmarks',
                  detail: '${video.store.bookmarkCount} bookmarks',
                  empty: video.store.bookmarkCount == 0,
                  message: 'Every bookmark in a video is removed.',
                  run: video.store.clearBookmarks,
                ),
                _Item(
                  title: 'Clear thumbnails',
                  detail: 'Made again when needed',
                  message: 'Cached video thumbnails are deleted.',
                  run: () => video.platform.clearThumbnails(),
                ),
                if (kind == HistoryKind.video)
                  _Item(
                    title: 'Clear search history',
                    detail:
                        '${video.recentSearches.length} searches this session',
                    empty: video.recentSearches.isEmpty,
                    message: 'Recent searches in Videos are forgotten.',
                    run: () async => video.recentSearches.clear(),
                  ),
              ],
              if (shows(HistoryKind.documents)) ...[
                const _Section('Documents'),
                _Item(
                  title: 'Clear Recently opened',
                  detail: '${documents.store.history.length} entries',
                  empty: documents.store.history.isEmpty,
                  message: 'The Documents history is emptied.',
                  run: documents.store.clearHistory,
                ),
                _Item(
                  title: 'Clear reading positions',
                  detail: '${documents.store.positionCount} saved',
                  empty: documents.store.positionCount == 0,
                  message: 'Continue reading is emptied.',
                  run: documents.store.clearPositions,
                ),
                _Item(
                  title: 'Clear document bookmarks',
                  detail: '${documents.store.bookmarkCount} bookmarks',
                  empty: documents.store.bookmarkCount == 0,
                  message: 'Every document bookmark is removed.',
                  run: documents.store.clearBookmarks,
                ),
              ],
              if (host != null) ...[
                const _Section('Browse, images and search'),
                _Item(
                  title: 'Reset Browse view',
                  detail: 'Sort order and list or grid',
                  message: 'Browse returns to Name order in a list.',
                  run: () async => BrowsePreferences.shared.reset(),
                ),
                _Item(
                  title: 'Reset image lists',
                  detail: 'Sort order and thumbnails',
                  message: 'Every image list returns to its default view.',
                  run: images.store.resetPreferences,
                ),
                _Item(
                  title: 'Clear search history',
                  detail: '$searches searches this session',
                  empty: searches == 0,
                  message: 'Recent searches are forgotten.',
                  run: () async {
                    audio.recentSearches.clear();
                    video.recentSearches.clear();
                    host.searchHistory?.clear();
                  },
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 22, 16, 4),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

class _Item extends StatelessWidget {
  const _Item({
    required this.title,
    required this.detail,
    required this.message,
    required this.run,
    this.empty = false,
  });

  final String title;
  final String detail;
  final String message;
  final bool empty;
  final Future<void> Function() run;

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: !empty,
    title: Text(title),
    subtitle: Text(empty ? 'Nothing to clear' : detail),
    trailing: const Icon(Icons.delete_sweep_outlined),
    onTap: empty
        ? null
        : () async {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (dialog) => AlertDialog(
                title: Text('$title?'),
                content: Text(message),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Clear'),
                  ),
                ],
              ),
            );
            if (confirmed != true || !context.mounted) return;
            final messenger = ScaffoldMessenger.of(context);
            try {
              await run();
              messenger.say('Cleared.');
            } on Exception {
              messenger.say('PORTA couldn’t clear this. Try again.');
            }
          },
  );
}
