import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/presentation/audio_settings_screen.dart';
import 'package:porta/features/audio/domain/equalizer.dart';
import 'package:porta/features/media/play_queue.dart';

import 'audio_controller_test.dart' show Harness, song, settle;

void main() {
  final tracks = [song('a.mp3'), song('b.mp3'), song('c.mp3')];

  /// Plays the first track and moves it to five seconds before its end.
  Future<Harness> nearEnd({
    bool gapless = true,
    int crossfade = 0,
    int start = 0,
  }) async {
    final h = Harness();
    await h.store.setGapless(gapless);
    await h.store.setCrossfadeSeconds(crossfade);
    await h.controller.playTracks(tracks, start: start);
    await settle();
    h.player.advance(const Duration(minutes: 2, seconds: 55));
    await settle();
    return h;
  }

  test('the next track is made ready before the current one ends', () async {
    final h = await nearEnd();
    expect(h.players, hasLength(2));
    expect(h.opened, ['a.mp3', 'b.mp3']);
    expect(h.players.last.state.playing, isFalse, reason: 'waits its turn');
    expect(h.current, 'a.mp3');
  });

  test('when the track ends the prepared one plays at once', () async {
    final h = await nearEnd();
    final first = h.players.first;
    final second = h.players.last;
    first.finish();
    await settle();
    expect(h.current, 'b.mp3');
    expect(second.state.playing, isTrue);
    expect(first.disposed, isTrue);
    expect(h.players, hasLength(2), reason: 'no second player for b.mp3');
    expect(h.opened, ['a.mp3', 'b.mp3'], reason: 'b.mp3 opened only once');
    expect(h.released, ['a.mp3']);
    // It keeps going like any track: the next one is prepared in turn.
    second.advance(const Duration(minutes: 2, seconds: 56));
    await settle();
    expect(h.players, hasLength(3));
    second.finish();
    await settle();
    expect(h.current, 'c.mp3');
    expect(h.players.last.state.playing, isTrue);
  });

  test(
    'without gapless nothing is prepared and the next loads after',
    () async {
      final h = await nearEnd(gapless: false);
      expect(h.players, hasLength(1));
      h.player.finish();
      await settle();
      expect(h.current, 'b.mp3');
      expect(h.players, hasLength(2));
    },
  );

  test('crossfade keeps its own overlap and prepares nothing early', () async {
    final h = await nearEnd(crossfade: 4);
    // The crossfade itself starts the next player; it plays, not waits.
    expect(h.players.length, lessThanOrEqualTo(2));
    if (h.players.length == 2) {
      expect(h.players.last.state.playing, isTrue);
    }
  });

  test(
    'pressing Next drops the prepared track and plays the right one',
    () async {
      final h = await nearEnd();
      final prepared = h.players.last;
      await h.controller.next();
      await settle();
      expect(prepared.disposed, isTrue);
      expect(h.current, 'b.mp3');
      expect(h.controller.playing, isTrue);
      expect(h.players.where((p) => !p.disposed), hasLength(1));
    },
  );

  test('stopping after this track drops the prepared one and stops', () async {
    final h = await nearEnd();
    final prepared = h.players.last;
    h.controller.stopAfterEntry(h.controller.queue.current!.id);
    h.players.first.finish();
    await settle();
    expect(h.current, 'a.mp3');
    expect(prepared.disposed, isTrue);
    expect(h.controller.playing, isFalse);
  });

  test('a queue change before the end plays what is now next', () async {
    final h = await nearEnd();
    final prepared = h.players.last;
    // Play "c.mp3" next instead of b.mp3.
    h.controller.queue.move(2, 1);
    await settle();
    h.players.first.finish();
    await settle();
    expect(h.current, 'c.mp3');
    expect(
      prepared.disposed,
      isTrue,
      reason: 'b.mp3 was prepared but is not next',
    );
    expect(h.players.last.state.playing, isTrue);
  });

  test(
    'sound settings changed while waiting still reach the next track',
    () async {
      final h = await nearEnd();
      await h.controller.setEffects(
        const AudioEffects(enabled: true, preamp: 3),
      );
      await h.controller.setRate(1.5);
      final second = h.players.last;
      h.players.first.finish();
      await settle();
      expect(second.properties['af'], contains('volume=3.0dB'));
      expect(second.state.rate, 1.5);
      expect(second.state.playing, isTrue);
    },
  );

  test('repeat one starts the same track again without loading it', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    h.controller.queue.repeat = QueueRepeat.one;
    h.player.advance(const Duration(minutes: 2, seconds: 55));
    await settle();
    expect(h.players, hasLength(2));
    h.players.first.finish();
    await settle();
    expect(h.current, 'a.mp3');
    expect(h.players.last.state.playing, isTrue);
    expect(h.opened, ['a.mp3', 'a.mp3']);
  });

  testWidgets('Audio settings has both switches and saves them', (
    tester,
  ) async {
    final h = Harness();
    final services = AudioServices(store: h.store, controller: h.controller);
    addTearDown(() {
      h.controller.dispose();
      h.store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AudioScope(
          services: services,
          child: const AudioSettingsScreen(),
        ),
      ),
    );
    final gapless = find.byKey(const ValueKey('gapless-switch'));
    final mix = find.byKey(const ValueKey('mix-switch'));
    // The list builds only what is near the screen, so scroll to the switch.
    await tester.scrollUntilVisible(gapless, 200);
    await tester.ensureVisible(gapless);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(gapless).value, isTrue);
    expect(tester.widget<SwitchListTile>(mix).value, isFalse);
    await tester.tap(gapless);
    await tester.pumpAndSettle();
    expect(h.store.gapless, isFalse);
    await tester.scrollUntilVisible(mix, 100);
    await tester.ensureVisible(mix);
    await tester.pumpAndSettle();
    await tester.tap(mix);
    await tester.pumpAndSettle();
    expect(h.store.mixWithOthers, isTrue);
  });
}
