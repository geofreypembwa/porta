import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'now_playing_eq_sheet.dart';
import 'now_playing_lyrics_sheet.dart';
import 'now_playing_queue_sheet.dart';
import 'now_playing_scroll_handoff.dart';

/// Identifies which sheet is attached to the 3-zone pull-up bar in Now Playing.
enum NowPlayingSheetKind { eq, lyrics, queue }

/// Borderless bottom section of Now Playing: Equalizer on the left, Lyrics in
/// the centre and Queue on the right, sitting on the screen's own background.
///
/// Each destination handles both taps and independent upward drags, so one
/// gesture pulls up the chosen panel on its own, 1:1 from the bottom edge.
class NowPlayingPullUpBar extends StatelessWidget {
  const NowPlayingPullUpBar({
    super.key,
    required this.eqActive,
    required this.onTapZone,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.lyricsFuture,
    this.position = Duration.zero,
  });

  final bool eqActive;
  final ValueChanged<NowPlayingSheetKind> onTapZone;
  final void Function(NowPlayingSheetKind kind, DragStartDetails details)
  onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final Future<Lyrics?>? lyricsFuture;
  final Duration position;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    Widget wingZone({
      required String tooltip,
      required NowPlayingSheetKind kind,
      required double width,
      required AlignmentGeometry alignment,
      required EdgeInsetsGeometry padding,
      required Widget icon,
    }) => SizedBox(
      width: width,
      child: _PullZone(
        tooltip: tooltip,
        onTap: () => onTapZone(kind),
        onDragStart: (d) => onDragStart(kind, d),
        onDragUpdate: onDragUpdate,
        onDragEnd: onDragEnd,
        alignment: alignment,
        padding: padding,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: alignment,
          child: SizedBox(width: 44, child: Center(child: icon)),
        ),
      ),
    );

    Widget defaultLyricsLabel() => Text(
      'Lyrics',
      key: const ValueKey('lyrics-label'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleLarge?.copyWith(fontSize: 21),
    );

    Widget lyricsCenterContent() {
      final future = lyricsFuture;
      if (future == null) return defaultLyricsLabel();
      return FutureBuilder<Lyrics?>(
        future: future,
        builder: (context, snapshot) {
          final lyrics = snapshot.data;
          if (lyrics == null || lyrics.isEmpty) return defaultLyricsLabel();
          final (primary, secondary) = _lyricsPreviewLines(lyrics, position);
          if (primary.isEmpty) return defaultLyricsLabel();
          final activeIdx = lyrics.synced ? lyrics.lineAt(position) : -1;
          final isActive =
              !lyrics.synced ||
              (activeIdx >= 0 &&
                  lyrics.lines[activeIdx].text.trim().isNotEmpty);
          final primaryStyle = TextStyle(
            fontSize: 13,
            height: 1.25,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
            color: isActive
                ? palette.text
                : palette.text.withValues(alpha: 0.72),
          );
          final secondaryStyle = TextStyle(
            fontSize: 12,
            height: 1.2,
            fontWeight: FontWeight.w500,
            color: palette.text.withValues(alpha: 0.60),
          );
          final preview = secondary == null
              ? Text(
                  primary,
                  key: ValueKey('lyric-$primary'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: primaryStyle,
                )
              : Column(
                  key: ValueKey('lyric-$primary|$secondary'),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      primary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: primaryStyle,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      secondary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: secondaryStyle,
                    ),
                  ],
                );
          return AnimatedSwitcher(
            // Playback updates can arrive faster than a lyric transition.
            // Replacing atomically avoids old and new lines being painted on
            // top of each other in the compact player bar.
            duration: Duration.zero,
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: preview,
          );
        },
      );
    }

    // Three destinations, one line, no surface: the screen's own background
    // carries them, so nothing reads as a tray or a segmented control.
    // Equalizer and Queue extend to ~96dp outer wings (~half of the full wing
    // width) as tap/drag targets while keeping their visible icons and the
    // centered Lyrics label/preview at fixed bar height so lines never twitch
    // controls above.
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 64,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wingWidth = math.min(96.0, constraints.maxWidth * 0.28);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                wingZone(
                  tooltip: 'Equalizer',
                  kind: NowPlayingSheetKind.eq,
                  width: wingWidth,
                  alignment: AlignmentDirectional.centerStart,
                  padding: const EdgeInsetsDirectional.only(start: 14),
                  icon: Icon(
                    Icons.tune_rounded,
                    size: 23,
                    color: eqActive ? colors.primary : palette.muted,
                  ),
                ),
                Expanded(
                  child: _PullZone(
                    tooltip: 'Lyrics',
                    onTap: () => onTapZone(NowPlayingSheetKind.lyrics),
                    onDragStart: (d) =>
                        onDragStart(NowPlayingSheetKind.lyrics, d),
                    onDragUpdate: onDragUpdate,
                    onDragEnd: onDragEnd,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Center(child: lyricsCenterContent()),
                  ),
                ),
                wingZone(
                  tooltip: 'Queue',
                  kind: NowPlayingSheetKind.queue,
                  width: wingWidth,
                  alignment: AlignmentDirectional.centerEnd,
                  padding: const EdgeInsetsDirectional.only(end: 14),
                  icon: Icon(
                    Icons.queue_music_rounded,
                    size: 23,
                    color: palette.muted,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Extracts at least one and at most two non-empty lyric preview lines for
/// [position], preferring the active line plus the upcoming line when synced.
(String, String?) _lyricsPreviewLines(Lyrics lyrics, Duration position) {
  final lines = lyrics.lines;
  if (!lyrics.synced) {
    final nonEmpty = [
      for (final line in lines)
        if (line.text.trim().isNotEmpty) line.text.trim(),
    ];
    if (nonEmpty.isEmpty) return ('', null);
    return (nonEmpty[0], nonEmpty.length > 1 ? nonEmpty[1] : null);
  }
  final activeIdx = lyrics.lineAt(position);
  if (activeIdx >= 0 && lines[activeIdx].text.trim().isNotEmpty) {
    final primary = lines[activeIdx].text.trim();
    String? next;
    for (var i = activeIdx + 1; i < lines.length; i++) {
      final candidate = lines[i].text.trim();
      if (candidate.isNotEmpty) {
        next = candidate;
        break;
      }
    }
    return (primary, next);
  }
  final upcoming = <String>[];
  for (var i = math.max(0, activeIdx + 1); i < lines.length; i++) {
    final candidate = lines[i].text.trim();
    if (candidate.isNotEmpty) {
      upcoming.add(candidate);
      if (upcoming.length == 2) break;
    }
  }
  if (upcoming.isNotEmpty) {
    return (upcoming[0], upcoming.length > 1 ? upcoming[1] : null);
  }
  for (var i = lines.length - 1; i >= 0; i--) {
    final candidate = lines[i].text.trim();
    if (candidate.isNotEmpty) return (candidate, null);
  }
  return ('', null);
}

/// One destination in the bottom section: the whole area is both a tap target
/// and an upward drag target, so the panel can be pulled up from here.
class _PullZone extends StatelessWidget {
  const _PullZone({
    required this.tooltip,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.child,
    this.alignment = Alignment.center,
    this.padding = EdgeInsets.zero,
  });

  final String tooltip;
  final VoidCallback onTap;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final Widget child;
  final AlignmentGeometry alignment;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: onDragStart,
        onVerticalDragUpdate: onDragUpdate,
        onVerticalDragEnd: onDragEnd,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: padding,
            child: Align(alignment: alignment, child: child),
          ),
        ),
      ),
    ),
  );
}

/// Interactive pull-up sheet container anchored at the bottom of Now Playing,
/// tracking upward/downward drags 1:1 and dismissing cleanly on handle swipe
/// down or scrim tap.
class NowPlayingPullUpSheet extends StatelessWidget {
  const NowPlayingPullUpSheet({
    super.key,
    required this.kind,
    required this.progress,
    required this.track,
    required this.lyricsFuture,
    required this.onDismiss,
    required this.onDragBy,
    required this.onDragEnd,
    required this.onOpenSpeed,
    required this.onOpenSleep,
    required this.onOpenFullLyrics,
    required this.onAddOfflineLyrics,
    required this.onRemoveOfflineLyrics,
    required this.sleepSummary,
  });

  final NowPlayingSheetKind kind;

  /// Revealed fraction of the sheet's full height, 0 (closed) to 1 (full).
  /// Queue rests on its half detent instead of 1.
  final Animation<double> progress;
  final AudioTrack track;
  final Future<Lyrics?>? lyricsFuture;
  final VoidCallback onDismiss;

  /// Raw vertical drag travel in logical pixels; positive is downward.
  final ValueChanged<double> onDragBy;
  final ValueChanged<double> onDragEnd;
  final VoidCallback onOpenSpeed;
  final VoidCallback onOpenSleep;
  final VoidCallback onOpenFullLyrics;
  final VoidCallback onAddOfflineLyrics;
  final VoidCallback onRemoveOfflineLyrics;
  final String sleepSummary;

  /// Target sheet height for [kind], expanding Queue cleanly near full screen.
  static double maxHeightFor(BuildContext context, NowPlayingSheetKind kind) {
    final size = MediaQuery.sizeOf(context);
    if (kind != NowPlayingSheetKind.queue) {
      return size.height * 0.76;
    }
    final topInset = MediaQuery.viewPaddingOf(context).top;
    return (size.height - topInset - 10).clamp(260.0, size.height * 0.92);
  }

  /// Height of the Queue sheet's half detent: the resting position it opens
  /// to, leaving the dimmed Now Playing cover peeking above its rounded top.
  static double halfHeightFor(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final full = maxHeightFor(context, NowPlayingSheetKind.queue);
    return (size.height * 0.60).clamp(300.0, full * 0.86);
  }

  /// Revealed fraction of the full Queue height that is its half detent.
  static double halfProgressFor(BuildContext context) =>
      halfHeightFor(context) / maxHeightFor(context, NowPlayingSheetKind.queue);

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final maxSheetHeight = maxHeightFor(context, kind);
    final fullHeightSheet = kind == NowPlayingSheetKind.queue;

    final sheetCard = Material(
      color: palette.surface,
      elevation: 16,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        side: BorderSide(color: palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: fullHeightSheet ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onDismiss,
              onVerticalDragUpdate: (details) => onDragBy(details.delta.dy),
              onVerticalDragEnd: (details) =>
                  onDragEnd(details.primaryVelocity ?? 0),
              child: Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 6),
                child: Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
            ),
            if (fullHeightSheet)
              Expanded(
                child: QueueSheetBody(
                  onDone: onDismiss,
                  onDragBy: onDragBy,
                  onDragEnd: onDragEnd,
                  progress: progress,
                  sheetHeight: maxSheetHeight,
                ),
              )
            else
              Flexible(
                child: NowPlayingDestinationContent(
                  kind: kind,
                  track: track,
                  lyricsFuture: lyricsFuture,
                  onDone: onDismiss,
                  onOpenSpeed: onOpenSpeed,
                  onOpenSleep: onOpenSleep,
                  onOpenFullLyrics: onOpenFullLyrics,
                  onAddOfflineLyrics: onAddOfflineLyrics,
                  onRemoveOfflineLyrics: onRemoveOfflineLyrics,
                  sleepSummary: sleepSummary,
                  progress: progress,
                  sheetHeight: maxSheetHeight,
                  onDragBy: onDragBy,
                  onDragEnd: onDragEnd,
                ),
              ),
          ],
        ),
      ),
    );

    return AnimatedBuilder(
      animation: progress,
      builder: (context, _) {
        final clamped = progress.value.clamp(0.0, 1.0);
        // The scrim reaches full strength at the Queue half detent so the
        // cover behind it reads as dimmed, not half-faded.
        final scrim = fullHeightSheet
            ? (clamped / halfProgressFor(context).clamp(0.05, 1.0)).clamp(
                0.0,
                1.0,
              )
            : clamped;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDismiss,
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.42 * scrim),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: FractionalTranslation(
                translation: Offset(0, 1 - clamped),
                child: fullHeightSheet
                    ? SizedBox(height: maxSheetHeight, child: sheetCard)
                    : ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: maxSheetHeight),
                        child: sheetCard,
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class NowPlayingSheetHeader extends StatelessWidget {
  const NowPlayingSheetHeader({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.onDone,
    this.extraAction,
    this.trailing,
  });

  final String eyebrow;
  final String title;
  final VoidCallback onDone;
  final Widget? extraAction;

  /// Shown in place of the Done button, for a destination that has its own
  /// action there (Lyrics puts its options menu in that spot).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                eyebrow.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: colors.primary,
                ),
              ),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
        ),
        if (extraAction case final action?) ...[
          action,
          const SizedBox(width: 6),
        ],
        if (trailing case final replacement?)
          replacement
        else
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              backgroundColor: palette.raised,
              foregroundColor: palette.text,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: onDone,
            child: const Text(
              'Done',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}

/// Reuses the existing destination implementations inside a shared player
/// composition. The sheet overlay and the unified composition both call this
/// widget, so destination behavior is not duplicated.
///
/// The three destinations sit side by side: three dots show which one is open
/// and that the others are a swipe away, and a horizontal swipe on the dots or
/// on the heading under them moves to the next one (Equalizer, Lyrics, Queue,
/// left to right).
class NowPlayingDestinationContent extends StatefulWidget {
  const NowPlayingDestinationContent({
    super.key,
    required this.kind,
    required this.track,
    required this.lyricsFuture,
    required this.onDone,
    required this.onOpenSpeed,
    required this.onOpenSleep,
    required this.onOpenFullLyrics,
    required this.onAddOfflineLyrics,
    required this.onRemoveOfflineLyrics,
    required this.sleepSummary,
    required this.progress,
    required this.sheetHeight,
    required this.onDragBy,
    required this.onDragEnd,
    this.showHandle = false,
    this.onSwitch,
  });

  final NowPlayingSheetKind kind;
  final AudioTrack track;
  final Future<Lyrics?>? lyricsFuture;
  final VoidCallback onDone;
  final VoidCallback onOpenSpeed;
  final VoidCallback onOpenSleep;
  final VoidCallback onOpenFullLyrics;
  final VoidCallback onAddOfflineLyrics;
  final VoidCallback onRemoveOfflineLyrics;
  final String sleepSummary;
  final Animation<double> progress;
  final double sheetHeight;
  final ValueChanged<double> onDragBy;
  final ValueChanged<double> onDragEnd;
  final bool showHandle;
  final ValueChanged<NowPlayingSheetKind>? onSwitch;

  @override
  State<NowPlayingDestinationContent> createState() =>
      _NowPlayingDestinationContentState();
}

class _NowPlayingDestinationContentState
    extends State<NowPlayingDestinationContent> {
  /// 1 when the last switch went to a destination on the right, -1 on the left:
  /// the new content slides in from that side.
  int _direction = 1;

  /// How tall the heading zone is, in which a horizontal swipe switches.
  static const double _swipeZone = 24 + 72;

  @override
  void didUpdateWidget(NowPlayingDestinationContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _direction = widget.kind.index > oldWidget.kind.index ? 1 : -1;
    }
  }

  static String _label(NowPlayingSheetKind kind) => switch (kind) {
    NowPlayingSheetKind.eq => 'Equalizer',
    NowPlayingSheetKind.lyrics => 'Lyrics',
    NowPlayingSheetKind.queue => 'Queue',
  };

  void _step(int by) {
    final onSwitch = widget.onSwitch;
    if (onSwitch == null) return;
    final next = widget.kind.index + by;
    if (next < 0 || next >= NowPlayingSheetKind.values.length) return;
    HapticFeedback.selectionClick();
    onSwitch(NowPlayingSheetKind.values[next]);
  }

  Widget _dots(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return SizedBox(
      height: 24,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final destination in NowPlayingSheetKind.values)
            Tooltip(
              message: _label(destination),
              child: Semantics(
                button: true,
                selected: widget.kind == destination,
                label: _label(destination),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (widget.kind != destination) {
                      widget.onSwitch?.call(destination);
                    }
                  },
                  // A comfortable touch target around a small dot.
                  child: SizedBox(
                    width: 36,
                    height: 24,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        width: widget.kind == destination ? 22 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: widget.kind == destination
                              ? colors.primary
                              : palette.muted.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxHeight < 200) return const SizedBox.shrink();
      Widget handoff(Widget child) => SheetScrollHandoff(
        progress: widget.progress,
        onDragBy: widget.onDragBy,
        onDragEnd: widget.onDragEnd,
        child: child,
      );
      final content = switch (widget.kind) {
        NowPlayingSheetKind.eq => handoff(
          EqSheetBody(
            key: const ValueKey(NowPlayingSheetKind.eq),
            onDone: widget.onDone,
            onOpenSpeed: widget.onOpenSpeed,
            onOpenSleep: widget.onOpenSleep,
            sleepSummary: widget.sleepSummary,
          ),
        ),
        NowPlayingSheetKind.lyrics => handoff(
          LyricsSheetBody(
            key: const ValueKey(NowPlayingSheetKind.lyrics),
            track: widget.track,
            lyricsFuture: widget.lyricsFuture,
            onDone: widget.onDone,
            onOpenFullLyrics: widget.onOpenFullLyrics,
            onAddOfflineLyrics: widget.onAddOfflineLyrics,
            onRemoveOfflineLyrics: widget.onRemoveOfflineLyrics,
          ),
        ),
        NowPlayingSheetKind.queue => QueueSheetBody(
          key: const ValueKey(NowPlayingSheetKind.queue),
          onDone: widget.onDone,
          onDragBy: widget.onDragBy,
          onDragEnd: widget.onDragEnd,
          progress: widget.progress,
          sheetHeight: widget.sheetHeight,
        ),
      };
      final switching = widget.onSwitch != null;
      // The content slides in from the side the new destination lies on.
      final switcher = AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          children: [
            for (final widget in previous) Positioned.fill(child: widget),
            if (current != null) Positioned.fill(child: current),
          ],
        ),
        transitionBuilder: (child, animation) {
          final entering = child.key == ValueKey(widget.kind);
          final from = entering ? _direction : -_direction;
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0.18 * from, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(key: ValueKey(widget.kind), child: content),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Preserves the destination's downward-drag affordance without
          // introducing a second visible sheet header into the composition.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (details) =>
                widget.onDragBy(details.delta.dy),
            onVerticalDragEnd: (details) =>
                widget.onDragEnd(details.primaryVelocity ?? 0),
            child: Semantics(
              button: true,
              label: 'Collapse destination',
              child: widget.showHandle
                  ? const SizedBox(
                      height: 32,
                      child: Center(
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 24,
                        ),
                      ),
                    )
                  : const SizedBox(height: 1),
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (switching) _dots(context),
                      Expanded(child: switcher),
                    ],
                  ),
                ),
                if (switching)
                  // A swipe on the dots or on the heading under them moves to
                  // the next destination. It lets everything under it (the
                  // heading's buttons) still receive taps.
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: _swipeZone,
                    child: _SwipeZone(onStep: _step),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// A strip that turns a horizontal swipe into a step to the next (left swipe)
/// or previous (right swipe) destination, without taking taps from what is
/// under it.
class _SwipeZone extends StatefulWidget {
  const _SwipeZone({required this.onStep});

  final ValueChanged<int> onStep;

  @override
  State<_SwipeZone> createState() => _SwipeZoneState();
}

class _SwipeZoneState extends State<_SwipeZone> {
  double _travel = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragStart: (_) => _travel = 0,
    onHorizontalDragUpdate: (details) => _travel += details.delta.dx,
    onHorizontalDragEnd: (details) {
      final velocity = details.primaryVelocity ?? 0;
      // A swipe to the left (negative) goes to the next destination.
      if (_travel < -40 || velocity < -300) {
        widget.onStep(1);
      } else if (_travel > 40 || velocity > 300) {
        widget.onStep(-1);
      }
      _travel = 0;
    },
    onHorizontalDragCancel: () => _travel = 0,
  );
}
