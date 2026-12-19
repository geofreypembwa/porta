import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../../../shared/porta_page_route.dart';

import '../audio_services.dart';
import '../domain/equalizer.dart';
import 'audio_common.dart';
import 'now_playing_palette.dart';

Future<void> openEqualizer(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const EqualizerScreen()));

/// The equalizer and sound effects. Every control changes the filter chain
/// the audio engine applies to PORTA's own playback; nothing here changes
/// the system volume or other apps.
class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key, this.embedded = false});

  /// Renders only the controls, without the page scaffold or backdrop, so
  /// Now Playing can show the full Equalizer inside its expanding sheet.
  final bool embedded;

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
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
    // Apply a change still waiting for the debounce.
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      unawaited(_audio?.controller.setEffects(_draft!));
    }
    super.dispose();
  }

  /// Updates the screen at once and the engine shortly after, so dragging a
  /// slider does not send a new filter chain for every movement.
  void _change(AudioEffects next, {bool immediate = false}) {
    setState(() => _draft = next);
    _debounce?.cancel();
    if (immediate) {
      unawaited(_apply());
    } else {
      _debounce = Timer(const Duration(milliseconds: 150), _apply);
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

  void _setGain(int band, double value, {bool end = false}) {
    final gains = [..._draft!.gains];
    gains[band] = value;
    _change(
      _draft!.copyWith(gains: gains, preset: 'Custom'),
      immediate: end,
    );
  }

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
      showAudioMessage(context, 'Choose a name that isn’t a built-in preset.');
      return;
    }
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
          showAudioMessage(context, 'A preset with this name already exists.');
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
        _change(
          _draft!.copyWith(
            custom: custom,
            preset: _draft!.preset == name ? 'Custom' : _draft!.preset,
          ),
          immediate: true,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final effects = _draft!;
    final chosen = NowPlayingPalette.forTrack(audio.controller.track);

    // Controls inherit their Theme from the caller: embedded in Now Playing
    // they share the sheet's track palette, while the standalone screen wraps
    // them in its own track theme below.
    Widget controls(BuildContext context) {
      final colors = Theme.of(context).colorScheme;
      final headroom = headroomFor(effects);
      final animate = !MediaQuery.disableAnimationsOf(context);
      final motion = animate
          ? const Duration(milliseconds: 220)
          : Duration.zero;
      final hint = headroom > 0 && effects.enabled
          ? 'PORTA lowers the level by ${headroom.toStringAsFixed(1)} dB so boosted bands can’t clip.'
          : '±${maxBandGain.round()} dB per band. 0 dB leaves a band unchanged.';
      final border = colors.onSurface.withValues(alpha: 0.14);
      final cardFill = colors.onSurface.withValues(alpha: 0.035);
      return ListenableBuilder(
        listenable: audio.controller,
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Equalizer',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _statusText(audio, effects),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: effects.enabled,
                    onChanged: (value) => _change(
                      effects.copyWith(enabled: value),
                      immediate: true,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: SizedBox(
                height: 224,
                child: _EqualizerBands(
                  effects: effects,
                  onChanged: (band, value) => _setGain(band, value),
                  onChangeEnd: (band, value) =>
                      _setGain(band, value, end: true),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: motion,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: AlignmentDirectional.topStart,
                        children: [...previous, ?current],
                      ),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.12),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: Text(
                        hint,
                        key: ValueKey(hint),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: effects.enabled ? _savePreset : null,
                    child: const Text('Save preset'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _PresetGrid(
                effects: effects,
                onSelected: (name) => _change(
                  effects.copyWith(
                    preset: name,
                    gains: [...effects.presetGains(name)!],
                  ),
                  immediate: true,
                ),
                onLongPress: _customMenu,
              ),
            ),
            if (effects.custom.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(
                  'Long-press one of your presets to update, rename or delete it.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Divider(height: 1, indent: 20, endIndent: 20, color: border),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Text(
                'Sound effects',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Material(
                color: cardFill,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      title: const Text('Bass boost'),
                      subtitle: Slider(
                        value: effects.bass,
                        max: maxBassGain,
                        divisions: 24,
                        label: '${effects.bass.toStringAsFixed(1)} dB',
                        onChanged: effects.enabled
                            ? (value) => _change(effects.copyWith(bass: value))
                            : null,
                        onChangeEnd: effects.enabled
                            ? (value) => _change(
                                effects.copyWith(bass: value),
                                immediate: true,
                              )
                            : null,
                        semanticFormatterCallback: (value) =>
                            '${value.toStringAsFixed(1)} decibels',
                      ),
                    ),
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: border.withValues(alpha: 0.7),
                    ),
                    ListTile(
                      title: const Text('Balance'),
                      subtitle: Row(
                        children: [
                          const Text('L'),
                          Expanded(
                            child: Slider(
                              value: effects.balance,
                              min: -1,
                              max: 1,
                              divisions: 20,
                              label: effects.balance == 0
                                  ? 'Centre'
                                  : '${(effects.balance.abs() * 100).round()}% ${effects.balance < 0 ? 'left' : 'right'}',
                              onChanged: effects.enabled
                                  ? (value) => _change(
                                      effects.copyWith(balance: value),
                                    )
                                  : null,
                              onChangeEnd: effects.enabled
                                  ? (value) => _change(
                                      effects.copyWith(balance: value),
                                      immediate: true,
                                    )
                                  : null,
                            ),
                          ),
                          const Text('R'),
                        ],
                      ),
                    ),
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: border.withValues(alpha: 0.7),
                    ),
                    SwitchListTile(
                      title: const Text('Mono'),
                      subtitle: const Text('Plays both channels in each ear.'),
                      value: effects.mono,
                      onChanged: effects.enabled
                          ? (value) => _change(
                              effects.copyWith(mono: value),
                              immediate: true,
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Text(
                'Gapless playback, dynamic volume normalisation and spatial effects are not available in this version. Crossfade and ReplayGain settings are in Audio settings.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final content = Builder(builder: controls);
    if (widget.embedded) return content;
    return Theme(
      data: nowPlayingThemeFor(context, chosen),
      child: Builder(
        builder: (context) => Stack(
          children: [
            Positioned.fill(child: _EqualizerBackdrop(palette: chosen)),
            Scaffold(
              backgroundColor: Colors.transparent,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                elevation: 0,
                scrolledUnderElevation: 0,
                surfaceTintColor: Colors.transparent,
                title: const Text('Equalizer & effects'),
                actions: [
                  TextButton(
                    onPressed: () => _change(
                      _draft!.copyWith(
                        preset: 'Flat',
                        gains: List.filled(equalizerBands.length, 0),
                        bass: 0,
                        balance: 0,
                        mono: false,
                      ),
                      immediate: true,
                    ),
                    child: const Text('Reset'),
                  ),
                ],
              ),
              body: content,
            ),
          ],
        ),
      ),
    );
  }

  String _statusText(AudioServices audio, AudioEffects effects) {
    if (!effects.enabled) return 'Off. The sound is unchanged.';
    return switch (audio.controller.effectsStatus) {
      EffectsStatus.applied =>
        'On. Applied by the audio engine to PORTA’s playback.',
      EffectsStatus.bypassed =>
        'On. All settings are neutral, so the sound is unchanged.',
      EffectsStatus.unsupported => 'Unavailable for the current audio. This build of the audio engine didn’t accept the filters. Your settings are saved.',
      EffectsStatus.idle => 'On. Settings apply when a track plays.',
    };
  }
}

/// Ten slim vertical faders spread across the full width, with the gain
/// numeric above and short frequency label below, matching the reference EQ.
class _EqualizerBands extends StatelessWidget {
  const _EqualizerBands({
    required this.effects,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final AudioEffects effects;
  final void Function(int band, double value) onChanged;
  final void Function(int band, double value) onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final gains = effects.gains;
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < equalizerBands.length; i++)
              Expanded(
                child: Center(
                  child: Text(
                    gains[i] == 0 ? '0' : gains[i].toStringAsFixed(1),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: gains[i] == 0
                          ? colors.onSurfaceVariant
                          : colors.primary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                child: Align(
                  alignment: Alignment.center,
                  child: Container(
                    height: 1,
                    color: colors.onSurface.withValues(alpha: 0.10),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < equalizerBands.length; i++)
                    Expanded(
                      child: _EqBandFader(
                        label: bandLabel(equalizerBands[i]),
                        value: gains[i],
                        enabled: effects.enabled,
                        onChanged: (value) => onChanged(i, value),
                        onChangeEnd: (value) => onChangeEnd(i, value),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final hertz in equalizerBands)
              Expanded(
                child: Center(
                  child: Text(
                    _shortBandLabel(hertz),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

String _shortBandLabel(int hertz) =>
    hertz >= 1000 ? '${hertz ~/ 1000}K' : '$hertz';

class _EqBandFader extends StatefulWidget {
  const _EqBandFader({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_EqBandFader> createState() => _EqBandFaderState();
}

class _EqBandFaderState extends State<_EqBandFader> {
  double? _dragValue;

  void _update(Offset local, Size size) {
    if (!widget.enabled || size.height <= 0) return;
    final fraction = (1 - local.dy / size.height).clamp(0.0, 1.0);
    final raw = -maxBandGain + fraction * maxBandGain * 2;
    final snapped = (raw * 2).round() / 2;
    final next = snapped.clamp(-maxBandGain, maxBandGain).toDouble();
    _dragValue = next;
    widget.onChanged(next);
  }

  void _end() {
    final value = _dragValue ?? widget.value;
    _dragValue = null;
    widget.onChangeEnd(value);
  }

  void _nudge(double delta) {
    if (!widget.enabled) return;
    final next = (widget.value + delta)
        .clamp(-maxBandGain, maxBandGain)
        .toDouble();
    widget.onChanged(next);
    widget.onChangeEnd(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      slider: true,
      enabled: widget.enabled,
      label: '${widget.label} band',
      value: '${widget.value.toStringAsFixed(1)} decibels',
      increasedValue: widget.enabled
          ? '${(widget.value + 1).clamp(-maxBandGain, maxBandGain).toStringAsFixed(1)} decibels'
          : null,
      decreasedValue: widget.enabled
          ? '${(widget.value - 1).clamp(-maxBandGain, maxBandGain).toStringAsFixed(1)} decibels'
          : null,
      onIncrease: widget.enabled ? () => _nudge(1) : null,
      onDecrease: widget.enabled ? () => _nudge(-1) : null,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled
                ? (details) => _update(details.localPosition, size)
                : null,
            onTapUp: widget.enabled ? (_) => _end() : null,
            onTapCancel: widget.enabled ? () => _dragValue = null : null,
            onVerticalDragStart: widget.enabled
                ? (details) => _update(details.localPosition, size)
                : null,
            onVerticalDragUpdate: widget.enabled
                ? (details) => _update(details.localPosition, size)
                : null,
            onVerticalDragEnd: widget.enabled ? (_) => _end() : null,
            child: CustomPaint(
              size: Size.infinite,
              painter: _BandFaderPainter(
                value: widget.value,
                enabled: widget.enabled,
                trackColor: colors.onSurface.withValues(alpha: 0.16),
                knobColor: widget.enabled
                    ? colors.onSurface
                    : colors.onSurface.withValues(alpha: 0.32),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BandFaderPainter extends CustomPainter {
  const _BandFaderPainter({
    required this.value,
    required this.enabled,
    required this.trackColor,
    required this.knobColor,
  });

  final double value;
  final bool enabled;
  final Color trackColor;
  final Color knobColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    const inset = 5.0;
    final track = Paint()
      ..color = trackColor
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, inset), Offset(cx, size.height - inset), track);
    final fraction = ((value + maxBandGain) / (maxBandGain * 2)).clamp(
      0.0,
      1.0,
    );
    final y = inset + (1 - fraction) * (size.height - inset * 2);
    canvas.drawCircle(
      Offset(cx, y),
      enabled ? 4.5 : 4,
      Paint()..color = knobColor,
    );
  }

  @override
  bool shouldRepaint(_BandFaderPainter old) =>
      old.value != value ||
      old.enabled != enabled ||
      old.trackColor != trackColor ||
      old.knobColor != knobColor;
}

/// Presets in a spacious two-column card grid, ordered like the reference EQ
/// so the first rows land on the common sound-shaping choices.
class _PresetGrid extends StatelessWidget {
  const _PresetGrid({
    required this.effects,
    required this.onSelected,
    required this.onLongPress,
  });

  final AudioEffects effects;
  final ValueChanged<String> onSelected;
  final ValueChanged<String> onLongPress;

  static const _order = [
    'Flat',
    'Bass boost',
    'Vocal',
    'Treble boost',
    'Pop',
    'Rock',
    'Dance',
    'Electronic',
    'Acoustic',
    'Classical',
    'Jazz',
  ];

  @override
  Widget build(BuildContext context) {
    final names = <String>[
      for (final name in _order)
        if (equalizerPresets.containsKey(name) ||
            effects.custom.containsKey(name))
          name,
      for (final name in effects.custom.keys)
        if (!_order.contains(name)) name,
      if (effects.preset == 'Custom') 'Custom',
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 12) / 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final name in names)
              SizedBox(
                width: width,
                height: 82,
                child: _PresetCard(
                  key: ValueKey('preset-$name'),
                  name: name,
                  selected: effects.preset == name,
                  enabled: effects.enabled && name != 'Custom',
                  saved: effects.custom.containsKey(name),
                  onTap: effects.enabled && name != 'Custom'
                      ? () => onSelected(name)
                      : null,
                  onLongPress:
                      effects.enabled && effects.custom.containsKey(name)
                      ? () => onLongPress(name)
                      : null,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    super.key,
    required this.name,
    required this.selected,
    required this.enabled,
    required this.saved,
    required this.onTap,
    required this.onLongPress,
  });

  final String name;
  final bool selected;
  final bool enabled;
  final bool saved;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = enabled
        ? colors.onSurface
        : colors.onSurface.withValues(alpha: 0.48);
    return Semantics(
      button: name != 'Custom',
      selected: selected,
      enabled: enabled,
      label: '$name preset',
      child: Material(
        color: selected
            ? colors.primaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: selected
                ? colors.primary
                : colors.onSurface.withValues(alpha: 0.16),
            width: selected ? 1.4 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _presetIcon(name, saved: saved),
                  size: 22,
                  color: selected
                      ? colors.primary
                      : ink.withValues(alpha: 0.72),
                ),
                const Spacer(),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ink,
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

IconData _presetIcon(String name, {required bool saved}) => switch (name) {
  'Flat' => Icons.tune_rounded,
  'Bass boost' => Icons.speaker_rounded,
  'Vocal' => Icons.mic_rounded,
  'Treble boost' => Icons.graphic_eq_rounded,
  'Pop' => Icons.star_rounded,
  'Rock' => Icons.bolt_rounded,
  'Dance' => Icons.waves_rounded,
  'Electronic' => Icons.graphic_eq_rounded,
  'Acoustic' => Icons.music_note_rounded,
  'Classical' => Icons.album_rounded,
  'Jazz' => Icons.music_note_rounded,
  'Custom' => Icons.tune_rounded,
  _ => saved ? Icons.person_outline_rounded : Icons.tune_rounded,
};

/// Track-tinted canvas for the full Equalizer: a quiet wash when the playing
/// track owns a curated palette, or a soft accent bloom over the page colour
/// when the track has its own artwork and keeps the app theme.
class _EqualizerBackdrop extends StatelessWidget {
  const _EqualizerBackdrop({this.palette});

  final NowPlayingPalette? palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final page = PortaPalette.of(context);
    final colors = palette?.colorsFor(theme.brightness);
    final glow = colors?.glow ?? theme.colorScheme.primary;
    final fill = colors == null
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.alphaBlend(glow.withValues(alpha: 0.10), page.background),
              page.background,
            ],
            stops: const [0, 0.55],
          )
        : LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.wash, colors.deep, page.background],
            stops: const [0, 0.46, 1],
          );
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: fill),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -1.05),
              radius: 1.15,
              colors: [
                glow.withValues(alpha: colors == null ? 0.16 : 0.24),
                glow.withValues(alpha: 0.05),
                glow.withValues(alpha: 0),
              ],
              stops: const [0, 0.5, 1],
            ),
          ),
        ),
      ),
    );
  }
}
