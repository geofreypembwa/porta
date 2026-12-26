import 'dart:async';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../../../shared/scroll_peek.dart';
import '../audio_services.dart';
import '../domain/equalizer.dart';
import 'audio_common.dart';
import 'equalizer_faders.dart';
import 'now_playing_pull_up_bar.dart';
import 'now_playing_scroll_handoff.dart';
import '../../../shared/messages.dart';

/// The Equalizer, inside Now Playing's expanding sheet: a response curve,
/// presets in groups, ten bands, tone and stereo controls, and the Speed and
/// Sleep shortcuts. It is the only place the Equalizer lives; every control
/// changes the filters the audio engine applies to PORTA's own playback.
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
  static const _mine = 'Mine';

  AudioEffects? _draft;
  Timer? _debounce;
  AudioServices? _audio;
  String? _category;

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

  /// Updates the sheet at once and the engine shortly after, so dragging does
  /// not send a new filter chain for every movement.
  void _change(AudioEffects next, {bool immediate = false}) {
    setState(() => _draft = next);
    _debounce?.cancel();
    if (immediate) {
      unawaited(_apply());
    } else {
      _debounce = Timer(const Duration(milliseconds: 140), _apply);
    }
  }

  /// A change made with a control. The equalizer switches itself on while
  /// anything is shaping the sound and off when everything is neutral, so
  /// moving a control is never silently ignored.
  void _edit(AudioEffects next, {bool immediate = false}) => _change(
    next.copyWith(enabled: next.copyWith(enabled: true).changesSound),
    immediate: immediate,
  );

  Future<void> _apply() async {
    final audio = _audio;
    final draft = _draft;
    if (audio == null || draft == null) return;
    try {
      await audio.controller.setEffects(draft);
    } on Exception {
      if (mounted) {
        showMessage(context, 'PORTA couldn’t save the equalizer settings.');
      }
    }
  }

  void _setGain(int band, double value, {bool end = false}) {
    final gains = [..._draft!.gains];
    gains[band] = value;
    _edit(
      _draft!.copyWith(gains: gains, preset: 'Custom'),
      immediate: end,
    );
  }

  void _applyPreset(String name) {
    final gains = _draft!.presetGains(name);
    if (gains == null) return;
    _edit(_draft!.copyWith(preset: name, gains: [...gains]), immediate: true);
  }

  void _reset() => _change(
    _draft!.copyWith(
      enabled: false,
      preset: 'Flat',
      gains: List.filled(equalizerBands.length, 0),
      bass: 0,
      treble: 0,
      preamp: 0,
      balance: 0,
      width: 1,
      mono: false,
      limiter: false,
      night: false,
    ),
    immediate: true,
  );

  Future<void> _savePreset() async {
    final name = await askForText(
      context,
      title: 'Save preset',
      label: 'Preset name',
      action: 'Save',
      maxLength: 30,
    );
    final trimmed = name?.trim();
    if (trimmed == null || trimmed.isEmpty || !mounted) return;
    if (equalizerPresets.containsKey(trimmed)) {
      showMessage(context, 'Choose a name that isn’t a built-in preset.');
      return;
    }
    setState(() => _category = _mine);
    _change(
      _draft!.copyWith(
        preset: trimmed,
        custom: {
          ..._draft!.custom,
          trimmed: [..._draft!.gains],
        },
      ),
      immediate: true,
    );
  }

  Future<void> _customMenu(String name) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(name)),
            ListTile(
              leading: const Icon(Icons.save_outlined),
              title: const Text('Update with current bands'),
              onTap: () => Navigator.pop(sheet, 'update'),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(sheet, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete preset'),
              onTap: () => Navigator.pop(sheet, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final custom = {..._draft!.custom};
    switch (choice) {
      case 'update':
        custom[name] = [..._draft!.gains];
        _change(
          _draft!.copyWith(custom: custom, preset: name),
          immediate: true,
        );
      case 'rename':
        final next = (await askForText(
          context,
          title: 'Rename preset',
          label: 'Preset name',
          action: 'Rename',
          initial: name,
          maxLength: 30,
        ))?.trim();
        if (next == null || next.isEmpty || !mounted) return;
        if (equalizerPresets.containsKey(next) || custom.containsKey(next)) {
          showMessage(context, 'A preset with this name already exists.');
          return;
        }
        final gains = custom.remove(name)!;
        custom[next] = gains;
        _change(
          _draft!.copyWith(
            custom: custom,
            preset: _draft!.preset == name ? next : _draft!.preset,
          ),
          immediate: true,
        );
      case 'delete':
        custom.remove(name);
        if (custom.isEmpty && _category == _mine) _category = null;
        _change(
          _draft!.copyWith(
            custom: custom,
            preset: _draft!.preset == name ? 'Custom' : _draft!.preset,
          ),
          immediate: true,
        );
    }
  }

  /// The group of presets shown: the one chosen, else the one holding the
  /// current preset, else the first.
  String _categoryFor(AudioEffects effects) {
    final chosen = _category;
    if (chosen != null &&
        (chosen != _mine || effects.custom.isNotEmpty) &&
        (chosen == _mine || equalizerPresetGroups.containsKey(chosen))) {
      return chosen;
    }
    if (effects.custom.containsKey(effects.preset)) return _mine;
    for (final MapEntry(:key, :value) in equalizerPresetGroups.entries) {
      if (value.contains(effects.preset)) return key;
    }
    return equalizerPresetGroups.keys.first;
  }

  /// The boost being dragged, shown before it is saved.
  double? _boostDraft;

  String _statusText(AudioEffects effects) {
    if (!effects.enabled) {
      return _audio!.store.volumeBoost > 100
          ? 'Off. Only the volume boost applies.'
          : 'Off. The sound is unchanged.';
    }
    return switch (_audio!.controller.effectsStatus) {
      EffectsStatus.applied => 'On. Applied to PORTA’s playback.',
      EffectsStatus.bypassed =>
        'On. Everything is neutral, so nothing changes.',
      EffectsStatus.unsupported => 'Unavailable here: this audio engine didn’t accept the filters. Your settings are saved.',
      EffectsStatus.idle => 'On. Applies when a track plays.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    final draft = _draft ?? audio.store.effects;
    final category = _categoryFor(draft);
    final names = category == _mine
        ? draft.custom.keys.toList()
        : equalizerPresetGroups[category]!;
    final rate = controller.rate;
    final rateText =
        '${rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate'}×';
    // The volume boost raises the output too, whatever the equalizer does.
    final boost = (_boostDraft ?? audio.store.volumeBoost) / 100;
    final level = outputLevelDb(draft) + 20 * math.log(boost) / math.ln10;

    return SingleChildScrollView(
      controller: SheetScrollHandoff.controllerOf(context),
      physics: SheetScrollHandoff.physicsOf(context),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NowPlayingSheetHeader(
            eyebrow: 'Audio Engine',
            title: 'Equalizer · ${draft.enabled ? draft.preset : 'Off'}',
            onDone: widget.onDone,
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => Text(
                    _statusText(draft),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.3,
                      color: palette.muted,
                    ),
                  ),
                ),
              ),
              Switch(
                key: const ValueKey('eq-switch'),
                value: draft.enabled,
                onChanged: (value) =>
                    _change(draft.copyWith(enabled: value), immediate: true),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
          const SizedBox(height: 10),
          Listener(
            onPointerDown: (event) =>
                SheetScrollHandoff.keepPointer(context, event.pointer),
            child: _Card(
              child: _ToneSlider(
                id: 'boost',
                label: 'Volume boost',
                hint: (_boostDraft ?? audio.store.volumeBoost) > 100
                    ? 'Louder than the original. A limiter guards the peaks.'
                    : 'Raises the whole sound above the original level',
                value: _boostDraft ?? audio.store.volumeBoost.toDouble(),
                min: 100,
                max: maxVolumeBoost.toDouble(),
                divisions: 10,
                rest: 100,
                format: (v) => '${v.round()}%',
                onChanged: (v) => setState(() => _boostDraft = v),
                onEnd: (v) {
                  setState(() => _boostDraft = null);
                  unawaited(controller.setVolumeBoost(v.round()));
                },
              ),
            ),
          ),
          const SizedBox(height: 10),
          _Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 84,
                  child: CustomPaint(
                    key: const ValueKey('eq-curve'),
                    painter: _CurvePainter(
                      effects: draft,
                      line: draft.enabled
                          ? colors.primary
                          : palette.muted.withValues(alpha: 0.6),
                      grid: palette.border,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '31 Hz',
                      style: TextStyle(fontSize: 10, color: palette.muted),
                    ),
                    Expanded(
                      child: Text(
                        level == 0
                            ? 'Output level unchanged'
                            : 'Output level ${level > 0 ? '+' : ''}${level.toStringAsFixed(1)} dB',
                        key: const ValueKey('eq-level'),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: palette.muted,
                        ),
                      ),
                    ),
                    Text(
                      '16 kHz',
                      style: TextStyle(fontSize: 10, color: palette.muted),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ScrollPeek(
            peekId: 'eq categories',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final name in [
                    ...equalizerPresetGroups.keys,
                    if (draft.custom.isNotEmpty) _mine,
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: ValueKey('eq-category-$name'),
                        label: Text(
                          name,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        selected: category == name,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _category = name),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          ScrollPeek(
            peekId: 'eq presets $category',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final name in names)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GestureDetector(
                        onLongPress: draft.custom.containsKey(name)
                            ? () => unawaited(_customMenu(name))
                            : null,
                        child: ChoiceChip(
                          key: ValueKey('eq-preset-$name'),
                          label: Text(
                            name,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          selected:
                              (draft.enabled ? draft.preset : 'Flat') == name,
                          onSelected: (_) => _applyPreset(name),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (category == _mine)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Press and hold one of your presets to update, rename or delete it.',
                style: TextStyle(fontSize: 11.5, color: palette.muted),
              ),
            ),
          const SizedBox(height: 10),
          _Card(
            // The faders keep their own vertical drag; it must not lower the
            // sheet.
            child: Listener(
              onPointerDown: (event) =>
                  SheetScrollHandoff.keepPointer(context, event.pointer),
              child: SizedBox(
                height: 210,
                child: EqualizerBands(
                  effects: draft,
                  onChanged: (band, value) => _setGain(band, value),
                  onChangeEnd: (band, value) =>
                      _setGain(band, value, end: true),
                ),
              ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                key: const ValueKey('eq-save'),
                onPressed: draft.enabled ? _savePreset : null,
                icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                label: const Text('Save preset'),
              ),
              TextButton.icon(
                key: const ValueKey('eq-reset'),
                onPressed:
                    draft.copyWith(enabled: true).changesSound || draft.enabled
                    ? _reset
                    : null,
                icon: const Icon(Icons.restart_alt, size: 18),
                label: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Listener(
            onPointerDown: (event) =>
                SheetScrollHandoff.keepPointer(context, event.pointer),
            child: _Card(
              child: Column(
                children: [
                  _ToneSlider(
                    id: 'preamp',
                    label: 'Preamp',
                    hint: 'Raises or lowers everything',
                    value: draft.preamp,
                    min: -maxPreampGain,
                    max: maxPreampGain,
                    divisions: 48,
                    rest: 0,
                    format: (v) =>
                        '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
                    onChanged: (v) => _edit(draft.copyWith(preamp: v)),
                    onEnd: (v) =>
                        _edit(draft.copyWith(preamp: v), immediate: true),
                  ),
                  _ToneSlider(
                    id: 'bass',
                    label: 'Bass',
                    hint: 'Low shelf, around 100 Hz',
                    value: draft.bass,
                    min: -maxBassGain,
                    max: maxBassGain,
                    divisions: 48,
                    rest: 0,
                    format: (v) =>
                        '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
                    onChanged: (v) => _edit(draft.copyWith(bass: v)),
                    onEnd: (v) =>
                        _edit(draft.copyWith(bass: v), immediate: true),
                  ),
                  _ToneSlider(
                    id: 'treble',
                    label: 'Treble',
                    hint: 'High shelf, around 8 kHz',
                    value: draft.treble,
                    min: -maxToneGain,
                    max: maxToneGain,
                    divisions: 48,
                    rest: 0,
                    format: (v) =>
                        '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
                    onChanged: (v) => _edit(draft.copyWith(treble: v)),
                    onEnd: (v) =>
                        _edit(draft.copyWith(treble: v), immediate: true),
                  ),
                  _ToneSlider(
                    id: 'balance',
                    label: 'Balance',
                    hint: 'Left to right',
                    value: draft.balance,
                    min: -1,
                    max: 1,
                    divisions: 20,
                    rest: 0,
                    format: (v) => v == 0
                        ? 'Centre'
                        : '${(v.abs() * 100).round()}% ${v < 0 ? 'left' : 'right'}',
                    onChanged: (v) => _edit(draft.copyWith(balance: v)),
                    onEnd: (v) =>
                        _edit(draft.copyWith(balance: v), immediate: true),
                  ),
                  _ToneSlider(
                    id: 'width',
                    label: 'Stereo width',
                    hint: draft.mono
                        ? 'Off while Mono is on'
                        : 'Narrower to wider',
                    value: draft.width,
                    min: minStereoWidth,
                    max: maxStereoWidth,
                    divisions: 40,
                    rest: 1,
                    enabled: !draft.mono,
                    format: (v) => '${(v * 100).round()}%',
                    onChanged: (v) => _edit(draft.copyWith(width: v)),
                    onEnd: (v) =>
                        _edit(draft.copyWith(width: v), immediate: true),
                  ),
                  _ToneSwitch(
                    id: 'night',
                    title: 'Night mode',
                    subtitle: 'Evens out loud and quiet passages',
                    value: draft.night,
                    onChanged: (v) =>
                        _edit(draft.copyWith(night: v), immediate: true),
                  ),
                  _ToneSwitch(
                    id: 'limiter',
                    title: 'Limiter',
                    subtitle: 'Stops peaks from clipping',
                    value: draft.limiter,
                    onChanged: (v) =>
                        _edit(draft.copyWith(limiter: v), immediate: true),
                  ),
                  _ToneSwitch(
                    id: 'mono',
                    title: 'Mono',
                    subtitle: 'Plays both channels in each ear',
                    value: draft.mono,
                    onChanged: (v) =>
                        _edit(draft.copyWith(mono: v), immediate: true),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
            child: Text(
              'Double-tap a control’s name to put it back to normal. Crossfade and ReplayGain are in Audio settings.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: palette.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    // A Material, not a coloured box, so the switches inside can show their
    // ripples.
    return Material(
      color: palette.raised.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: child,
      ),
    );
  }
}

/// A labelled slider. Double-tapping the label puts it back to [rest].
class _ToneSlider extends StatelessWidget {
  const _ToneSlider({
    required this.id,
    required this.label,
    required this.hint,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.rest,
    required this.format,
    required this.onChanged,
    required this.onEnd,
    this.enabled = true,
  });

  final String id;
  final String label;
  final String hint;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final double rest;
  final bool enabled;
  final String Function(double) format;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onEnd;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            key: ValueKey('eq-$id-label'),
            behavior: HitTestBehavior.opaque,
            onDoubleTap: enabled ? () => onEnd(rest) : null,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: palette.muted),
                  ),
                ),
                Text(
                  format(value),
                  key: ValueKey('eq-$id-value'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: value == rest ? palette.muted : colors.primary,
                  ),
                ),
              ],
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              key: ValueKey('eq-$id'),
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              label: format(value),
              onChanged: enabled ? onChanged : null,
              onChangeEnd: enabled ? onEnd : null,
              semanticFormatterCallback: format,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToneSwitch extends StatelessWidget {
  const _ToneSwitch({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String id;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return SwitchListTile(
      key: ValueKey('eq-$id'),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      title: Text(
        title,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 11, color: palette.muted),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// The estimated response of the equalizer across the ten bands, drawn
/// smoothly on a log-frequency axis between ±12 dB.
class _CurvePainter extends CustomPainter {
  const _CurvePainter({
    required this.effects,
    required this.line,
    required this.grid,
  });

  final AudioEffects effects;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final low = equalizerBands.first.toDouble();
    final high = equalizerBands.last.toDouble();
    double x(double hertz) =>
        size.width * (math.log(hertz / low) / math.log(high / low));
    double y(double db) =>
        size.height / 2 - (db / maxBandGain) * (size.height / 2 - 4);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final db in [-maxBandGain / 2, 0.0, maxBandGain / 2]) {
      canvas.drawLine(
        Offset(0, y(db)),
        Offset(size.width, y(db)),
        gridPaint..color = grid.withValues(alpha: db == 0 ? 0.9 : 0.4),
      );
    }
    for (final hertz in equalizerBands) {
      canvas.drawLine(
        Offset(x(hertz.toDouble()), 0),
        Offset(x(hertz.toDouble()), size.height),
        gridPaint..color = grid.withValues(alpha: 0.18),
      );
    }

    final path = Path();
    const steps = 96;
    for (var i = 0; i <= steps; i++) {
      final hertz = low * math.pow(high / low, i / steps);
      final db = equalizerResponseDb(effects, hertz.toDouble());
      final point = Offset(
        size.width * i / steps,
        y(db.clamp(-maxBandGain, maxBandGain)),
      );
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    final fill = Path.from(path)
      ..lineTo(size.width, y(0))
      ..lineTo(0, y(0))
      ..close();
    canvas.drawPath(fill, Paint()..color = line.withValues(alpha: 0.16));
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.effects != effects || old.line != line || old.grid != grid;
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
