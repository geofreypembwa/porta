import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/equalizer.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

final song = AudioTrack(
  reference: Uri.file('/music/Morning Song.mp3'),
  details: const FileDetails(name: 'Morning Song.mp3'),
  tags: const AudioTags(title: 'Morning Song', artist: 'The Band'),
);

Future<({AudioServices audio, List<FakePlayer> players, Finder sheet})> open(
  WidgetTester tester, {
  Size size = const Size(412, 915),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final store = AudioStore();
  final players = <FakePlayer>[];
  final audio = AudioServices(
    store: store,
    controller: AudioController(
      store: store,
      open: (track) async => SelectedFile(
        details: track.details,
        access: TestFileAccess(Uint8List(0)),
        reference: track.reference,
      ),
      createPlayer: (file) {
        final player = FakePlayer(file);
        players.add(player);
        return player;
      },
    ),
  );
  await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
  unawaited(audio.controller.playTracks([song]));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  await tester.pumpAndSettle();
  await tester.tap(
    find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.text('Morning Song'),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Equalizer'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pumpAndSettle();
  return (
    audio: audio,
    players: players,
    sheet: find.byKey(const ValueKey('eq-switch')),
  );
}

/// Waits out the short delay before a slider's change reaches the engine.
Future<void> settleEngine(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 500));
}

/// Scrolls to a control in the long sheet, then taps it.
Future<void> tapKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(finder);
}

Future<void> show(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'the sheet opens with the curve, groups and the shortcuts on top',
    (tester) async {
      final (:audio, :players, :sheet) = await open(tester);
      expect(sheet, findsOneWidget);
      expect(find.byKey(const ValueKey('eq-curve')), findsOneWidget);
      for (final group in equalizerPresetGroups.keys) {
        expect(find.byKey(ValueKey('eq-category-$group')), findsOneWidget);
      }
      expect(
        find.byKey(const ValueKey('eq-category-Mine')),
        findsNothing,
        reason: 'no saved presets yet',
      );
      // Speed and Sleep stay quick to reach: above the curve, not at the end.
      expect(
        tester.getTopLeft(find.byTooltip('Sleep timer')).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('eq-curve'))).dy),
      );
      expect(audio.store.effects.enabled, isFalse);
      expect(find.text('Equalizer · Off'), findsOneWidget);
    },
  );

  testWidgets('categories show their own presets and choosing one applies it', (
    tester,
  ) async {
    final (:audio, :players, sheet: _) = await open(tester);
    expect(find.byKey(const ValueKey('eq-preset-Bass boost')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-preset-Jazz')), findsNothing);

    await tapKey(tester, const ValueKey('eq-category-Genres'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('eq-preset-Jazz')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-preset-Bass boost')), findsNothing);

    await show(tester, find.byKey(const ValueKey('eq-preset-Jazz')));
    await tapKey(tester, const ValueKey('eq-preset-Jazz'));
    await settleEngine(tester);
    expect(audio.store.effects.enabled, isTrue);
    expect(audio.store.effects.preset, 'Jazz');
    expect(audio.store.effects.gains, equalizerPresets['Jazz']);
    expect(players.last.properties['af'], contains('equalizer=f=31'));
    expect(find.text('Equalizer · Jazz'), findsOneWidget);
  });

  testWidgets(
    'moving the preamp switches the equalizer on and reaches the engine',
    (tester) async {
      final (:audio, :players, sheet: _) = await open(tester);
      final preamp = find.byKey(const ValueKey('eq-preamp'));
      await show(tester, preamp);
      expect(audio.store.effects.enabled, isFalse);
      expect(find.text('Output level unchanged'), findsOneWidget);

      await tester.tapAt(tester.getCenter(preamp) + const Offset(100, 0));
      await tester.pump(const Duration(milliseconds: 300));
      await settleEngine(tester);
      expect(audio.store.effects.preamp, greaterThan(0));
      expect(
        audio.store.effects.enabled,
        isTrue,
        reason: 'it switched itself on',
      );
      expect(players.last.properties['af'], contains('volume='));
      await show(tester, find.byKey(const ValueKey('eq-level')));
      expect(find.textContaining('Output level +'), findsOneWidget);
    },
  );

  testWidgets('double-tapping a control’s name puts it back to normal', (
    tester,
  ) async {
    final (:audio, :players, sheet: _) = await open(tester);
    final bass = find.byKey(const ValueKey('eq-bass'));
    await show(tester, bass);
    await tester.tapAt(tester.getCenter(bass) - const Offset(100, 0));
    await settleEngine(tester);
    expect(audio.store.effects.bass, lessThan(0), reason: 'bass can cut');

    final label = find.byKey(const ValueKey('eq-bass-label'));
    await show(tester, label);
    await tester.tap(label);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(label);
    await settleEngine(tester);
    expect(audio.store.effects.bass, 0);
    expect(
      audio.store.effects.enabled,
      isFalse,
      reason: 'nothing left to apply',
    );
  });

  testWidgets(
    'the switches change the sound, and Mono turns the width control off',
    (tester) async {
      final (:audio, :players, sheet: _) = await open(tester);
      for (final id in ['night', 'limiter']) {
        await show(tester, find.byKey(ValueKey('eq-$id')));
        await tapKey(tester, ValueKey('eq-$id'));
        await settleEngine(tester);
      }
      expect(audio.store.effects.night, isTrue);
      expect(audio.store.effects.limiter, isTrue);
      expect(players.last.properties['af'], contains('acompressor='));
      expect(players.last.properties['af'], contains('alimiter='));

      final width = find.byKey(const ValueKey('eq-width'));
      await show(tester, width);
      expect(tester.widget<Slider>(width).onChanged, isNotNull);
      await tapKey(tester, const ValueKey('eq-mono'));
      await settleEngine(tester);
      expect(audio.store.effects.mono, isTrue);
      expect(tester.widget<Slider>(width).onChanged, isNull);
    },
  );

  testWidgets('Volume boost works with the equalizer off and reaches the '
      'engine with a limiter', (tester) async {
    final (:audio, :players, sheet: _) = await open(tester);
    expect(audio.store.effects.enabled, isFalse);
    await show(tester, find.byKey(const ValueKey('eq-boost-label')));
    final slider = find.byKey(const ValueKey('eq-boost'));
    expect(tester.widget<Slider>(slider).value, 100);
    // Tap its far end: 200 percent.
    final box = tester.getRect(slider);
    await tester.tapAt(Offset(box.right - 20, box.center.dy));
    await settleEngine(tester);
    expect(audio.store.volumeBoost, 200);
    expect(players.last.properties['af'], contains('volume=6.0dB'));
    expect(players.last.properties['af'], contains('alimiter='));
    expect(find.text('200%'), findsOneWidget);
    expect(find.text('Output level +6.0 dB'), findsOneWidget);
    expect(
      find.text('Off. Only the volume boost applies.'),
      findsOneWidget,
      reason: 'the equalizer itself stays off',
    );

    // A double tap on its label puts it back to 100 percent.
    await tester.tap(find.byKey(const ValueKey('eq-boost-label')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('eq-boost-label')));
    await settleEngine(tester);
    expect(audio.store.volumeBoost, 100);
    expect(players.last.properties['af'], '');
  });

  testWidgets('Reset clears every control and turns the equalizer off', (
    tester,
  ) async {
    final (:audio, :players, sheet: _) = await open(tester);
    await audio.controller.setEffects(
      AudioEffects(
        enabled: true,
        preset: 'Rock',
        gains: equalizerPresets['Rock']!,
        bass: 4,
        treble: -3,
        preamp: 2,
        width: 1.6,
        night: true,
        limiter: true,
        mono: true,
      ),
    );
    // Reopen the sheet so it reads the saved settings.
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Equalizer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();

    await show(tester, find.byKey(const ValueKey('eq-reset')));
    await tapKey(tester, const ValueKey('eq-reset'));
    await settleEngine(tester);
    final e = audio.store.effects;
    expect(e.enabled, isFalse);
    expect(e.gains.every((g) => g == 0), isTrue);
    expect([e.bass, e.treble, e.preamp, e.balance], [0, 0, 0, 0]);
    expect(e.width, 1);
    expect([e.night, e.limiter, e.mono], [false, false, false]);
    expect(players.last.properties['af'], '');
  });

  testWidgets('a saved preset appears under Mine and can be chosen again', (
    tester,
  ) async {
    final (:audio, :players, sheet: _) = await open(tester);
    await tapKey(tester, const ValueKey('eq-category-Genres'));
    await tester.pumpAndSettle();
    await show(tester, find.byKey(const ValueKey('eq-preset-Rock')));
    await tapKey(tester, const ValueKey('eq-preset-Rock'));
    await settleEngine(tester);

    await show(tester, find.byKey(const ValueKey('eq-save')));
    await tapKey(tester, const ValueKey('eq-save'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'My road trip');
    await tester.tap(find.text('Save'));
    await settleEngine(tester);

    expect(audio.store.effects.custom.keys, ['My road trip']);
    expect(
      audio.store.effects.custom['My road trip'],
      equalizerPresets['Rock'],
    );
    expect(find.byKey(const ValueKey('eq-category-Mine')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('eq-preset-My road trip')),
      findsOneWidget,
      reason: 'the new group opens on the saved preset',
    );

    // Choose a built-in preset, then come back to the saved one.
    await tapKey(tester, const ValueKey('eq-category-Essentials'));
    await tester.pumpAndSettle();
    await tapKey(tester, const ValueKey('eq-preset-Warm'));
    await settleEngine(tester);
    expect(audio.store.effects.preset, 'Warm');
    await tapKey(tester, const ValueKey('eq-category-Mine'));
    await tester.pumpAndSettle();
    await tapKey(tester, const ValueKey('eq-preset-My road trip'));
    await settleEngine(tester);
    expect(audio.store.effects.gains, equalizerPresets['Rock']);
  });

  testWidgets('touching a band fader shapes the sound as a custom preset', (
    tester,
  ) async {
    final (:audio, :players, sheet: _) = await open(tester);
    final fader = find.bySemanticsLabel('1 kHz band');
    await show(tester, fader);
    await tester.drag(fader, const Offset(0, -40));
    await settleEngine(tester);
    expect(audio.store.effects.gains[5], greaterThan(0));
    expect(audio.store.effects.preset, 'Custom');
    expect(audio.store.effects.enabled, isTrue);
    expect(players.last.properties['af'], contains('equalizer=f=1000'));
  });
}
