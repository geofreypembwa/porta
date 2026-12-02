import 'dart:math' as math;

/// The equalizer's bands, in hertz. These are the ten ISO octave centres.
/// Each one is a real peaking filter applied by the audio engine (FFmpeg's
/// `equalizer` filter through mpv's `af` property), not a display.
const equalizerBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Gain limits in decibels. Kept conservative to avoid distortion.
const maxBandGain = 12.0;
const maxBassGain = 12.0;

String bandLabel(int hertz) => hertz >= 1000
    ? '${hertz % 1000 == 0 ? hertz ~/ 1000 : hertz / 1000} kHz'
    : '$hertz Hz';

/// Built-in presets, defined for [equalizerBands].
const equalizerPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Bass boost': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Treble boost': [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  'Vocal': [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1],
  'Acoustic': [3, 3, 2, 1, 1, 1, 2, 2, 2, 1],
  'Classical': [4, 3, 2, 1, -1, -1, 0, 2, 3, 4],
  'Dance': [5, 4, 2, 0, 0, -1, -2, -2, 0, 2],
  'Jazz': [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  'Pop': [-1, 0, 2, 3, 4, 3, 1, 0, -1, -1],
  'Rock': [4, 3, 2, 1, -1, -1, 1, 2, 3, 4],
  'Electronic': [4, 4, 1, 0, -2, 1, 0, 1, 3, 4],
};

/// The listener's sound settings. Persisted by AudioStore.
class AudioEffects {
  const AudioEffects({
    this.enabled = false,
    this.preset = 'Flat',
    this.gains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.bass = 0,
    this.balance = 0,
    this.mono = false,
    this.custom = const {},
  });

  /// Master switch for everything below.
  final bool enabled;

  /// The preset the gains came from, or 'Custom' after manual changes.
  final String preset;

  /// One gain in dB per entry of [equalizerBands].
  final List<double> gains;

  /// Low-shelf boost in dB around 100 Hz.
  final double bass;

  /// −1 (left) to 1 (right).
  final double balance;

  /// Mix both channels to each speaker.
  final bool mono;

  /// Presets the listener saved, by name.
  final Map<String, List<double>> custom;

  bool get changesSound =>
      enabled &&
      (gains.any((gain) => gain != 0) || bass != 0 || balance != 0 || mono);

  /// Gains clamped to the band count and limits, for untrusted stored data.
  static List<double> cleanGains(Object? value) {
    final list = value is List ? value : const [];
    return [
      for (var i = 0; i < equalizerBands.length; i++)
        i < list.length && list[i] is num
            ? (list[i] as num).toDouble().clamp(-maxBandGain, maxBandGain)
            : 0.0,
    ];
  }

  static AudioEffects decode(Object? value) {
    if (value is! Map<String, dynamic>) return const AudioEffects();
    final custom = <String, List<double>>{};
    if (value['custom'] case final Map<String, dynamic> saved) {
      for (final MapEntry(:key, :value) in saved.entries.take(30)) {
        if (key.trim().isNotEmpty) custom[key] = cleanGains(value);
      }
    }
    double number(String key, double min, double max) => switch (value[key]) {
      final num n => n.toDouble().clamp(min, max),
      _ => 0,
    };
    return AudioEffects(
      enabled: value['enabled'] == true,
      preset: value['preset'] is String ? value['preset'] as String : 'Flat',
      gains: cleanGains(value['gains']),
      bass: number('bass', 0, maxBassGain),
      balance: number('balance', -1, 1),
      mono: value['mono'] == true,
      custom: custom,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'preset': preset,
    'gains': gains,
    'bass': bass,
    'balance': balance,
    'mono': mono,
    'custom': custom,
  };

  AudioEffects copyWith({
    bool? enabled,
    String? preset,
    List<double>? gains,
    double? bass,
    double? balance,
    bool? mono,
    Map<String, List<double>>? custom,
  }) => AudioEffects(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    gains: gains ?? this.gains,
    bass: bass ?? this.bass,
    balance: balance ?? this.balance,
    mono: mono ?? this.mono,
    custom: custom ?? this.custom,
  );

  /// The gains of a built-in or saved preset, or null.
  List<double>? presetGains(String name) =>
      equalizerPresets[name] ?? custom[name];
}

/// The headroom applied before the filters: the largest boost, so the
/// combined filters cannot raise the signal above its original peak level.
double headroomFor(AudioEffects effects) {
  final boost = [
    ...effects.gains,
    effects.bass,
  ].fold<double>(0, (largest, gain) => math.max(largest, gain));
  return boost;
}

/// The mpv `af` value for [effects]. Empty when nothing changes the sound,
/// which removes every filter.
///
/// Example: `lavfi=[volume=-4.0dB,equalizer=f=31:t=o:w=1:g=4.0,…]`.
String effectsChain(AudioEffects effects) {
  if (!effects.changesSound) return '';
  String fixed(double value) => value.toStringAsFixed(1);
  final filters = <String>[];
  final headroom = headroomFor(effects);
  if (headroom > 0) filters.add('volume=-${fixed(headroom)}dB');
  for (var i = 0; i < equalizerBands.length; i++) {
    final gain = effects.gains[i];
    if (gain != 0) {
      filters.add('equalizer=f=${equalizerBands[i]}:t=o:w=1:g=${fixed(gain)}');
    }
  }
  if (effects.bass > 0) filters.add('bass=g=${fixed(effects.bass)}:f=100');
  if (effects.mono) {
    filters.add('pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1');
  }
  if (effects.balance != 0) {
    filters.add(
      'stereotools=balance_out=${effects.balance.toStringAsFixed(2)}',
    );
  }
  return 'lavfi=[${filters.join(',')}]';
}

/// Whether the engine reports the sound filters as active.
enum EffectsStatus {
  /// No track is loaded; settings apply when one starts.
  idle,

  /// The engine accepted the filter chain and reports it.
  applied,

  /// Effects are off or flat, so no filter is needed.
  bypassed,

  /// The engine rejected the filters. Its build does not include them.
  unsupported,
}
