import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import 'audio_common.dart';

/// Slides the queue up over Now Playing. Dragging the grab handle or the
/// pinned header down dismisses it; the list itself scrolls, and its drag
/// handles reorder.
Future<void> openQueue(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  enableDrag: true,
  builder: (_) =>
      const FractionallySizedBox(heightFactor: 0.88, child: QueueSheet()),
);

/// The single playing queue, shared with the mini-player, Now Playing and
/// the Android media session.
class QueueSheet extends StatelessWidget {
  const QueueSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      // The queue changes far less often than the position, but both arrive
      // through the controller. Rows only depend on the queue and current id.
      listenable: controller,
      builder: (context, _) {
        final queue = controller.queue;
        final entries = queue.entries;
        final colors = Theme.of(context).colorScheme;
        final text = Theme.of(context).textTheme;
        if (entries.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'The queue is empty. Play something from Audio, or use Add to queue.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _CurrentTrack(),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text('Up next', style: text.titleMedium),
                        ),
                        Text(
                          'Track ${queue.index + 1} of ${entries.length}',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: controller.shuffle
                        ? 'Restore original order'
                        : 'Shuffle queue',
                    isSelected: controller.shuffle,
                    icon: const Icon(Icons.shuffle),
                    selectedIcon: Icon(
                      Icons.shuffle_on_outlined,
                      color: colors.primary,
                    ),
                    onPressed: () => controller.setShuffle(!controller.shuffle),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Queue options',
                    onSelected: (value) => _menu(context, audio, value),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'save',
                        child: Text('Save as playlist'),
                      ),
                      PopupMenuItem(
                        value: 'upcoming',
                        child: Text('Clear upcoming tracks'),
                      ),
                      PopupMenuItem(value: 'all', child: Text('Clear queue')),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: entries.length,
                // onReorderItem reports the final index, which is what the
                // queue expects.
                onReorderItem: controller.move,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final current = index == queue.index;
                  final played = index < queue.index;
                  final track =
                      audio.loadedLibrary?.resolve(entry.track) ?? entry.track;
                  final unavailable = controller.unavailable(entry.id);
                  return Dismissible(
                    key: ValueKey(entry.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: colors.errorContainer,
                      alignment: AlignmentDirectional.centerEnd,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Icon(
                        Icons.remove_circle_outline,
                        color: colors.onErrorContainer,
                      ),
                    ),
                    onDismissed: (_) => unawaited(controller.removeAt(index)),
                    child: ListTile(
                      selected: current,
                      selectedTileColor: colors.primaryContainer.withValues(
                        alpha: 0.35,
                      ),
                      leading: Stack(
                        alignment: Alignment.center,
                        children: [
                          AudioArtwork(track: track, size: 44),
                          // The playing row is marked by more than colour.
                          if (current)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: SizedBox.square(
                                dimension: 44,
                                child: Icon(
                                  controller.playing
                                      ? Icons.graphic_eq
                                      : Icons.pause,
                                  color: colors.primary,
                                ),
                              ),
                            ),
                        ],
                      ),
                      title: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: played || unavailable
                            ? TextStyle(color: colors.onSurfaceVariant)
                            : current
                            ? const TextStyle(fontWeight: FontWeight.w700)
                            : null,
                      ),
                      subtitle: Text(
                        [
                          if (current) 'Now playing',
                          if (unavailable) 'Unavailable',
                          track.artist,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => controller.jumpTo(index),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Remove ${track.title} from queue',
                            icon: const Icon(Icons.close),
                            onPressed: () => controller.removeAt(index),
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
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _menu(
    BuildContext context,
    AudioServices audio,
    String value,
  ) async {
    final controller = audio.controller;
    switch (value) {
      case 'save':
        final name = await askForText(
          context,
          title: 'Save queue as playlist',
          label: 'Playlist name',
          action: 'Save',
        );
        if (name == null || !context.mounted) return;
        final files = [
          for (final entry in controller.queue.entries)
            if (canFavorite(entry.track)) entry.track.libraryFile,
        ];
        await runAudioAction(
          context,
          () => audio.store.createPlaylist(name, files: files),
          success: 'Playlist saved.',
        );
      case 'upcoming':
        controller.clearUpcoming();
      case 'all':
        final confirmed = await confirmAudioAction(
          context,
          title: 'Clear the queue?',
          message: 'Playback stops and the queue is emptied. Your files and playlists are not changed.',
          confirm: 'Clear and stop',
        );
        if (confirmed) {
          await controller.stop();
          if (context.mounted) Navigator.maybePop(context);
        }
    }
  }
}

/// The pinned header: the playing track with its own play/pause, so the
/// queue can be managed without going back to Now Playing.
class _CurrentTrack extends StatelessWidget {
  const _CurrentTrack();

  @override
  Widget build(BuildContext context) {
    final controller = AudioScope.of(context).controller;
    // Listens itself: the parent passes a const instance, which Flutter does
    // not rebuild when the parent does.
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final controller = AudioScope.of(context).controller;
    final track = controller.track;
    final colors = Theme.of(context).colorScheme;
    if (track == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 12),
      child: Row(
        children: [
          AudioArtwork(track: track, size: 56),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  controller.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton.filled(
            tooltip: controller.playing ? 'Pause' : 'Play',
            iconSize: 28,
            icon: Icon(
              controller.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
            ),
            onPressed: controller.togglePlay,
          ),
        ],
      ),
    );
  }
}
