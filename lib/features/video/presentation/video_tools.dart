import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../shared/file_labels.dart'
    show folderTitle, isInFolder, sizeLabel;
import '../../../shared/messages.dart';
import '../../haven/haven.dart';
import '../../haven/haven_lock.dart';
import '../../haven/haven_scope.dart';
import '../domain/cleanup.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_collections.dart';
import 'video_common.dart';
import 'video_list_view.dart';

void _open(BuildContext context, Widget screen) => unawaited(
  Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen)),
);

/// Videos' tools, listed under Collections.
List<Widget> videoToolTiles(BuildContext context) => [
  for (final (icon, label, screen) in const <(IconData, String, Widget)>[
    (Icons.insights_outlined, 'Watch recap', WatchRecapScreen()),
    (Icons.cleaning_services_outlined, 'Clean up videos', VideoCleanupScreen()),
    (Icons.child_care_outlined, 'Kids view', KidsSetupScreen()),
  ])
    ListTile(
      leading: Icon(icon),
      title: Text(label),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(context, screen),
    ),
];

String watchedLabel(Duration time) => time.inSeconds < 60
    ? 'under 1 min'
    : time.inMinutes < 60
    ? '${time.inMinutes} min'
    : '${time.inHours} h ${time.inMinutes % 60} min';

class WatchRecapScreen extends StatefulWidget {
  const WatchRecapScreen({super.key});

  @override
  State<WatchRecapScreen> createState() => _WatchRecapScreenState();
}

class _WatchRecapScreenState extends State<WatchRecapScreen> {
  int _span = 7;

  @override
  Widget build(BuildContext context) {
    final store = VideoScope.of(context).store;
    return VideoPage(
      title: 'Watch recap',
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final totals = store.watchTotals(_span, DateTime.now());
          final all = totals.fold(Duration.zero, (sum, e) => sum + e.$2);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final (span, label) in const [
                    (7, 'Week'),
                    (30, 'Month'),
                    (365, 'Year'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _span == span,
                      onSelected: (_) => setState(() => _span = span),
                    ),
                ],
              ),
              if (totals.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    store.settings.recordHistory
                        ? 'Nothing watched in this time.'
                        : 'Watch history is off, so nothing is counted.',
                  ),
                )
              else ...[
                ListTile(
                  title: Text(
                    watchedLabel(all),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  subtitle: Text('watched · ${plural(totals.length, 'video')}'),
                ),
                for (final (title, time) in totals.take(20))
                  ListTile(
                    title: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(watchedLabel(time)),
                  ),
              ],
              const Text('Counted on this device only.'),
            ],
          );
        },
      ),
    );
  }
}

class VideoCleanupScreen extends StatefulWidget {
  const VideoCleanupScreen({super.key});

  @override
  State<VideoCleanupScreen> createState() => _VideoCleanupScreenState();
}

class _VideoCleanupScreenState extends State<VideoCleanupScreen> {
  final _chosen = <Uri>{};

  /// Reading lengths again takes a moment, in which a second tap would ask
  /// twice.
  bool _binning = false;

  Future<void> _bin(
    List<VideoItem> chosen,
    List<List<VideoItem>> copies,
    List<VideoItem> broken,
  ) async {
    if (_binning) return;
    _binning = true;
    try {
      await _binOnce(chosen, copies, broken);
    } finally {
      _binning = false;
    }
  }

  Future<void> _binOnce(
    List<VideoItem> chosen,
    List<List<VideoItem>> copies,
    List<VideoItem> broken,
  ) async {
    if (takesEveryCopy(copies, _chosen)) {
      showMessage(context, 'Keep at least one of each set of copies.');
      return;
    }
    // A length of nothing may only be what was read before the file was
    // whole, so it is read again.
    final platform = VideoScope.of(context).platform;
    final playable = <Uri>{};
    for (final item in chosen) {
      if (item.details.byteLength == 0 || !broken.contains(item)) continue;
      final length = (await platform.details(item.reference))?.duration;
      if (length != null && length > Duration.zero) {
        playable.add(item.reference);
      }
    }
    if (!mounted) return;
    if (playable.isNotEmpty) {
      setState(() => _chosen.removeAll(playable));
      showMessage(
        context,
        '${plural(playable.length, 'video')} can be read after all and '
        '${playable.length == 1 ? 'was' : 'were'} left alone.',
      );
      return;
    }
    if (await deleteVideos(context, chosen, binOnly: true) && mounted) {
      setState(_chosen.clear);
    }
  }

  @override
  Widget build(BuildContext context) => videoLibraryBuilder(context, (
    context,
    library,
  ) {
    final store = VideoScope.of(context).store;
    final items = library.items;
    final total = items.fold(
      0,
      (sum, item) => sum + (item.details.byteLength ?? 0),
    );
    final copies = likelyDuplicates(items);
    final broken = brokenVideos(items);
    final sections = <(String, List<VideoItem>)>[
      for (final (index, group) in copies.indexed)
        ('Likely copies, set ${index + 1}: keep at least one', group),
      (
        'Watched, not opened for 90 days',
        watchedAndOld(
          items,
          watched: (item) =>
              store.watchState(item.reference) == WatchState.watched,
          lastWatched: (item) => store.record(item.reference)?.lastWatched,
          now: DateTime.now(),
        ),
      ),
      ('Empty or without a length', broken),
    ];
    final chosen = [
      for (final item in items)
        if (_chosen.contains(item.reference)) item,
    ];
    return VideoPage(
      title: 'Clean up videos',
      actions: [
        TextButton(
          onPressed: chosen.isEmpty
              ? null
              : () => unawaited(_bin(chosen, copies, broken)),
          child: Text(
            chosen.isEmpty ? 'Move to bin' : 'Move to bin (${chosen.length})',
          ),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ListTile(
            title: Text('${sizeLabel(total)} in videos'),
            subtitle: Text(plural(items.length, 'video')),
          ),
          for (final (folder, bytes) in spaceByFolder(items).take(5))
            ListTile(
              dense: true,
              leading: const Icon(Icons.folder_outlined),
              title: Text(
                folder.isEmpty ? 'Saved in PORTA' : folderTitle(folder),
              ),
              trailing: Text(sizeLabel(bytes)),
            ),
          for (final (name, found) in sections) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(name, style: Theme.of(context).textTheme.titleMedium),
            ),
            if (found.isEmpty) const ListTile(title: Text('None found.')),
            for (final item in found)
              CheckboxListTile(
                value: _chosen.contains(item.reference),
                title: Text(
                  item.filename,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${sizeLabel(item.details.byteLength ?? 0)} · '
                  '${item.folder ?? ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onChanged: (on) => setState(
                  () => on == true
                      ? _chosen.add(item.reference)
                      : _chosen.remove(item.reference),
                ),
              ),
          ],
        ],
      ),
    );
  });
}

/// What Kids view shows: chosen videos, and everything in chosen folders.
List<VideoItem> kidsItems(VideoServices video, Iterable<VideoItem> items) {
  final folders = video.store.settings.kidsFolders;
  final videos = video.store.settings.kidsVideos.toSet();
  return [
    for (final item in items)
      if (videos.contains('${item.reference}') ||
          (item.reference.isScheme('file') &&
              folders.any(
                (folder) => isInFolder(item.reference.toFilePath(), folder),
              )))
        item,
  ];
}

class KidsSetupScreen extends StatelessWidget {
  const KidsSetupScreen({super.key});

  @override
  Widget build(BuildContext context) => videoLibraryBuilder(context, (
    context,
    library,
  ) {
    final video = VideoScope.of(context);
    final store = video.store;
    final settings = store.settings;
    final haven = HavenScope.of(context);
    final locked = haven != null && haven.lock.exists;
    final count = kidsItems(video, library.items).length;
    return VideoPage(
      title: 'Kids view',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
        children: [
          const ListTile(
            title: Text(
              'Only the videos you choose, to play and nothing else. Add them '
              'from a video’s or a folder’s menu. Leaving needs your Haven PIN.',
            ),
          ),
          for (final folder in settings.kidsFolders)
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(folderTitle(folder)),
              trailing: IconButton(
                tooltip: 'Take out of Kids view',
                icon: const Icon(Icons.close),
                onPressed: () => runVideoAction(
                  context,
                  () => store.setKidsFolder(folder, false),
                ),
              ),
            ),
          for (final reference in settings.kidsVideos.where(
            (reference) => !store.isAway(Uri.parse(reference)),
          ))
            ListTile(
              leading: const Icon(Icons.movie_outlined),
              title: Text(
                Uri.tryParse(reference)?.pathSegments.lastOrNull ?? 'Video',
              ),
              trailing: IconButton(
                tooltip: 'Take out of Kids view',
                icon: const Icon(Icons.close),
                onPressed: () => runVideoAction(
                  context,
                  () => store.setKidsVideo(reference, false),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: FilledButton(
              onPressed: !locked || count == 0
                  ? null
                  : () => unawaited(
                      Navigator.of(context, rootNavigator: true).push<void>(
                        MaterialPageRoute(
                          builder: (_) => KidsScreen(haven: haven),
                        ),
                      ),
                    ),
              child: Text('Start with ${plural(count, 'video')}'),
            ),
          ),
          if (!locked)
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: Text(
                haven == null
                    ? 'Kids view needs Haven, which PORTA has only on Android '
                          'for now.'
                    : 'Set up Haven first: its PIN is how you get out.',
              ),
            ),
        ],
      ),
    );
  });
}

/// The locked view: a wall of the chosen videos. No menus, sharing or delete.
class KidsScreen extends StatefulWidget {
  const KidsScreen({super.key, required this.haven});

  final Haven haven;

  @override
  State<KidsScreen> createState() => _KidsScreenState();
}

class _KidsScreenState extends State<KidsScreen> {
  Haven get haven => widget.haven;

  @override
  void initState() {
    super.initState();
    // A video still playing would float over this view and open the full
    // player, which leads out of it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(VideoScope.of(context).playback.stop());
    });
  }

  Future<void> _leave(BuildContext context) async {
    var pin = '';
    final entered = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Leave Kids view'),
        content: TextField(
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Haven PIN'),
          onChanged: (value) => pin = value,
          onSubmitted: (value) => Navigator.pop(dialog, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, pin),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (entered == null || !context.mounted) return;
    final result = await haven.lock.confirmPin(entered);
    if (!context.mounted) return;
    switch (result) {
      case PinResult.opened:
        // A plain pop is what PopScope lets through for this button.
        Navigator.of(context).pop();
      case PinResult.wrong:
        showMessage(context, 'That PIN is not right.');
      case PinResult.waiting:
        showMessage(context, 'Too many tries. Wait a while.');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) unawaited(_leave(context));
    },
    child: videoLibraryBuilder(context, (context, library) {
      final video = VideoScope.of(context);
      final items = kidsItems(video, library.items);
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('Kids view'),
          actions: [
            IconButton(
              tooltip: 'Leave Kids view',
              icon: const Icon(Icons.lock_outline),
              onPressed: () => unawaited(_leave(context)),
            ),
          ],
        ),
        body: GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 260,
            mainAxisExtent: 190,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) => InkWell(
            onTap: () => unawaited(
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => KidsPlayer(items: items, start: index),
                ),
              ),
            ),
            child: Column(
              children: [
                VideoThumbnail(item: items[index], width: 240),
                Text(
                  items[index].title,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      );
    }),
  );
}

/// A player with nothing but the picture, play or pause, and Back.
class KidsPlayer extends StatefulWidget {
  const KidsPlayer({super.key, required this.items, required this.start});

  final List<VideoItem> items;
  final int start;

  @override
  State<KidsPlayer> createState() => _KidsPlayerState();
}

class _KidsPlayerState extends State<KidsPlayer> {
  late final _playback = VideoScope.of(context).playback;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        _playback.playItems(
          widget.items,
          start: widget.start,
          // Nothing watched here counts as the person's own.
          casual: true,
        ),
      );
    });
  }

  @override
  void dispose() {
    unawaited(_playback.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _playback,
        builder: (context, _) {
          final surface = _playback.session?.surface;
          final playing = _playback.state.playing;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (surface != null)
                Video(
                  key: ObjectKey(surface),
                  controller: surface,
                  controls: NoVideoControls,
                ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () =>
                    unawaited(playing ? _playback.pause() : _playback.play()),
                child: Center(
                  child: playing
                      ? null
                      : const Icon(
                          Icons.play_circle_fill,
                          size: 96,
                          color: Colors.white70,
                          semanticLabel: 'Play',
                        ),
                ),
              ),
              Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  tooltip: 'Back to Kids view',
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
