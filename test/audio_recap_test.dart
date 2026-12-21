import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/listening_recap.dart';
import 'package:porta/features/audio/presentation/audio_settings_screen.dart';
import 'package:porta/features/audio/presentation/recap_screen.dart';

import 'audio_controller_test.dart' show Harness, song, settle;

void main() {
  final a = song('a');
  final b = song('b');

  test('listening adds up by month, track and artist', () {
    final store = AudioStore();
    store.addListening(
      a,
      const Duration(minutes: 10),
      now: DateTime(2026, 3, 5),
    );
    store.addListening(a, Duration.zero, play: true, now: DateTime(2026, 3, 5));
    store.addListening(
      b,
      const Duration(minutes: 5),
      now: DateTime(2026, 7, 1),
    );
    store.addListening(
      b,
      const Duration(minutes: 20),
      now: DateTime(2025, 12, 31),
    );
    expect(store.recapYears, [2026, 2025]);
    final year = store.recapFor(2026);
    expect(year.milliseconds, const Duration(minutes: 15).inMilliseconds);
    expect(year.plays, 1);
    expect(
      year.monthMilliseconds[2],
      const Duration(minutes: 10).inMilliseconds,
    );
    expect(
      year.monthMilliseconds[6],
      const Duration(minutes: 5).inMilliseconds,
    );
    expect(year.busiestMonth, 3);
    expect(year.topTracks().first.title, 'a');
    expect(year.tracks, hasLength(2));
    expect(
      store.recapFor(2025).milliseconds,
      const Duration(minutes: 20).inMilliseconds,
    );
    expect(store.recapFor(2024).isEmpty, isTrue);
  });

  test(
    'nothing is added while Count plays is off, and clearing resets',
    () async {
      final store = AudioStore();
      await store.setCountStatistics(false);
      store.addListening(a, const Duration(minutes: 1));
      expect(store.recapYears, isEmpty);
      await store.setCountStatistics(true);
      store.addListening(a, const Duration(minutes: 1));
      expect(store.recapYears, isNotEmpty);
      store.clearStatistics();
      expect(store.recapYears, isEmpty);
    },
  );

  test('a month keeps at most its most listened tracks', () {
    final month = RecapMonth();
    for (var i = 0; i < RecapMonth.maxTracks + 20; i++) {
      month.add('t$i', 'T$i', '', 1000 + i, false);
    }
    expect(month.tracks, hasLength(RecapMonth.maxTracks));
    expect(month.tracks.containsKey('t${RecapMonth.maxTracks + 19}'), isTrue);
    expect(month.tracks.containsKey('t0'), isFalse);
  });

  test('stored recap survives a restart and bad data is made safe', () async {
    final directory = await Directory.systemTemp.createTemp('porta-recap-');
    addTearDown(() => directory.delete(recursive: true));
    AudioStore open() => AudioStore(
      data: JsonFile(
        () async => File('${directory.path}/audio.json'),
        maxBytes: 1 << 20,
      ),
      catalog: JsonFile(
        () async => File('${directory.path}/catalog.json'),
        maxBytes: 1 << 20,
      ),
    );
    final store = open();
    await store.load();
    store.addListening(
      a,
      const Duration(minutes: 3),
      play: true,
      now: DateTime(2026, 5, 2),
    );
    await store.flush();
    final reopened = open();
    await reopened.load();
    final year = reopened.recapFor(2026);
    expect(year.milliseconds, const Duration(minutes: 3).inMilliseconds);
    expect(year.plays, 1);
    expect(year.topTracks().single.title, 'a');

    final hostile = RecapMonth.decode({
      'ms': -5,
      'plays': 'many',
      'tracks': {
        'x': {'t': 'y' * 500, 'a': 7, 'ms': double.infinity, 'p': -1},
        'z': 'nonsense',
      },
    })!;
    expect(hostile.milliseconds, 0);
    expect(hostile.plays, 0);
    expect(hostile.tracks, hasLength(1));
    expect(hostile.tracks['x']!.title.length, 200);
    expect(hostile.tracks['x']!.milliseconds, 0);
    expect(RecapMonth.decode('text'), isNull);
  });

  test('playing music adds listening time and one play after half', () async {
    final h = Harness(duration: const Duration(seconds: 60));
    await h.controller.playTracks([a, b]);
    await settle();
    final playing = h.player;
    for (var i = 0; i < 40; i++) {
      playing.advance(const Duration(seconds: 1));
    }
    await settle();
    final year = h.store.recapFor(DateTime.now().year);
    expect(year.milliseconds, closeTo(40000, 1500));
    expect(year.plays, 1);
    expect(year.topTracks().single.title, 'a');
  });

  testWidgets('the Recap screen shows the year and switches years', (
    tester,
  ) async {
    final h = Harness();
    h.store.addListening(
      a,
      const Duration(hours: 2, minutes: 5),
      now: DateTime(2026, 3, 5),
    );
    h.store.addListening(
      b,
      const Duration(minutes: 40),
      now: DateTime(2025, 6, 5),
    );
    final services = AudioServices(store: h.store, controller: h.controller);
    addTearDown(() {
      h.controller.dispose();
      h.store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AudioScope(services: services, child: const RecapScreen()),
      ),
    );
    expect(find.byKey(const ValueKey('recap-total')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('recap-total')),
        matching: find.text('2 h 5 min'),
      ),
      findsNothing,
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('recap-total'))).data,
      '2 h 5 min',
    );
    expect(find.text('a'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recap-year-2025')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('recap-total'))).data,
      '40 min',
    );
    expect(find.text('b'), findsOneWidget);
    expect(find.text('a'), findsNothing);
  });

  testWidgets('Audio settings opens the Recap', (tester) async {
    final h = Harness();
    final services = AudioServices(store: h.store, controller: h.controller);
    addTearDown(() {
      h.controller.dispose();
      h.store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            AudioScope(services: services, child: child!),
        home: const AudioSettingsScreen(),
      ),
    );
    final tile = find.byKey(const ValueKey('open-recap'));
    await tester.scrollUntilVisible(tile, 200);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byType(RecapScreen), findsOneWidget);
    expect(find.textContaining('Nothing yet'), findsOneWidget);
  });
}
