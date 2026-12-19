import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../../shared/porta_page_route.dart';
import '../../media/play_queue.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';

Future<void> openQueue(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const QueueScreen()));

/// Confirms and clears the active queue, calling [onCleared] afterwards.
Future<void> confirmAndClearQueue(
  BuildContext context,
  AudioController controller, {
  VoidCallback? onCleared,
}) async {
  final confirmed = await confirmAudioAction(
    context,
    title: 'Clear the queue?',
    message: 'Playback stops and the queue is emptied. Your files and playlists are not changed.',
    confirm: 'Clear and stop',
  );
  if (!confirmed) return;
  await controller.stop();
  onCleared?.call();
}

/// Shared overflow options menu for both [QueueScreen] and the pull-up Queue sheet.
Widget buildQueueOptionsMenu({
  required BuildContext context,
  required AudioServices audio,
  required bool hasUpcoming,
  required bool enabled,
  VoidCallback? onCleared,
}) => PopupMenuButton<String>(
  tooltip: 'Queue options',
  enabled: enabled,
  onSelected: (value) =>
      _handleQueueMenuAction(context, audio, value, onCleared: onCleared),
  itemBuilder: (_) => [
    const PopupMenuItem(value: 'save', child: Text('Save as playlist')),
    PopupMenuItem(
      value: 'upcoming',
      enabled: hasUpcoming,
      child: const Text('Clear upcoming tracks'),
    ),
    const PopupMenuItem(value: 'all', child: Text('Clear queue')),
  ],
);

Future<void> _handleQueueMenuAction(
  BuildContext context,
  AudioServices audio,
  String value, {
  VoidCallback? onCleared,
}) async {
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
      await confirmAndClearQueue(context, controller, onCleared: onCleared);
  }
}

/// The single playing queue, shared with the mini-player, Now Playing and
/// the Android media session.
class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.queue.entries;
        final upcomingCount = controller.queue.upcoming.length;
        final sourceLabel = controller.queue.sourceLabel?.trim();
        final colors = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back to Now Playing',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: () => Navigator.maybePop(context),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Queue'),
                if (sourceLabel != null && sourceLabel.isNotEmpty)
                  Text(
                    'Playing $sourceLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            actions: [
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
              buildQueueOptionsMenu(
                context: context,
                audio: audio,
                hasUpcoming: upcomingCount > 0,
                enabled: entries.isNotEmpty,
                onCleared: () {
                  if (context.mounted) Navigator.maybePop(context);
                },
              ),
            ],
          ),
          body: QueueListContent(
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
    this.physics,
  });

  final bool compact;
  final VoidCallback? onCurrentTapped;
  final ScrollController? scrollController;
  final ScrollPhysics? physics;

  @override
  State<QueueListContent> createState() => _QueueListContentState();
}

class _QueueListContentState extends State<QueueListContent> {
  final _ownScroll = ScrollController();
  final _lyricsRequested = <Uri>{};
  AudioController? _controller;
  AudioLibrary? _library;
  int? _lastCurrentId;
  final _currentKey = GlobalKey();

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

  /// Glides the list back to the top, where the song that just started sits
  /// (pinned) with what follows it right under.
  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    final instant = MediaQuery.disableAnimationsOf(context);
    if (instant) {
      _scroll.jumpTo(0);
      return;
    }
    unawaited(
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      ),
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

  Widget _proxyDecorator(Widget child, int index, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final elev = lerpDouble(
          0,
          6,
          Curves.easeInOut.transform(animation.value),
        )!;
        return Material(
          elevation: elev,
          color: Colors.transparent,
          child: child,
        );
      },
      child: child,
    );
  }

  Widget _buildUpcomingRow({
    required BuildContext context,
    required AudioController controller,
    required AudioServices audio,
    required QueueEntry<AudioTrack> entry,
    required int actualIndex,
    required int reorderIndex,
  }) {
    final colors = Theme.of(context).colorScheme;
    final track = audio.loadedLibrary?.resolve(entry.track) ?? entry.track;
    final unavailable = controller.unavailable(entry.id);
    final lyrics = audio.loadedLibrary?.hasLyrics(track);

    return Material(
      key: ValueKey(entry.id),
      type: MaterialType.transparency,
      child: Dismissible(
        key: ValueKey('dismiss-${entry.id}'),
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
        onDismissed: (_) => unawaited(controller.removeAt(actualIndex)),
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 10, 0),
          visualDensity: VisualDensity.compact,
          leading: AudioArtwork(track: track, size: 44, radius: 6),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: unavailable
                ? TextStyle(color: colors.onSurfaceVariant)
                : null,
          ),
          subtitle: Row(
            children: [
              if (track.isVideo) ...[
                const MusicVideoBadge(),
                const SizedBox(width: 6),
              ],
              if (lyrics == true) ...[
                const LyricsBadge(),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  unavailable ? 'Unavailable · ${track.artist}' : track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          onTap: () {
            unawaited(controller.jumpTo(actualIndex));
            _scrollToTop();
          },
          trailing: ReorderableDragStartListener(
            index: reorderIndex,
            child: Semantics(
              label: 'Reorder ${track.title}',
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(Icons.drag_handle, color: colors.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _contextSectionLabel(PlayQueue<AudioTrack> queue) {
    final source = queue.sourceLabel?.trim();
    if (queue.shuffled) {
      return (source == null || source.isEmpty)
          ? 'Shuffling from queue:'
          : 'Shuffling from: $source';
    }
    return (source == null || source.isEmpty)
        ? 'Up next'
        : 'Playing from: $source';
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 100) return const SizedBox.shrink();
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
            final currentLyrics = currentTrack == null
                ? null
                : audio.loadedLibrary?.hasLyrics(currentTrack);
            final id = current?.id;
            if (id != _lastCurrentId) {
              _lastCurrentId = id;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => scrollToCurrent(),
              );
            }
            if (entries.isEmpty || currentTrack == null) {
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

            final startIndex = queue.index + 1;
            final upcoming = startIndex < entries.length
                ? entries.sublist(startIndex)
                : const <QueueEntry<AudioTrack>>[];
            final splitCount = queue.queuedNextCount.clamp(0, upcoming.length);
            final bottomPad =
                20.0 +
                (widget.compact ? 0 : MediaQuery.paddingOf(context).bottom);
            final contextLabel = _contextSectionLabel(queue);

            final Widget listArea;
            if (upcoming.isEmpty) {
              listArea = Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No upcoming tracks. Use Play next or Add to queue from any track list.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                ),
              );
            } else if (splitCount == 0) {
              listArea = Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _QueueSectionHeader(
                      text: contextLabel,
                      shuffledIcon: queue.shuffled,
                    ),
                    Expanded(
                      child: ReorderableListView.builder(
                        scrollController: _scroll,
                        physics: widget.physics,
                        buildDefaultDragHandles: false,
                        padding: EdgeInsets.only(bottom: bottomPad),
                        itemCount: upcoming.length,
                        onReorderItem: (from, to) =>
                            controller.move(startIndex + from, startIndex + to),
                        itemBuilder: (context, index) => _buildUpcomingRow(
                          context: context,
                          controller: controller,
                          audio: audio,
                          entry: upcoming[index],
                          actualIndex: startIndex + index,
                          reorderIndex: index,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            } else {
              final contextCount = upcoming.length - splitCount;
              listArea = Expanded(
                child: CustomScrollView(
                  controller: _scroll,
                  physics: widget.physics,
                  slivers: [
                    SliverToBoxAdapter(
                      child: _QueueSectionHeader(
                        text: 'Next in queue',
                        onClear: controller.clearNextQueued,
                      ),
                    ),
                    SliverReorderableList(
                      itemCount: splitCount,
                      proxyDecorator: _proxyDecorator,
                      onReorderItem: (from, to) =>
                          controller.move(startIndex + from, startIndex + to),
                      itemBuilder: (context, index) => _buildUpcomingRow(
                        context: context,
                        controller: controller,
                        audio: audio,
                        entry: upcoming[index],
                        actualIndex: startIndex + index,
                        reorderIndex: index,
                      ),
                    ),
                    if (contextCount > 0) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: _QueueSectionHeader(
                            text: contextLabel,
                            shuffledIcon: queue.shuffled,
                          ),
                        ),
                      ),
                      SliverReorderableList(
                        itemCount: contextCount,
                        proxyDecorator: _proxyDecorator,
                        onReorderItem: (from, to) => controller.move(
                          startIndex + splitCount + from,
                          startIndex + splitCount + to,
                        ),
                        itemBuilder: (context, index) => _buildUpcomingRow(
                          context: context,
                          controller: controller,
                          audio: audio,
                          entry: upcoming[splitCount + index],
                          actualIndex: startIndex + splitCount + index,
                          reorderIndex: index,
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(child: SizedBox(height: bottomPad)),
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // A new song slides up into the pinned row as the list moves.
                AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.4),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: _PinnedCurrentRow(
                    key: ValueKey(current?.id),
                    controller: controller,
                    track: currentTrack,
                    hasLyrics: currentLyrics == true,
                    onTap:
                        widget.onCurrentTapped ??
                        () => Navigator.maybePop(context),
                  ),
                ),
                listArea,
              ],
            );
          },
        );
      },
    );
  }
}

class _QueueSectionHeader extends StatelessWidget {
  const _QueueSectionHeader({
    required this.text,
    this.shuffledIcon = false,
    this.onClear,
  });

  final String text;
  final bool shuffledIcon;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 16, 4),
      child: Row(
        children: [
          if (shuffledIcon) ...[
            Icon(Icons.shuffle_rounded, size: 15, color: colors.primary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (onClear != null)
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onClear,
              child: const Text('Clear', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

class _PinnedCurrentRow extends StatelessWidget {
  const _PinnedCurrentRow({
    super.key,
    required this.controller,
    required this.track,
    required this.hasLyrics,
    required this.onTap,
  });

  final AudioController controller;
  final AudioTrack track;
  final bool hasLyrics;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: 'Now playing: ${controller.title}, ${controller.artist}',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 16, 10),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AudioArtwork(track: track, size: 46, radius: 6),
                  Positioned(
                    left: 3,
                    bottom: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: _EqualiserBars(
                          playing: controller.playing,
                          size: 12,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            controller.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (track.isVideo) ...[
                          const MusicVideoBadge(),
                          const SizedBox(width: 6),
                        ],
                        if (hasLyrics) ...[
                          const LyricsBadge(),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            controller.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: colors.onSurface,
                  foregroundColor: colors.surface,
                  fixedSize: const Size.square(38),
                  padding: EdgeInsets.zero,
                ),
                tooltip: controller.playing ? 'Pause' : 'Play',
                icon: Icon(
                  controller.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  size: 22,
                ),
                onPressed: controller.togglePlay,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Equaliser-bars marker used as the current-track indicator on the queue's
/// pinned cover (Lark-style). Static heights avoid a continuously running
/// animation that would prevent widget tests from settling.
class _EqualiserBars extends StatelessWidget {
  const _EqualiserBars({required this.playing, this.size = 12});

  final bool playing;
  final double size;

  @override
  Widget build(BuildContext context) {
    final heights = playing
        ? const <double>[0.4, 0.9, 0.6]
        : const <double>[0.35, 0.35, 0.35];
    return SizedBox(
      width: size,
      height: size,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final h in heights)
            Container(
              width: size / 5,
              height: size * h,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(size / 10),
              ),
            ),
        ],
      ),
    );
  }
}
