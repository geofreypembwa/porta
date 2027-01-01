import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/scroll_peek.dart';
import '../../device_library/device_library.dart' show StorageVolumeKind;
import '../audio_services.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import 'mini_player.dart';
import 'track_list_view.dart';
import '../../../shared/messages.dart';

/// One folder in the folder pager: a music folder, or the songs kept only in
/// PORTA.
class FolderPage {
  const FolderPage({
    required this.key,
    required this.label,
    required this.where,
    required this.tracks,
    this.kind,
  });

  /// Stays the same while the folder does, so a page keeps its place.
  final String key;
  final String label;

  /// "Internal storage · Music/LoFi".
  final String where;
  final List<AudioTrack> tracks;
  final StorageVolumeKind? kind;
}

/// The key of the page for songs kept only in PORTA.
const savedFolderKey = 'saved-in-porta';

/// Every folder, storage by storage, in the order the Folders list shows them,
/// then the songs kept only in PORTA.
List<FolderPage> buildFolderPages(
  List<AudioStorageFolderSection> sections,
  Iterable<AudioTrack> allTracks,
) {
  final named = <String, int>{};
  for (final section in sections) {
    for (final folder in section.folders) {
      named.update(folder.name, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final pages = <FolderPage>[
    for (final section in sections)
      for (final folder in section.folders)
        FolderPage(
          key: folder.path,
          // Two folders with one name say which storage each is on.
          label: named[folder.name]! > 1
              ? '${folder.name} (${section.label})'
              : folder.name,
          where: '${section.label} · ${folder.relativePath}',
          tracks: folder.tracks,
          kind: sections.length > 1 ? section.kind : null,
        ),
  ];
  final saved = [
    for (final track in allTracks)
      if (track.folder == null) track,
  ];
  if (saved.isNotEmpty) {
    pages.add(
      FolderPage(
        key: savedFolderKey,
        label: 'Saved in PORTA',
        where: 'Saved in PORTA',
        tracks: saved,
      ),
    );
  }
  return pages;
}

/// Opens the folder with [key] and lets the listener sweep to the others.
Future<void> openFolderPager(BuildContext context, String key) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => AudioFoldersScreen(initialKey: key)),
    );

/// A folder's songs, with the other folders in a strip above. Swiping the
/// list, or the strip, moves to the next folder, like the tabs of a file app.
class AudioFoldersScreen extends StatefulWidget {
  const AudioFoldersScreen({super.key, required this.initialKey});

  final String initialKey;

  @override
  State<AudioFoldersScreen> createState() => _AudioFoldersScreenState();
}

class _AudioFoldersScreenState extends State<AudioFoldersScreen>
    with TickerProviderStateMixin {
  TabController? _controller;
  List<FolderPage> _pages = const [];

  /// Follows the library: a scan can add or remove folders while this is open.
  /// The folder being looked at stays chosen while it exists.
  void _sync(List<FolderPage> pages) {
    final old = _controller;
    final keep = old == null || _pages.isEmpty
        ? widget.initialKey
        : _pages[old.index.clamp(0, _pages.length - 1)].key;
    final same =
        old != null &&
        [for (final page in pages) page.key].join('\n') ==
            [for (final page in _pages) page.key].join('\n');
    _pages = pages;
    if (same) return;
    old?.dispose();
    if (pages.isEmpty) {
      _controller = null;
      return;
    }
    final index = pages.indexWhere((page) => page.key == keep);
    _controller = TabController(
      length: pages.length,
      vsync: this,
      initialIndex: index < 0 ? 0 : index,
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      libraryBuilder(context, (context, library) {
        _sync(buildFolderPages(library.storageFolders, library.tracks));
        final controller = _controller;
        final colors = Theme.of(context).colorScheme;
        if (controller == null) {
          return const AudioPage(
            title: 'Folders',
            body: ListNotice('No music folders found.'),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('Folders'),
            actions: [_FolderActions(controller: controller, pages: _pages)],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(44),
              child: ScrollPeek(
                peekId: 'audio-folders',
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TabBar(
                    controller: controller,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    dividerColor: colors.outlineVariant,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 16),
                    tabs: [
                      for (final page in _pages)
                        Tab(
                          height: 44,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (page.kind == StorageVolumeKind.sdCard ||
                                  page.kind == StorageVolumeKind.connected) ...[
                                Icon(
                                  page.kind == StorageVolumeKind.sdCard
                                      ? Icons.sd_card_outlined
                                      : Icons.usb_outlined,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(page.label),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          body: SafeArea(
            bottom: false,
            child: TabBarView(
              controller: controller,
              children: [
                for (final page in _pages)
                  TrackListView(
                    key: ValueKey(page.key),
                    storageKey: 'folder-tab:${page.key}',
                    sortKey: 'folder-detail',
                    queueSourceLabel: page.label,
                    tracks: page.tracks,
                    emptyMessage: 'No music files remain in this folder.',
                    header: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text(
                        page.where,
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                    onOpenAlbum: (track) => openAlbumOf(context, track),
                    onOpenArtist: (track) => openArtistOf(context, track),
                  ),
              ],
            ),
          ),
          bottomNavigationBar: const MiniPlayer(),
        );
      });
}

/// Add the folder being looked at to the queue or a playlist.
class _FolderActions extends StatelessWidget {
  const _FolderActions({required this.controller, required this.pages});

  final TabController controller;
  final List<FolderPage> pages;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final tracks = pages[controller.index.clamp(0, pages.length - 1)].tracks;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Add folder to queue',
            icon: const Icon(Icons.queue_music),
            onPressed: tracks.isEmpty
                ? null
                : () {
                    unawaited(
                      AudioScope.of(context).controller.addToQueue(tracks),
                    );
                    showMessage(context, 'Added to queue.');
                  },
          ),
          IconButton(
            tooltip: 'Add folder to playlist',
            icon: const Icon(Icons.playlist_add),
            onPressed: tracks.isEmpty
                ? null
                : () => addToPlaylist(context, tracks),
          ),
        ],
      );
    },
  );
}
