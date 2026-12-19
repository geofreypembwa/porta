import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/equalizer.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import 'equalizer_screen.dart';
import 'queue_screen.dart';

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
                child: _QueueSheetBody(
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

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.eyebrow,
    required this.title,
    required this.onDone,
    this.extraAction,
  });

  final String eyebrow;
  final String title;
  final VoidCallback onDone;
  final Widget? extraAction;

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

/// Interactive Equalizer sheet: built-in & custom presets, 5 grouped vertical
/// faders mapped directly to PORTA's 10 ISO equalizer bands, and Speed / Sleep
/// controls.
class _EqSheetBody extends StatefulWidget {
  const _EqSheetBody({
    required this.onDone,
    required this.onOpenSpeed,
    required this.onOpenSleep,
    required this.sleepSummary,
  });

  final VoidCallback onDone;
  final VoidCallback onOpenSpeed;
  final VoidCallback onOpenSleep;
  final String sleepSummary;

  @override
  State<_EqSheetBody> createState() => _EqSheetBodyState();
}

class _EqSheetBodyState extends State<_EqSheetBody> {
  static const _bandGroups = [
    ('60Hz', 0, 1),
    ('230Hz', 2, 3),
    ('910Hz', 4, 5),
    ('3.6k', 6, 7),
    ('14k', 8, 9),
  ];

  AudioEffects? _draft;
  Timer? _debounce;
  AudioServices? _audio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _audio = AudioScope.of(context);
    _draft ??= _audio!.store.effects;
  }

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      unawaited(_audio?.controller.setEffects(_draft!));
    }
    super.dispose();
  }

  void _updateEffects(AudioEffects next, {bool immediate = false}) {
    setState(() => _draft = next);
    _debounce?.cancel();
    if (immediate) {
      unawaited(_apply());
    } else {
      _debounce = Timer(const Duration(milliseconds: 140), _apply);
    }
  }

  Future<void> _apply() async {
    final audio = _audio;
    final draft = _draft;
    if (audio == null || draft == null) return;
    try {
      await audio.controller.setEffects(draft);
    } on Exception {
      if (mounted) {
        showAudioMessage(
          context,
          'PORTA couldn’t save the equalizer settings.',
        );
      }
    }
  }

  void _applyPreset(String name, List<double> gains) {
    final current = _draft ?? const AudioEffects();
    final hasExtra = current.bass != 0 || current.balance != 0 || current.mono;
    final hasBands = gains.any((g) => g != 0);
    _updateEffects(
      current.copyWith(
        enabled: hasBands || hasExtra,
        preset: name,
        gains: [...gains],
      ),
      immediate: true,
    );
  }

  void _setGroupGain(
    int lowBand,
    int highBand,
    double value, {
    bool end = false,
  }) {
    final current = _draft ?? const AudioEffects();
    final gains = [...current.gains];
    gains[lowBand] = value;
    gains[highBand] = value;
    final hasExtra = current.bass != 0 || current.balance != 0 || current.mono;
    final hasBands = gains.any((g) => g != 0);
    _updateEffects(
      current.copyWith(
        enabled: hasBands || hasExtra,
        preset: hasBands ? 'Custom' : 'Flat',
        gains: gains,
      ),
      immediate: end,
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final draft = _draft ?? audio.store.effects;
    final allPresets = <String, List<double>>{
      ...equalizerPresets,
      ...draft.custom,
    };
    final rate = controller.rate;
    final rateText =
        '${rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate'}×';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(
            eyebrow: 'Audio Engine',
            title: 'Equalizer · ${draft.enabled ? draft.preset : 'Flat'}',
            onDone: widget.onDone,
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final MapEntry(:key, :value) in allPresets.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(
                        key,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      selected: (draft.enabled ? draft.preset : 'Flat') == key,
                      onSelected: (_) => _applyPreset(key, value),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              color: palette.raised.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              children: [
                for (final (label, low, high) in _bandGroups)
                  Expanded(
                    child: _EqBandColumn(
                      label: label,
                      value: ((draft.gains[low] + draft.gains[high]) / 2)
                          .roundToDouble()
                          .clamp(-maxBandGain, maxBandGain),
                      onChanged: (v) => _setGroupGain(low, high, v),
                      onChangeEnd: (v) =>
                          _setGroupGain(low, high, v, end: true),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _QuickSettingTile(
                  label: 'Speed',
                  value: rateText,
                  tooltip: 'Playback speed $rateText',
                  onTap: widget.onOpenSpeed,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _QuickSettingTile(
                  label: 'Sleep',
                  value: widget.sleepSummary,
                  tooltip: 'Sleep timer',
                  onTap: widget.onOpenSleep,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              icon: Icon(Icons.equalizer, size: 16, color: colors.primary),
              label: const Text('All 10 bands, bass & balance'),
              onPressed: () {
                widget.onDone();
                openEqualizer(context);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _EqBandColumn extends StatelessWidget {
  const _EqBandColumn({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    final rounded = value.round();
    final readout = '${rounded > 0 ? '+' : ''}${rounded}dB';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          readout,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: colors.primary,
          ),
        ),
        SizedBox(
          height: 104,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: value,
                min: -maxBandGain,
                max: maxBandGain,
                divisions: 24,
                label: readout,
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: palette.muted,
          ),
        ),
      ],
    );
  }
}

class _QuickSettingTile extends StatelessWidget {
  const _QuickSettingTile({
    required this.label,
    required this.value,
    required this.tooltip,
    required this.onTap,
  });

  final String label;
  final String value;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: palette.background,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palette.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.muted,
                  ),
                ),
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: colors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reuses the existing destination implementations inside a shared player
/// composition. The sheet overlay and the unified composition both call this
/// widget, so destination behavior is not duplicated.
class NowPlayingDestinationContent extends StatelessWidget {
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxHeight < 200) return const SizedBox.shrink();
      final content = switch (kind) {
        NowPlayingSheetKind.eq => _EqSheetBody(
          onDone: onDone,
          onOpenSpeed: onOpenSpeed,
          onOpenSleep: onOpenSleep,
          sleepSummary: sleepSummary,
        ),
        NowPlayingSheetKind.lyrics => _LyricsSheetBody(
          track: track,
          lyricsFuture: lyricsFuture,
          onDone: onDone,
          onOpenFullLyrics: onOpenFullLyrics,
          onAddOfflineLyrics: onAddOfflineLyrics,
          onRemoveOfflineLyrics: onRemoveOfflineLyrics,
        ),
        NowPlayingSheetKind.queue => _QueueSheetBody(
          onDone: onDone,
          onDragBy: onDragBy,
          onDragEnd: onDragEnd,
          progress: progress,
          sheetHeight: sheetHeight,
        ),
      };
      final destinationTabs = onSwitch == null
          ? null
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final destination in NowPlayingSheetKind.values)
                  IconButton(
                    tooltip: switch (destination) {
                      NowPlayingSheetKind.eq => 'Equalizer',
                      NowPlayingSheetKind.lyrics => 'Lyrics',
                      NowPlayingSheetKind.queue => 'Queue',
                    },
                    isSelected: kind == destination,
                    // The open destination is highlighted, not disabled: a
                    // null onPressed would grey it out and make the other two
                    // tabs look like the active ones.
                    color: kind == destination
                        ? Theme.of(context).colorScheme.primary
                        : PortaPalette.of(context).muted,
                    icon: Icon(switch (destination) {
                      NowPlayingSheetKind.eq => Icons.tune_rounded,
                      NowPlayingSheetKind.lyrics => Icons.lyrics_outlined,
                      NowPlayingSheetKind.queue => Icons.queue_music_rounded,
                    }),
                    onPressed: () {
                      if (kind != destination) onSwitch?.call(destination);
                    },
                  ),
              ],
            );
      if (!showHandle) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Preserve the destination's downward-drag affordance without
            // introducing a second visible sheet header into the composition.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (details) => onDragBy(details.delta.dy),
              onVerticalDragEnd: (details) =>
                  onDragEnd(details.primaryVelocity ?? 0),
              child: Semantics(
                button: true,
                label: 'Collapse destination',
                child: SizedBox(height: 1),
              ),
            ),
            ?destinationTabs,
            Expanded(child: content),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (details) => onDragBy(details.delta.dy),
            onVerticalDragEnd: (details) =>
                onDragEnd(details.primaryVelocity ?? 0),
            child: Semantics(
              button: true,
              label: 'Collapse destination',
              child: const SizedBox(
                height: 32,
                child: Center(
                  child: Icon(Icons.keyboard_arrow_down_rounded, size: 24),
                ),
              ),
            ),
          ),
          ?destinationTabs,
          Expanded(child: content),
        ],
      );
    },
  );
}

/// Interactive Lyrics pull-up sheet showing synchronized/plain lines with
/// tap-to-seek and direct access to adding/removing offline `.lrc` lyrics.
class _LyricsSheetBody extends StatelessWidget {
  const _LyricsSheetBody({
    required this.track,
    required this.lyricsFuture,
    required this.onDone,
    required this.onOpenFullLyrics,
    required this.onAddOfflineLyrics,
    required this.onRemoveOfflineLyrics,
  });

  final AudioTrack track;
  final Future<Lyrics?>? lyricsFuture;
  final VoidCallback onDone;
  final VoidCallback onOpenFullLyrics;
  final VoidCallback onAddOfflineLyrics;
  final VoidCallback onRemoveOfflineLyrics;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final hasAdded = audio.store.hasAddedLyrics(track.reference);
    final offset = audio.store.lyricsOffset(track.reference);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: _SheetHeader(
            eyebrow: 'Synced Lyrics',
            title: track.title,
            onDone: onDone,
            extraAction: IconButton(
              tooltip: 'Full screen lyrics',
              icon: const Icon(Icons.open_in_full_rounded, size: 18),
              onPressed: () {
                onDone();
                onOpenFullLyrics();
              },
            ),
          ),
        ),
        Flexible(
          child: FutureBuilder<Lyrics?>(
            future: lyricsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final lyrics = snapshot.data;
              if (lyrics == null || lyrics.isEmpty) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'No lyrics found for this track yet.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.muted),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: onAddOfflineLyrics,
                      ),
                    ],
                  ),
                );
              }
              return ListenableBuilder(
                listenable: audio.controller,
                builder: (context, _) {
                  final playingThis = audio.controller.track == track;
                  final activeIdx = playingThis
                      ? lyrics.lineAt(audio.controller.state.position - offset)
                      : -1;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                          itemCount: lyrics.lines.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final entry = lyrics.lines[index];
                            final active = index == activeIdx;
                            final time = entry.time;
                            return Material(
                              color: active
                                  ? colors.primaryContainer.withValues(
                                      alpha: 0.45,
                                    )
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: time != null && playingThis
                                    ? () => audio.controller.seek(time + offset)
                                    : null,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: active
                                      ? BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border(
                                            left: BorderSide(
                                              color: colors.primary,
                                              width: 3,
                                            ),
                                          ),
                                        )
                                      : null,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (time != null)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 2,
                                          ),
                                          child: Text(
                                            durationLabel(time),
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: palette.muted,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        entry.text.isEmpty
                                            ? '· · ·'
                                            : entry.text,
                                        style: TextStyle(
                                          fontSize: active ? 15.5 : 13.5,
                                          fontWeight: active
                                              ? FontWeight.w800
                                              : FontWeight.w500,
                                          color: active
                                              ? palette.text
                                              : palette.muted,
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
                      _LyricsFooter(
                        hasAdded: hasAdded,
                        onAdd: onAddOfflineLyrics,
                        onRemove: onRemoveOfflineLyrics,
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Actions at the foot of the Lyrics panel. Shown only once lines are on
/// screen: the empty state already offers "Add offline lyrics", so repeating
/// the same button underneath it is two doors into one room.
class _LyricsFooter extends StatelessWidget {
  const _LyricsFooter({
    required this.hasAdded,
    required this.onAdd,
    required this.onRemove,
  });

  final bool hasAdded;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          TextButton.icon(
            icon: const Icon(Icons.file_open_outlined, size: 17),
            label: Text(hasAdded ? 'Replace .lrc' : 'Add offline lyrics'),
            onPressed: onAdd,
          ),
          if (hasAdded)
            TextButton(onPressed: onRemove, child: const Text('Remove added')),
        ],
      ),
    );
  }
}

class _QueueSheetBody extends StatefulWidget {
  const _QueueSheetBody({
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
  State<_QueueSheetBody> createState() => _QueueSheetBodyState();
}

class _QueueSheetBodyState extends State<_QueueSheetBody> {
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
