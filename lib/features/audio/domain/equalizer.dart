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
  // Essentials
  'Bass boost': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Bass reducer': [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0],
  'Treble boost': [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  'Treble reducer': [0, 0, 0, 0, 0, -1, -2, -4, -5, -6],
  'Loudness': [5, 4, 2, 0, -1, -1, 0, 2, 4, 5],
  'Clarity': [-2, -2, -1, 0, 0, 1, 3, 4, 4, 3],
  'Warm': [3, 3, 2, 2, 1, 0, -1, -2, -3, -4],
  // Voice
  'Vocal': [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1],
  'Speech': [-6, -5, -3, 0, 2, 4, 5, 4, 1, -2],
  'Audiobook': [-3, -2, 0, 2, 3, 3, 3, 2, 0, -1],
  'Choir': [-1, 0, 1, 2, 3, 3, 3, 2, 2, 1],
  // Genres
  'Acoustic': [3, 3, 2, 1, 1, 1, 2, 2, 2, 1],
  'Classical': [4, 3, 2, 1, -1, -1, 0, 2, 3, 4],
  'Dance': [5, 4, 2, 0, 0, -1, -2, -2, 0, 2],
  'Electronic': [4, 4, 1, 0, -2, 1, 0, 1, 3, 4],
  'Hip-hop': [6, 5, 3, 3, 1, -1, 0, 1, 2, 3],
  'Jazz': [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  'Latin': [4, 3, 0, 0, -1, -1, -1, 0, 3, 4],
  'Lounge': [-3, -1, 0, 1, 3, 2, 0, -1, 2, 1],
  'Metal': [4, 3, 1, -1, -3, -2, 2, 4, 5, 4],
  'Piano': [-1, 0, 1, 2, 1, 2, 3, 3, 2, 2],
  'Pop': [-1, 0, 2, 3, 4, 3, 1, 0, -1, -1],
  'R&B': [5, 4, 2, 1, -1, -1, 2, 2, 1, 2],
  'Reggae': [0, 0, -1, -3, 0, 3, 3, 1, 0, 0],
  'Rock': [4, 3, 2, 1, -1, -1, 1, 2, 3, 4],
  // Listening situations
  'Late night': [-4, -3, -1, 0, 2, 3, 3, 2, 0, -2],
  'Small speakers': [-4, -2, 3, 4, 3, 1, 0, 1, 2, 2],
  'Headphones': [3, 2, 1, 0, -1, -1, 0, 2, 3, 3],
  'Live': [-3, 0, 2, 3, 3, 3, 2, 1, 1, 0],
};

/// The built-in presets grouped for browsing, in display order. Every preset
/// above appears in exactly one group.
const equalizerPresetGroups = <String, List<String>>{
  'Essentials': [
    'Flat',
    'Bass boost',
    'Bass reducer',
    'Treble boost',
    'Treble reducer',
    'Loudness',
    'Clarity',
    'Warm',
  ],
  'Voice': ['Vocal', 'Speech', 'Audiobook', 'Choir'],
  'Genres': [
    'Acoustic',
    'Classical',
    'Dance',
    'Electronic',
    'Hip-hop',
    'Jazz',
    'Latin',
    'Lounge',
    'Metal',
    'Piano',
    'Pop',
    'R&B',
    'Reggae',
    'Rock',
  ],
  'Listening': ['Late night', 'Small speakers', 'Headphones', 'Live'],
};

/// Limits for the tone controls, in decibels.
const maxPreampGain = 12.0;

/// The largest volume boost, as a percentage of the original level.
const maxVolumeBoost = 200;

/// The gain, in decibels, of a volume boost of [percent] (100 is no change).
double boostGainDb(int percent) =>
    percent <= 100 ? 0 : 20 * math.log(percent / 100) / math.ln10;
const maxToneGain = 12.0;

/// The stereo width range: 1 leaves the stereo image alone, 0 is mono and 2
/// doubles the difference between the channels.
const minStereoWidth = 0.0;
const maxStereoWidth = 2.0;

/// The listener's sound settings. Persisted by AudioStore.
class AudioEffects {
  const AudioEffects({
    this.enabled = false,
    this.preset = 'Flat',
    this.gains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.bass = 0,
    this.treble = 0,
    this.preamp = 0,
    this.balance = 0,
    this.width = 1,
    this.mono = false,
    this.limiter = false,
    this.night = false,
    this.custom = const {},
  });

  /// Master switch for everything below.
  final bool enabled;

  /// The preset the gains came from, or 'Custom' after manual changes.
  final String preset;

  /// One gain in dB per entry of [equalizerBands].
  final List<double> gains;

  /// Low-shelf gain in dB around 100 Hz. Negative values cut the bass.
  final double bass;

  /// High-shelf gain in dB around 8 kHz. Negative values soften the top end.
  final double treble;

  /// Gain in dB applied to the whole signal before the filters. PORTA adds
  /// its own headroom on top, so a boost here cannot clip the bands.
  final double preamp;

  /// −1 (left) to 1 (right).
  final double balance;

  /// Stereo width: 1 is unchanged, 0 is mono, up to [maxStereoWidth].
  final double width;

  /// Mix both channels to each speaker.
  final bool mono;

  /// Stops peaks from clipping, which matters most with boosted bands.
  final bool limiter;

  /// Evens out loud and quiet passages, for listening at low volume.
  final bool night;

  /// Presets the listener saved, by name.
  final Map<String, List<double>> custom;

  bool get changesSound =>
      enabled &&
      (gains.any((gain) => gain != 0) ||
          bass != 0 ||
          treble != 0 ||
          preamp != 0 ||
          balance != 0 ||
          width != 1 ||
          mono ||
          limiter ||
          night);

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
    double number(String key, double min, double max, [double empty = 0]) =>
        switch (value[key]) {
          final num n => n.toDouble().clamp(min, max),
          _ => empty,
        };
    return AudioEffects(
      enabled: value['enabled'] == true,
      preset: value['preset'] is String ? value['preset'] as String : 'Flat',
      gains: cleanGains(value['gains']),
      bass: number('bass', -maxBassGain, maxBassGain),
      treble: number('treble', -maxToneGain, maxToneGain),
      preamp: number('preamp', -maxPreampGain, maxPreampGain),
      balance: number('balance', -1, 1),
      width: number('width', minStereoWidth, maxStereoWidth, 1),
      mono: value['mono'] == true,
      limiter: value['limiter'] == true,
      night: value['night'] == true,
      custom: custom,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'preset': preset,
    'gains': gains,
    'bass': bass,
    'treble': treble,
    'preamp': preamp,
    'balance': balance,
    'width': width,
    'mono': mono,
    'limiter': limiter,
    'night': night,
    'custom': custom,
  };

  AudioEffects copyWith({
    bool? enabled,
    String? preset,
    List<double>? gains,
    double? bass,
    double? treble,
    double? preamp,
    double? balance,
    double? width,
    bool? mono,
    bool? limiter,
    bool? night,
    Map<String, List<double>>? custom,
  }) => AudioEffects(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    gains: gains ?? this.gains,
    bass: bass ?? this.bass,
    treble: treble ?? this.treble,
    preamp: preamp ?? this.preamp,
    balance: balance ?? this.balance,
    width: width ?? this.width,
    mono: mono ?? this.mono,
    limiter: limiter ?? this.limiter,
    night: night ?? this.night,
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
    effects.treble,
  ].fold<double>(0, (largest, gain) => math.max(largest, gain));
  return boost;
}

/// The change in level PORTA applies to the whole signal: the preamp, less
/// the headroom that keeps boosted bands from clipping.
double outputLevelDb(AudioEffects effects) =>
    effects.preamp - headroomFor(effects);

/// An estimate of how much [effects] lifts or lowers [hertz], in decibels,
/// for drawing the response curve. Each band is treated as a bell about an
/// octave wide, the bass and treble as shelves. It ignores the overall level
/// (see [outputLevelDb]) and is a guide to the shape, not a measurement.
double equalizerResponseDb(AudioEffects effects, double hertz) {
  var total = 0.0;
  for (var i = 0; i < equalizerBands.length; i++) {
    final octaves = math.log(hertz / equalizerBands[i]) / math.ln2;
    total += effects.gains[i] * math.exp(-0.5 * math.pow(octaves / 0.5, 2));
  }
  final low = hertz / 100;
  total += effects.bass / (1 + low * low);
  final high = 8000 / hertz;
  total += effects.treble / (1 + high * high);
  return total;
}

/// The mpv `af` value for [effects]. Empty when nothing changes the sound,
/// which removes every filter.
///
/// Example: `lavfi=[volume=-4.0dB,equalizer=f=31:t=o:w=1:g=4.0,…]`.
///
/// [boostPercent] is the volume boost, which applies whether or not the
/// equalizer is on. Above 100 it raises the whole signal, and a limiter is
/// always added so the louder peaks do not clip.
String effectsChain(AudioEffects effects, {int boostPercent = 100}) {
  final boost = boostGainDb(boostPercent);
  if (!effects.changesSound && boost == 0) return '';
  String fixed(double value) => value.toStringAsFixed(1);
  final filters = <String>[];
  if (!effects.changesSound) {
    return 'lavfi=[volume=${fixed(boost)}dB,alimiter=limit=0.97]';
  }
  // The preamp plus the headroom that keeps boosted bands from clipping.
  final level = effects.preamp - headroomFor(effects) + boost;
  if (level != 0) filters.add('volume=${fixed(level)}dB');
  for (var i = 0; i < equalizerBands.length; i++) {
    final gain = effects.gains[i];
    if (gain != 0) {
      filters.add('equalizer=f=${equalizerBands[i]}:t=o:w=1:g=${fixed(gain)}');
    }
  }
  if (effects.bass != 0) filters.add('bass=g=${fixed(effects.bass)}:f=100');
  if (effects.treble != 0) {
    filters.add('treble=g=${fixed(effects.treble)}:f=8000');
  }
  if (effects.mono) {
    filters.add('pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1');
  } else if (effects.width != 1) {
    filters.add('extrastereo=m=${effects.width.toStringAsFixed(2)}');
  }
  if (effects.balance != 0) {
    filters.add(
      'stereotools=balance_out=${effects.balance.toStringAsFixed(2)}',
    );
  }
  if (effects.night) {
    filters.add(
      'acompressor=threshold=0.125:ratio=3:attack=20:release=300:makeup=2',
    );
  }
  if (effects.limiter || boost > 0) filters.add('alimiter=limit=0.97');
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
