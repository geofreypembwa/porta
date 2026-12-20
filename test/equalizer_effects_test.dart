import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/equalizer.dart';

void main() {
  group('presets', () {
    test('every preset has one gain for each band, within the limits', () {
      for (final MapEntry(:key, :value) in equalizerPresets.entries) {
        expect(value, hasLength(equalizerBands.length), reason: key);
        expect(
          value.every((gain) => gain.abs() <= maxBandGain),
          isTrue,
          reason: key,
        );
      }
    });

    test('the groups list every preset exactly once, with no stray names', () {
      final listed = [
        for (final group in equalizerPresetGroups.values) ...group,
      ];
      expect(listed.toSet(), hasLength(listed.length), reason: 'no repeats');
      expect(listed.toSet(), equalizerPresets.keys.toSet());
    });

    test('there is a real choice, and each preset shapes the sound', () {
      expect(equalizerPresets.length, greaterThanOrEqualTo(25));
      for (final MapEntry(:key, :value) in equalizerPresets.entries) {
        if (key == 'Flat') continue;
        expect(value.any((gain) => gain != 0), isTrue, reason: key);
      }
      // Opposite presets really are opposites.
      for (var i = 0; i < equalizerBands.length; i++) {
        expect(
          equalizerPresets['Bass reducer']![i],
          -equalizerPresets['Bass boost']![i],
        );
        expect(
          equalizerPresets['Treble reducer']![i],
          -equalizerPresets['Treble boost']![i],
        );
      }
    });
  });

  group('filter chain', () {
    test('new controls at rest add nothing', () {
      expect(effectsChain(const AudioEffects(enabled: true)), '');
    });

    test('volume boost works with the equalizer off and adds a limiter', () {
      expect(effectsChain(const AudioEffects(), boostPercent: 100), '');
      // 150 percent is a gain of about 3.5 dB, 200 percent about 6 dB.
      expect(
        effectsChain(const AudioEffects(), boostPercent: 150),
        'lavfi=[volume=3.5dB,alimiter=limit=0.97]',
      );
      expect(
        effectsChain(const AudioEffects(), boostPercent: 200),
        'lavfi=[volume=6.0dB,alimiter=limit=0.97]',
      );
      expect(boostGainDb(100), 0);
      expect(boostGainDb(50), 0, reason: 'never quieter than the original');
    });

    test('volume boost adds to the preamp and the limiter comes last', () {
      final chain = effectsChain(
        const AudioEffects(
          enabled: true,
          preamp: 2,
          bass: 0,
          gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        ),
        boostPercent: 200,
      );
      expect(chain, 'lavfi=[volume=8.0dB,alimiter=limit=0.97]');
      final withBand = effectsChain(
        AudioEffects(
          enabled: true,
          gains: const [0, 0, 0, 0, 0, 3, 0, 0, 0, 0],
        ),
        boostPercent: 200,
      );
      expect(withBand, endsWith(',alimiter=limit=0.97]'));
      expect(withBand, contains('volume=3.0dB'), reason: '6 dB less 3 dB');
    });

    test('the preamp is a gain on its own, with no band filters', () {
      expect(
        effectsChain(const AudioEffects(enabled: true, preamp: 3)),
        'lavfi=[volume=3.0dB]',
      );
      expect(
        effectsChain(const AudioEffects(enabled: true, preamp: -6)),
        'lavfi=[volume=-6.0dB]',
      );
    });

    test('the preamp and the headroom for boosted bands add up', () {
      final chain = effectsChain(
        const AudioEffects(
          enabled: true,
          preamp: 2,
          gains: [6, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        ),
      );
      expect(chain, startsWith('lavfi=[volume=-4.0dB,'));
    });

    test('bass and treble can cut as well as boost', () {
      final chain = effectsChain(
        const AudioEffects(enabled: true, bass: -4, treble: -3),
      );
      expect(chain, contains('bass=g=-4.0:f=100'));
      expect(chain, contains('treble=g=-3.0:f=8000'));
      // Cuts need no headroom.
      expect(chain, isNot(contains('volume=')));
    });

    test('a treble boost lowers the level so it cannot clip', () {
      expect(
        effectsChain(const AudioEffects(enabled: true, treble: 5)),
        contains('volume=-5.0dB'),
      );
    });

    test(
      'stereo width, the night compressor and the limiter each add a filter',
      () {
        final wide = effectsChain(
          const AudioEffects(enabled: true, width: 1.5),
        );
        expect(wide, 'lavfi=[extrastereo=m=1.50]');
        expect(
          effectsChain(const AudioEffects(enabled: true, night: true)),
          contains('acompressor='),
        );
        expect(
          effectsChain(const AudioEffects(enabled: true, limiter: true)),
          contains('alimiter=limit=0.97'),
        );
      },
    );

    test('mono wins over width, and the limiter comes last', () {
      final chain = effectsChain(
        const AudioEffects(
          enabled: true,
          mono: true,
          width: 1.8,
          night: true,
          limiter: true,
          balance: 0.5,
        ),
      );
      expect(chain, contains('pan=stereo'));
      expect(chain, isNot(contains('extrastereo')));
      expect(chain.indexOf('acompressor'), lessThan(chain.indexOf('alimiter')));
      expect(chain, endsWith('alimiter=limit=0.97]'));
    });

    test('everything is bypassed while the equalizer is off', () {
      expect(
        effectsChain(
          const AudioEffects(
            preamp: 6,
            treble: 4,
            width: 2,
            night: true,
            limiter: true,
          ),
        ),
        '',
      );
    });
  });

  group('saved settings', () {
    test('the new controls survive saving and loading', () {
      final original = AudioEffects(
        enabled: true,
        preset: 'Custom',
        bass: -3,
        treble: 4,
        preamp: -2.5,
        width: 1.4,
        limiter: true,
        night: true,
        gains: const [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
      );
      final back = AudioEffects.decode(original.toJson());
      expect(back.bass, -3);
      expect(back.treble, 4);
      expect(back.preamp, -2.5);
      expect(back.width, 1.4);
      expect(back.limiter, isTrue);
      expect(back.night, isTrue);
      expect(back.gains, original.gains);
    });

    test('older saved settings load with the new controls at rest', () {
      final old = AudioEffects.decode({
        'enabled': true,
        'preset': 'Rock',
        'gains': [4, 3, 2, 1, 0, -1, 1, 2, 3, 4],
        'bass': 3,
      });
      expect(old.treble, 0);
      expect(old.preamp, 0);
      expect(old.width, 1, reason: 'unchanged stereo, not mono');
      expect(old.limiter, isFalse);
      expect(old.night, isFalse);
    });

    test('stored values outside the limits are clamped', () {
      final wild = AudioEffects.decode({
        'bass': -90,
        'treble': 90,
        'preamp': 90,
        'width': 40,
      });
      expect(wild.bass, -maxBassGain);
      expect(wild.treble, maxToneGain);
      expect(wild.preamp, maxPreampGain);
      expect(wild.width, maxStereoWidth);
      expect(AudioEffects.decode({'width': -3}).width, minStereoWidth);
    });
  });

  group('response curve', () {
    test('a flat setting draws a flat line', () {
      for (final hertz in <double>[20, 100, 1000, 10000, 20000]) {
        expect(equalizerResponseDb(const AudioEffects(), hertz), 0);
      }
    });

    test('a boosted band peaks at its own frequency', () {
      final effects = AudioEffects(
        enabled: true,
        gains: const [0, 0, 0, 0, 0, 6, 0, 0, 0, 0],
      );
      final at = equalizerResponseDb(effects, 1000);
      expect(at, closeTo(6, 0.01));
      expect(equalizerResponseDb(effects, 250), lessThan(at / 4));
      expect(equalizerResponseDb(effects, 4000), lessThan(at / 4));
      expect(
        equalizerResponseDb(effects, 1000),
        greaterThan(equalizerResponseDb(effects, 1400)),
      );
    });

    test('bass lifts the low end and treble the high end', () {
      const bass = AudioEffects(enabled: true, bass: 8);
      expect(equalizerResponseDb(bass, 40), greaterThan(5));
      expect(equalizerResponseDb(bass, 8000), lessThan(0.1));
      const treble = AudioEffects(enabled: true, treble: 8);
      expect(equalizerResponseDb(treble, 16000), greaterThan(5));
      expect(equalizerResponseDb(treble, 100), lessThan(0.1));
      const cut = AudioEffects(enabled: true, bass: -8);
      expect(equalizerResponseDb(cut, 40), lessThan(-5));
    });

    test('the output level is the preamp less the headroom', () {
      expect(outputLevelDb(const AudioEffects()), 0);
      expect(outputLevelDb(const AudioEffects(preamp: 3)), 3);
      expect(
        outputLevelDb(
          AudioEffects(preamp: 1, gains: const [5, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ),
        -4,
      );
    });
  });
}
