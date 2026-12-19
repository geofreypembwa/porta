import 'dart:async';

import 'now_playing_pull_up_bar.dart';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/equalizer.dart';
import 'audio_common.dart';
import 'equalizer_screen.dart';
import 'now_playing_scroll_handoff.dart';

/// Interactive Equalizer sheet: built-in & custom presets, 5 grouped vertical
/// faders mapped directly to PORTA's 10 ISO equalizer bands, and Speed / Sleep
/// controls.
class EqSheetBody extends StatefulWidget {
  const EqSheetBody({
    super.key,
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
  State<EqSheetBody> createState() => EqSheetBodyState();
}

class EqSheetBodyState extends State<EqSheetBody> {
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
      controller: SheetScrollHandoff.controllerOf(context),
      physics: SheetScrollHandoff.physicsOf(context),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NowPlayingSheetHeader(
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
        // The slider keeps its own vertical drag; it must not lower the sheet.
        Listener(
          onPointerDown: (event) =>
              SheetScrollHandoff.keepPointer(context, event.pointer),
          child: SizedBox(
            height: 104,
            child: RotatedBox(
              quarterTurns: 3,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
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
