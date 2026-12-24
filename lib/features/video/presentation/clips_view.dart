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
class ClipsView extends StatelessWidget {
  const ClipsView({super.key});

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    final store = video.store;
    return ListenableBuilder(
      listenable: Listenable.merge([library, store]),
      builder: (context, _) {
        final clips = clipsAmong(
          library.items,
          chosen: (reference) => store.record(reference)?.clip,
          camera: store.settings.cameraClips,
        );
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
