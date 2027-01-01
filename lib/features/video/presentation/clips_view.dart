import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../domain/clips.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'clip_cover.dart';
import 'clip_feed.dart';
import 'video_common.dart';
import 'video_list_view.dart';

/// Videos' Clips tab: short upright videos as a grid. A tap opens them full
/// screen, one swipe apart.
class ClipsView extends StatefulWidget {
  const ClipsView({super.key});

  @override
  State<ClipsView> createState() => _ClipsViewState();
}

class _ClipsViewState extends State<ClipsView> {
  /// The folder whose clips are shown, or null for all of them.
  String? _folder;

  /// Each folder's name, with the folder above it where two share a name.
  static Map<String, String> _folderNames(Iterable<String> paths) {
    List<String> parts(String path) =>
        path.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty).toList();
    final counts = <String?, int>{};
    for (final path in paths) {
      counts.update(parts(path).lastOrNull, (n) => n + 1, ifAbsent: () => 1);
    }
    return {
      for (final path in paths)
        path: switch (parts(path)) {
          [..., final above, final name] when counts[name]! > 1 =>
            '$above/$name',
          [..., final name] => name,
          _ => path,
        },
    };
  }

  void _pickFolder(Map<String, String> names, Map<String, int> counts) {
    unawaited(
      showVideoSheet<void>(
        context,
        title: 'Show clips from',
        children: (sheet) {
          Widget row(String? folder, String name, int count) => ListTile(
            leading: Icon(
              folder == null ? Icons.video_library_outlined : Icons.folder,
            ),
            title: Text(name),
            subtitle: Text(plural(count, 'clip')),
            selected: folder == _folder,
            onTap: () {
              Navigator.pop(sheet);
              if (mounted) setState(() => _folder = folder);
            },
          );
          final sorted = names.keys.toList()
            ..sort((a, b) => names[a]!.compareTo(names[b]!));
          return [
            row(null, 'All folders', counts.values.fold(0, (a, b) => a + b)),
            for (final folder in sorted)
              row(folder, names[folder]!, counts[folder]!),
          ];
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    final store = video.store;
    return ListenableBuilder(
      listenable: Listenable.merge([library, store]),
      builder: (context, _) {
        final all = clipsAmong(
          library.items,
          chosen: (reference) => store.record(reference)?.clip,
          camera: store.settings.cameraClips,
        );
        final counts = <String, int>{};
        for (final clip in all) {
          counts.update(folderPathOf(clip), (n) => n + 1, ifAbsent: () => 1);
        }
        final names = _folderNames(
          counts.keys.where((path) => path.isNotEmpty),
        );
        // A folder whose last clip went shows everything again.
        final chosen = names.containsKey(_folder) ? _folder : null;
        final clips = [
          for (final clip in all)
            if (chosen == null || folderPathOf(clip) == chosen) clip,
        ];
        final bar = Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.shuffle),
                label: const Text('Shuffle'),
                onPressed: clips.length < 2
                    ? null
                    : () => openClips(context, [...clips]..shuffle(), 0),
              ),
              FilterChip(
                label: const Text('Camera videos'),
                selected: store.settings.cameraClips,
                onSelected: (value) => unawaited(
                  runVideoAction(
                    context,
                    () => store.updateSettings({'cameraClips': value}),
                  ),
                ),
              ),
              Text(plural(clips.length, 'clip')),
              if (names.length > 1)
                ActionChip(
                  avatar: const Icon(Icons.folder_outlined, size: 18),
                  label: Text(chosen == null ? 'All folders' : names[chosen]!),
                  onPressed: () => _pickFolder(names, counts),
                ),
            ],
          ),
        );
        if (clips.isEmpty) {
          return ListView(
            children: [
              bar,
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  library.loading || library.readingDetails
                      ? 'Looking for clips…'
                      : 'Upright videos of up to 3 minutes appear here. To add '
                            'another one, choose “Show in Clips” in its menu.',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        }
        return CustomScrollView(
          key: const PageStorageKey('clips'),
          slivers: [
            SliverToBoxAdapter(child: bar),
            SliverPadding(
              padding: EdgeInsets.only(bottom: bottomOverlayClearance(context)),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 150,
                  mainAxisSpacing: 2,
                  crossAxisSpacing: 2,
                  childAspectRatio: 9 / 14,
                ),
                itemCount: clips.length,
                itemBuilder: (context, index) => _ClipTile(
                  key: ValueKey(clips[index].reference),
                  clip: clips[index],
                  onTap: () => openClips(context, clips, index),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ClipTile extends StatelessWidget {
  const _ClipTile({super.key, required this.clip, required this.onTap});

  final VideoItem clip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '${clip.title}, ${videoTime(clip.duration)}',
    child: Stack(
      fit: StackFit.expand,
      children: [
        ClipCover(clip: clip),
        Align(
          alignment: Alignment.bottomRight,
          child: ExcludeSemantics(child: ClipBadge(duration: clip.duration)),
        ),
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: () => unawaited(showVideoActions(context, clip)),
          ),
        ),
      ],
    ),
  );
}
