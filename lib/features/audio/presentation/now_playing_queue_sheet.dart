import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import 'audio_common.dart';
import 'queue_screen.dart';

class QueueSheetBody extends StatefulWidget {
  const QueueSheetBody({
    super.key,
    required this.onDone,
    required this.onDragBy,
    required this.onDragEnd,
    required this.progress,
    required this.sheetHeight,
  });

  final VoidCallback onDone;
  final ValueChanged<double> onDragBy;
  final ValueChanged<double> onDragEnd;
  final Animation<double> progress;
  final double sheetHeight;

  @override
  State<QueueSheetBody> createState() => QueueSheetBodyState();
}

class QueueSheetBodyState extends State<QueueSheetBody> {
  final ScrollController _scroll = ScrollController();
  VelocityTracker _velocity = VelocityTracker.withKind(PointerDeviceKind.touch);
  bool _pointerDown = false;
  bool _movedSheet = false;

  bool get _isFull => widget.progress.value >= 0.999;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // The Queue sheet has two detents (half and full). Below full, raw pointer
  // travel drives its height so one continuous swipe expands it and any
  // remaining travel scrolls the list. Once full, the list scrolls natively
  // and only a downward drag at the very top shrinks the sheet again.
  void _onPointerDown(PointerDownEvent event) {
    _pointerDown = true;
    _movedSheet = false;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointerDown) return;
    // Sampled so releasing a short swipe can be resolved by its speed: a quick
    // flick advances a detent even when the finger barely travelled.
    _velocity.addPosition(event.timeStamp, event.position);
    final dy = event.delta.dy;
    if (dy == 0) return;
    if (!_isFull) {
      final before = widget.progress.value;
      widget.onDragBy(dy);
      _movedSheet = true;
      final after = widget.progress.value;
      if (dy < 0 && after > before && after >= 0.999) {
        // Reached the full detent mid-swipe: hand the leftover upward travel
        // to the list so the same gesture keeps scrolling.
        final consumed = (after - before) * widget.sheetHeight;
        final leftover = -dy - consumed;
        if (leftover > 0) _scrollBy(-leftover);
      }
      return;
    }
    if (dy > 0 && (!_scroll.hasClients || _scroll.offset <= 0.0)) {
      widget.onDragBy(dy);
      _movedSheet = true;
    }
  }

  void _onPointerEnd(PointerEvent event) {
    if (!_pointerDown) return;
    _pointerDown = false;
    if (!_movedSheet) return;
    _movedSheet = false;
    final velocityDy = _velocity.getVelocity().pixelsPerSecond.dy;
    _velocity = VelocityTracker.withKind(PointerDeviceKind.touch);
    widget.onDragEnd(velocityDy);
  }

  void _scrollBy(double delta) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final next = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (next != position.pixels) _scroll.jumpTo(next);
  }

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
        final palette = PortaPalette.of(context);
        final subtitle = (sourceLabel != null && sourceLabel.isNotEmpty)
            ? 'Playing $sourceLabel'
            : upcomingCount > 0
            ? 'Up next · ${countLabel(upcomingCount, 'track')}'
            : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragUpdate: (details) =>
                  widget.onDragBy(details.delta.dy),
              onVerticalDragEnd: (details) =>
                  widget.onDragEnd(details.primaryVelocity ?? 0),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Queue',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: controller.shuffle
                          ? 'Restore original order'
                          : 'Shuffle queue',
                      isSelected: controller.shuffle,
                      icon: const Icon(Icons.shuffle_rounded, size: 21),
                      selectedIcon: Icon(
                        Icons.shuffle_on_outlined,
                        size: 21,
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
                      onCleared: widget.onDone,
                    ),
                    IconButton(
                      tooltip: 'Close queue',
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      onPressed: widget.onDone,
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Listener(
                onPointerDown: _onPointerDown,
                onPointerMove: _onPointerMove,
                onPointerUp: _onPointerEnd,
                onPointerCancel: _onPointerEnd,
                child: QueueListContent(
                  compact: true,
                  onCurrentTapped: widget.onDone,
                  scrollController: _scroll,
                  physics: _isFull
                      ? const ClampingScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
