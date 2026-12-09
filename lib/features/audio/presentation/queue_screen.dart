import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/porta_page_route.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';

Future<void> openQueue(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const QueueScreen()));

/// The single playing queue, shared with the mini-player, Now Playing and
/// the Android media session.
class QueueScreen extends StatefulWidget {
  const QueueScreen({super.key});

  @override
  State<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends State<QueueScreen> {
  final _contentKey = GlobalKey<_QueueListContentState>();

  Future<void> _clearQueue(BuildContext context, AudioController controller) async {
    final confirmed = await confirmAudioAction(
      context,
      title: 'Clear the queue?',
      message: 'Playback stops and the queue is emptied. Your files and playlists are not changed.',
      confirm: 'Clear and stop',
    );
    if (!confirmed) return;
    await controller.stop();
    if (context.mounted) Navigator.maybePop(context);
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
        await _clearQueue(context, controller);
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.queue.entries;
        final colors = Theme.of(context).colorScheme;
        final current = controller.queue.current;
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back to Now Playing',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: () => Navigator.maybePop(context),
            ),
            title: const Text('Queue'),
            actions: [
              IconButton(
                tooltip: 'Jump to current track',
                icon: const Icon(Icons.my_location),
                onPressed: current == null
                    ? null
                    : () => _contentKey.currentState?.scrollToCurrent(),
              ),
              IconButton(
                tooltip: 'Clear queue',
                icon: const Icon(Icons.clear_all),
                onPressed: entries.isEmpty
                    ? null
                    : () => _clearQueue(context, controller),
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
                onPressed: entries.isEmpty
                    ? null
                    : () => controller.setShuffle(!controller.shuffle),
              ),
              PopupMenuButton<String>(
                tooltip: 'Queue options',
                enabled: entries.isNotEmpty,
                onSelected: (value) => _menu(context, audio, value),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'save', child: Text('Save as playlist')),
                  PopupMenuItem(
                    value: 'upcoming',
                    child: Text('Clear upcoming tracks'),
                  ),
                  PopupMenuItem(value: 'all', child: Text('Clear queue')),
                ],
              ),
            ],
          ),
          body: QueueListContent(
            key: _contentKey,
            onCurrentTapped: () => Navigator.maybePop(context),
          ),
        );
      },
    );
  }
}

/// Shared reorderable queue list used by both [QueueScreen] and the pull-up
/// queue sheet in Now Playing.
class QueueListContent extends StatefulWidget {
  const QueueListContent({
    super.key,
    this.compact = false,
    this.onCurrentTapped,
    this.scrollController,
  });

  final bool compact;
  final VoidCallback? onCurrentTapped;
  final ScrollController? scrollController;

  @override
  State<QueueListContent> createState() => _QueueListContentState();
}

class _QueueListContentState extends State<QueueListContent> {
  final _ownScroll = ScrollController();
  final _currentKey = GlobalKey();
  final _lyricsRequested = <Uri>{};
  AudioController? _controller;
  AudioLibrary? _library;
  int? _lastCurrentId;

  ScrollController get _scroll => widget.scrollController ?? _ownScroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final audio = AudioScope.of(context);
    if (!identical(audio.controller, _controller)) {
      _controller?.removeListener(_changed);
      _controller = audio.controller;
      _controller!.addListener(_changed);
    }
    _library = audio.loadedLibrary;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkLyrics();
    });
  }

  @override
  void dispose() {
    _controller?.removeListener(_changed);
    _ownScroll.dispose();
    super.dispose();
  }

  void _changed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _checkLyrics();
      final id = _controller?.queue.current?.id;
      if (id != _lastCurrentId) {
        _lastCurrentId = id;
        scrollToCurrent();
      }
    });
  }

  void _checkLyrics() {
    final library = _library;
    final controller = _controller;
    if (library == null || controller == null) return;
    final pending = <Uri, AudioTrack>{};
    for (final entry in controller.queue.entries) {
      final reference = entry.track.reference;
      if (_lyricsRequested.contains(reference) ||
          library.hasLyrics(entry.track) != null) {
        continue;
      }
      _lyricsRequested.add(reference);
      pending[reference] = entry.track;
    }
    if (pending.isEmpty) return;
    unawaited(
      library.ensureLyricsFor(pending.values).whenComplete(() {
        for (final reference in pending.keys) {
          _lyricsRequested.remove(reference);
        }
      }),
    );
  }

  void scrollToCurrent() {
    final target = _currentKey.currentContext;
    if (target == null || !mounted) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        alignment: 0.25,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 260),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final queue = controller.queue;
        final entries = queue.entries;
        final colors = Theme.of(context).colorScheme;
        final current = queue.current;
        final currentTrack = current == null
            ? null
            : audio.loadedLibrary?.resolve(current.track) ?? current.track;
        final id = current?.id;
        if (id != _lastCurrentId) {
          _lastCurrentId = id;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => scrollToCurrent(),
          );
        }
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
            if (!widget.compact && currentTrack != null)
              _NowPlayingHeader(
                controller: controller,
                track: currentTrack,
                onTap:
                    widget.onCurrentTapped ?? () => Navigator.maybePop(context),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.compact ? 4 : 20,
                widget.compact ? 0 : 8,
                widget.compact ? 4 : 20,
                8,
              ),
              child: Text(
                'Track ${queue.index + 1} of ${entries.length}',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                scrollController: _scroll,
                buildDefaultDragHandles: false,
                padding: EdgeInsets.only(
                  bottom: 24 +
                      (widget.compact ? 0 : MediaQuery.paddingOf(context).bottom),
                ),
                itemCount: entries.length,
                onReorderItem: controller.move,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final isCurrent = index == queue.index;
                  final played = index < queue.index;
                  final track =
                      audio.loadedLibrary?.resolve(entry.track) ?? entry.track;
                  final unavailable = controller.unavailable(entry.id);
                  final lyrics = audio.loadedLibrary?.hasLyrics(track);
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
                    child: Container(
                      key: isCurrent ? _currentKey : null,
                      child: ListTile(
                        contentPadding: widget.compact
                            ? const EdgeInsets.symmetric(horizontal: 8)
                            : null,
                        selected: isCurrent,
                        selectedTileColor: colors.primaryContainer.withValues(
                          alpha: 0.35,
                        ),
                        leading: AudioArtwork(track: track, size: 44),
                        title: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: played || unavailable
                              ? TextStyle(color: colors.onSurfaceVariant)
                              : null,
                        ),
                        subtitle: Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (track.isVideo) const MusicVideoBadge(),
                            if (lyrics == true) const LyricsBadge(),
                            Text(
                              [
                                if (isCurrent) 'Now playing',
                                if (unavailable) 'Unavailable',
                                track.artist,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                        onTap: () => isCurrent
                            ? (widget.onCurrentTapped?.call())
                            : controller.jumpTo(index),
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
}

class _NowPlayingHeader extends StatelessWidget {
  const _NowPlayingHeader({
    required this.controller,
    required this.track,
    required this.onTap,
  });

  final AudioController controller;
  final AudioTrack track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final state = controller.state;
    final total = state.duration.inMilliseconds;
    final value = total <= 0
        ? null
        : (state.position.inMilliseconds / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    AudioArtwork(track: track, size: 52, radius: 10),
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
                    IconButton.filledTonal(
                      tooltip: controller.playing ? 'Pause' : 'Play',
                      icon: Icon(
                        controller.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      onPressed: controller.togglePlay,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    minHeight: 3,
                    value: value ?? 0,
                    semanticsLabel: 'Playback position',
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      durationLabel(state.position),
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      total <= 0 ? '—' : durationLabel(state.duration),
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
