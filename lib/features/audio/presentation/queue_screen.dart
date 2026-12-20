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
  bool _positioned = false;

  /// Every row has this height, so a row's place in the list is its index times
  /// it, and the list can open with the playing song at the top without
  /// measuring anything.
  static const double _rowExtent = 60;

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
      if (mounted) _checkLyrics();
    });
  }

  /// Opens the list with the playing song at the top. On the standalone page
  /// the playing song is also pinned above the list, so the one after it is
  /// at the top there. Songs already played are above, one scroll away. After that the list never moves by itself: tapping a song
  /// only moves the highlight.
  void _positionOnce(int playingIndex) {
    if (_positioned) return;
    _positioned = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      position.jumpTo(
        ((playingIndex + (widget.compact ? 0 : 1)) * _rowExtent).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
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

  Widget _buildRow({
    required BuildContext context,
    required AudioController controller,
    required AudioServices audio,
    required QueueEntry<AudioTrack> entry,
    required int index,
    required int playingIndex,
    required int nextQueued,
  }) {
    final colors = Theme.of(context).colorScheme;
    final track = audio.loadedLibrary?.resolve(entry.track) ?? entry.track;
    final unavailable = controller.unavailable(entry.id);
    final lyrics = audio.loadedLibrary?.hasLyrics(track);
    final playing = index == playingIndex;
    final played = index < playingIndex;
    final queuedNext =
        index > playingIndex && index <= playingIndex + nextQueued;
    final dim = played || unavailable;

    final tile = ListTile(
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 10, 0),
      visualDensity: VisualDensity.compact,
      tileColor: playing ? colors.primary.withValues(alpha: 0.12) : null,
      leading: AudioArtwork(track: track, size: 44, radius: 6),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: playing
            ? TextStyle(color: colors.primary, fontWeight: FontWeight.w700)
            : dim
            ? TextStyle(color: colors.onSurfaceVariant)
            : null,
      ),
      subtitle: Row(
        children: [
          if (controller.stopAfterEntryId == entry.id) ...[
            Icon(Icons.stop_circle_outlined, size: 14, color: colors.primary),
            const SizedBox(width: 4),
            Text(
              'STOPS AFTER',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: colors.primary,
              ),
            ),
            const SizedBox(width: 6),
          ],
          if (queuedNext) ...[
            Text(
              'NEXT',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: colors.primary,
              ),
            ),
            const SizedBox(width: 6),
          ],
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
      // The playing song only highlights; any other song starts playing, and
      // the list stays exactly where it is.
      onTap: playing ? null : () => controller.jumpTo(index),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<String>(
            tooltip: 'Options for ${track.title}',
            icon: Icon(Icons.more_vert, color: colors.onSurfaceVariant),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'stop',
                onTap: () => controller.stopAfterEntry(entry.id),
                child: Text(
                  controller.stopAfterEntryId == entry.id
                      ? 'Do not stop after this track'
                      : 'Stop after this track',
                ),
              ),
            ],
          ),
          ReorderableDragStartListener(
            index: index,
            child: Semantics(
              label: 'Reorder ${track.title}',
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(Icons.drag_handle, color: colors.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
    );

    return Material(
      key: ValueKey(entry.id),
      type: MaterialType.transparency,
      child: playing
          ? tile
          : Dismissible(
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
              onDismissed: (_) => unawaited(controller.removeAt(index)),
              child: tile,
            ),
    );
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
            final current = queue.current;
            final currentTrack = current == null
                ? null
                : audio.loadedLibrary?.resolve(current.track) ?? current.track;
            final currentLyrics = currentTrack == null
                ? null
                : audio.loadedLibrary?.hasLyrics(currentTrack);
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

            final playingIndex = queue.index;
            final bottomPad =
                20.0 +
                (widget.compact ? 0 : MediaQuery.paddingOf(context).bottom);
            _positionOnce(playingIndex);

            // One list with every song in order: the ones already played above
            // (dimmed), the playing one highlighted where it is, and the rest
            // below. A tap changes the highlight, never the list.
            final Widget listArea = Expanded(
              child: ReorderableListView.builder(
                scrollController: _scroll,
                physics: widget.physics,
                buildDefaultDragHandles: false,
                itemExtent: _rowExtent,
                padding: EdgeInsets.only(bottom: bottomPad),
                itemCount: entries.length,
                onReorderItem: (from, to) => controller.move(from, to),
                proxyDecorator: _proxyDecorator,
                itemBuilder: (context, index) => _buildRow(
                  context: context,
                  controller: controller,
                  audio: audio,
                  entry: entries[index],
                  index: index,
                  playingIndex: playingIndex,
                  nextQueued: queue.queuedNextCount,
                ),
              ),
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // In the sheet the shrunk player card above already shows the
                // playing song, so the list only highlights it.
                if (!widget.compact)
                  _PinnedCurrentRow(
                    controller: controller,
                    track: currentTrack,
                    hasLyrics: currentLyrics == true,
                    onTap:
                        widget.onCurrentTapped ??
                        () => Navigator.maybePop(context),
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

class _PinnedCurrentRow extends StatelessWidget {
  const _PinnedCurrentRow({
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
