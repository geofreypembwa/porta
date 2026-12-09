import 'dart:async';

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
  });

  final bool eqActive;
  final ValueChanged<NowPlayingSheetKind> onTapZone;
  final void Function(NowPlayingSheetKind kind, DragStartDetails details)
  onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    Widget zone({
      required String tooltip,
      required NowPlayingSheetKind kind,
      required Widget child,
      double? width,
    }) => SizedBox(
      width: width,
      child: _PullZone(
        tooltip: tooltip,
        onTap: () => onTapZone(kind),
        onDragStart: (d) => onDragStart(kind, d),
        onDragUpdate: onDragUpdate,
        onDragEnd: onDragEnd,
        child: child,
      ),
    );

    // Three destinations, one line, no surface: the screen's own background
    // carries them, so nothing reads as a tray or a segmented control.
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              zone(
                tooltip: 'Equalizer',
                kind: NowPlayingSheetKind.eq,
                width: 44,
                child: Icon(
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
                  child: Text(
                    'Lyrics',
                    style: theme.textTheme.titleLarge?.copyWith(fontSize: 21),
                  ),
                ),
              ),
              zone(
                tooltip: 'Queue',
                kind: NowPlayingSheetKind.queue,
                width: 44,
                child: Icon(
                  Icons.queue_music_rounded,
                  size: 23,
                  color: palette.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
  });

  final String tooltip;
  final VoidCallback onTap;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final Widget child;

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
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(heightFactor: 1, child: child),
            ),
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
    required this.onDismissDragUpdate,
    required this.onDismissDragEnd,
    required this.onOpenSpeed,
    required this.onOpenSleep,
    required this.onOpenFullLyrics,
    required this.onAddOfflineLyrics,
    required this.onRemoveOfflineLyrics,
    required this.sleepSummary,
  });

  final NowPlayingSheetKind kind;
  final double progress;
  final AudioTrack track;
  final Future<Lyrics?>? lyricsFuture;
  final VoidCallback onDismiss;
  final GestureDragUpdateCallback onDismissDragUpdate;
  final GestureDragEndCallback onDismissDragEnd;
  final VoidCallback onOpenSpeed;
  final VoidCallback onOpenSleep;
  final VoidCallback onOpenFullLyrics;
  final VoidCallback onAddOfflineLyrics;
  final VoidCallback onRemoveOfflineLyrics;
  final String sleepSummary;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final clamped = progress.clamp(0.0, 1.0);
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.76;

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.42 * clamped),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: FractionalTranslation(
            translation: Offset(0, 1 - clamped),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxSheetHeight),
              child: Material(
                color: palette.surface,
                elevation: 16,
                shape: RoundedRectangleBorder(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(30),
                  ),
                  side: BorderSide(color: palette.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onDismiss,
                        onVerticalDragUpdate: onDismissDragUpdate,
                        onVerticalDragEnd: onDismissDragEnd,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 6),
                          child: Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: colors.onSurfaceVariant.withValues(
                                  alpha: 0.4,
                                ),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Flexible(
                        child: switch (kind) {
                          NowPlayingSheetKind.eq => _EqSheetBody(
                            onDone: onDismiss,
                            onOpenSpeed: onOpenSpeed,
                            onOpenSleep: onOpenSleep,
                            sleepSummary: sleepSummary,
                          ),
                          NowPlayingSheetKind.lyrics => _LyricsSheetBody(
                            track: track,
                            lyricsFuture: lyricsFuture,
                            onDone: onDismiss,
                            onOpenFullLyrics: onOpenFullLyrics,
                            onAddOfflineLyrics: onAddOfflineLyrics,
                            onRemoveOfflineLyrics: onRemoveOfflineLyrics,
                          ),
                          NowPlayingSheetKind.queue => _QueueSheetBody(
                            onDone: onDismiss,
                          ),
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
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
                return Padding(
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

class _QueueSheetBody extends StatelessWidget {
  const _QueueSheetBody({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final entries = controller.queue.entries;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
              child: _SheetHeader(
                eyebrow: 'Up Next · ${entries.length} Tracks',
                title: 'Playing queue',
                onDone: onDone,
                extraAction: IconButton(
                  tooltip: 'Open full queue',
                  icon: const Icon(Icons.open_in_full_rounded, size: 18),
                  onPressed: () {
                    onDone();
                    openQueue(context);
                  },
                ),
              ),
            ),
            Flexible(
              child: QueueListContent(compact: true, onCurrentTapped: onDone),
            ),
          ],
        );
      },
    );
  }
}
