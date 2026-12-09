import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../domain/equalizer.dart';
import 'audio_common.dart';

Future<void> openEqualizer(BuildContext context) =>
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => const EqualizerScreen()));

/// The equalizer and sound effects. Every control changes the filter chain
/// the audio engine applies to PORTA's own playback; nothing here changes
/// the system volume or other apps.
class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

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
    final colors = Theme.of(context).colorScheme;
    final headroom = headroomFor(effects);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Equalizer & effects'),
        actions: [
          TextButton(
            onPressed: () => _change(
              effects.copyWith(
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
      body: ListenableBuilder(
        listenable: audio.controller,
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            SwitchListTile(
              title: const Text('Equalizer and effects'),
              subtitle: Text(_statusText(audio, effects)),
              value: effects.enabled,
              onChanged: (value) =>
                  _change(effects.copyWith(enabled: value), immediate: true),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in [
                    ...equalizerPresets.keys,
                    ...effects.custom.keys,
                  ])
                    GestureDetector(
                      onLongPress: effects.custom.containsKey(name)
                          ? () => _customMenu(name)
                          : null,
                      child: ChoiceChip(
                        label: Text(name),
                        avatar: effects.custom.containsKey(name)
                            ? const Icon(Icons.person_outline, size: 16)
                            : null,
                        selected: effects.preset == name,
                        onSelected: effects.enabled
                            ? (_) => _change(
                                effects.copyWith(
                                  preset: name,
                                  gains: [...effects.presetGains(name)!],
                                ),
                                immediate: true,
                              )
                            : null,
                      ),
                    ),
                  if (effects.preset == 'Custom')
                    const Chip(label: Text('Custom (unsaved)')),
                ],
              ),
            ),
            if (effects.custom.isNotEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  'Long-press one of your presets to update, rename or delete it.',
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              height: 260,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: equalizerBands.length,
                itemBuilder: (context, band) {
                  final gain = effects.gains[band];
                  final label = bandLabel(equalizerBands[band]);
                  return SizedBox(
                    width: 64,
                    child: Column(
                      children: [
                        Text(
                          '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: gain == 0
                                ? colors.onSurfaceVariant
                                : colors.primary,
                          ),
                        ),
                        const Text('dB', style: TextStyle(fontSize: 11)),
                        Expanded(
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Semantics(
                              label: '$label band',
                              child: Slider(
                                value: gain,
                                min: -maxBandGain,
                                max: maxBandGain,
                                divisions: 48,
                                onChanged: effects.enabled
                                    ? (value) => _setGain(band, value)
                                    : null,
                                onChangeEnd: effects.enabled
                                    ? (value) =>
                                          _setGain(band, value, end: true)
                                    : null,
                                semanticFormatterCallback: (value) =>
                                    '${value.toStringAsFixed(1)} decibels',
                              ),
                            ),
                          ),
                        ),
                        Text(label, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      headroom > 0 && effects.enabled
                          ? 'PORTA lowers the level by ${headroom.toStringAsFixed(1)} dB so boosted bands can’t clip.'
                          : '±${maxBandGain.round()} dB per band. 0 dB leaves a band unchanged.',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                  TextButton(
                    onPressed: effects.enabled ? _savePreset : null,
                    child: const Text('Save preset'),
                  ),
                ],
              ),
            ),
            const Divider(height: 32),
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
                          ? (value) => _change(effects.copyWith(balance: value))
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
            SwitchListTile(
              title: const Text('Mono'),
              subtitle: const Text('Plays both channels in each ear.'),
              value: effects.mono,
              onChanged: effects.enabled
                  ? (value) =>
                        _change(effects.copyWith(mono: value), immediate: true)
                  : null,
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                'Gapless playback, dynamic volume normalisation and spatial effects are not available in this version. Crossfade and ReplayGain settings are in Audio settings.',
              ),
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
