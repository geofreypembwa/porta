import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/brisk_artwork.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/equalizer.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/collection_screens.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/text_prompt_dialog.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack song(String name, {String? artist}) => AudioTrack(
  reference: Uri.file('/music/$name.mp3'),
  details: FileDetails(name: '$name.mp3'),
  tags: AudioTags(artist: artist),
);

({AudioServices audio, List<FakePlayer> players}) fakeServices({
  bool rejectFilters = false,
}) {
  final store = AudioStore();
  final players = <FakePlayer>[];
  return (
    audio: AudioServices(
      store: store,
      controller: AudioController(
        store: store,
        open: (track) async => SelectedFile(
          details: track.details,
          access: TestFileAccess(Uint8List(0)),
          reference: track.reference,
        ),
        createPlayer: (file) {
          final player = FakePlayer(file)..rejectFilters = rejectFilters;
          players.add(player);
          return player;
        },
      ),
    ),
    players: players,
  );
}

Future<void> settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('AUD-F01 text dialogs', () {
    // Before the fix the dialog's controller was disposed while the dialog
    // was still animating out, which threw during its last builds and then
    // tripped `_dependents.isEmpty` when the route was removed.
    testWidgets('confirming and cancelling never use a disposed controller', (
      tester,
    ) async {
      String? result = 'unset';
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showTextPrompt(
                context,
                title: 'New playlist',
                label: 'Name',
                action: 'Create',
              ),
              child: const Text('Ask'),
            ),
          ),
        ),
      );
      for (final confirm in [true, false]) {
        await tester.tap(find.text('Ask'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Road trip');
        await tester.tap(find.text(confirm ? 'Create' : 'Cancel'));
        // Pump through the whole closing animation frame by frame.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(result, confirm ? 'Road trip' : null);
        expect(find.byType(TextPromptDialog), findsNothing);
      }
    });
  });

  group('AUD-F06 equalizer', () {
    test('chains use real band filters with headroom', () {
      const flat = AudioEffects(enabled: true);
      expect(effectsChain(flat), '', reason: 'neutral settings add no filter');
      expect(effectsChain(const AudioEffects()), '');
      final rock = AudioEffects(
        enabled: true,
        gains: const [4, 3, 2, 1, 0, -1, 1, 2, 3, 4],
        bass: 3,
        balance: -0.5,
        mono: true,
      );
      final chain = effectsChain(rock);
      expect(chain, startsWith('lavfi=[volume=-4.0dB,'));
      expect(chain, contains('equalizer=f=31:t=o:w=1:g=4.0'));
      expect(chain, isNot(contains('f=500:')), reason: 'only non-zero bands');
      expect(chain, contains('bass=g=3.0:f=100'));
      expect(chain, contains('pan=stereo'));
      expect(chain, contains('stereotools=balance_out=-0.50'));
      expect(
        equalizerPresets.values.every((g) => g.length == equalizerBands.length),
        isTrue,
      );
    });

    test('stored values are clamped and bands kept in step', () {
      final decoded = AudioEffects.decode({
        'enabled': true,
        'gains': [99, -99, 'x'],
        'bass': 50,
        'balance': 7,
        'custom': {
          'Mine': [1, 2, 3],
        },
      });
      expect(decoded.gains.first, maxBandGain);
      expect(decoded.gains[1], -maxBandGain);
      expect(decoded.gains, hasLength(equalizerBands.length));
      expect(decoded.bass, maxBassGain);
      expect(decoded.balance, 1);
      expect(decoded.custom['Mine'], hasLength(equalizerBands.length));
    });

    test(
      'effects reach the engine and are reapplied for every track',
      () async {
        final (:audio, :players) = fakeServices();
        final controller = audio.controller;
        await controller.playTracks([song('a'), song('b')]);
        await settle();
        expect(controller.effectsStatus, EffectsStatus.bypassed);

        await controller.setEffects(
          AudioEffects(
            enabled: true,
            preset: 'Bass boost',
            gains: equalizerPresets['Bass boost']!,
          ),
        );
        expect(players.last.properties['af'], contains('equalizer=f=31'));
        expect(controller.effectsStatus, EffectsStatus.applied);

        await controller.next();
        await settle();
        expect(players, hasLength(2));
        expect(
          players.last.properties['af'],
          contains('equalizer=f=31'),
          reason: 'the new track session gets the same filters',
        );

        await controller.setEffects(
          audio.store.effects.copyWith(enabled: false),
        );
        expect(players.last.properties['af'], '');
        expect(controller.effectsStatus, EffectsStatus.bypassed);
      },
    );

    test('an engine without the filters is reported honestly', () async {
      final (:audio, players: _) = fakeServices(rejectFilters: true);
      await audio.controller.playTracks([song('a')]);
      await settle();
      await audio.controller.setEffects(
        AudioEffects(enabled: true, gains: equalizerPresets['Pop']!),
      );
      expect(audio.controller.effectsStatus, EffectsStatus.unsupported);
      expect(audio.store.effects.enabled, isTrue, reason: 'settings are kept');
    });
  });

  test('an engine error while applying effects never stops playback', () async {
    final (:audio, :players) = fakeServices();
    await audio.controller.playTracks([song('a')]);
    await settle();
    players.last.throwOnFilters = true;
    await audio.controller.setEffects(
      AudioEffects(enabled: true, gains: equalizerPresets['Rock']!),
    );
    expect(audio.controller.effectsStatus, EffectsStatus.unsupported);
    expect(audio.controller.playing, isTrue);
  });

  group('AUD-F05 play counts', () {
    test('a play counts after 30 seconds or half a shorter track', () {
      expect(
        AudioController.playThreshold(const Duration(minutes: 4)),
        const Duration(seconds: 30),
      );
      expect(
        AudioController.playThreshold(const Duration(seconds: 40)),
        const Duration(seconds: 20),
      );
      expect(
        AudioController.playThreshold(Duration.zero),
        const Duration(seconds: 30),
      );
    });

    test('pausing and seeking never add plays; a replay does', () async {
      final (:audio, :players) = fakeServices();
      final controller = audio.controller;
      final track = song('a');
      await controller.playTracks([track]);
      await settle();
      for (var i = 0; i < 20; i++) {
        players.last.advance(const Duration(seconds: 1));
      }
      await controller.pause();
      await controller.play();
      await controller.seek(const Duration(minutes: 2));
      expect(audio.store.entry(track.reference)?.plays ?? 0, 0);
      for (var i = 0; i < 12; i++) {
        players.last.advance(const Duration(seconds: 1));
      }
      expect(audio.store.entry(track.reference)!.plays, 1);
      for (var i = 0; i < 60; i++) {
        players.last.advance(const Duration(seconds: 1));
      }
      expect(
        audio.store.entry(track.reference)!.plays,
        1,
        reason: 'one per playback',
      );
      players.last.finish();
      await settle();
      await controller.play();
      await settle();
      for (var i = 0; i < 31; i++) {
        players.last.advance(const Duration(seconds: 1));
      }
      expect(audio.store.entry(track.reference)!.plays, 2);
    });

    testWidgets('Most played shows rank and real counts', (tester) async {
      final (:audio, players: _) = fakeServices();
      final library = LocalLibrary();
      for (final name in ['One', 'Two']) {
        await library.toggleFavorite(
          LibraryFile(
            Uri.file('/music/$name.mp3'),
            FileDetails(name: '$name.mp3'),
          ),
        );
      }
      audio.store
        ..countPlay(Uri.file('/music/One.mp3'))
        ..countPlay(Uri.file('/music/Two.mp3'))
        ..countPlay(Uri.file('/music/Two.mp3'));
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: library),
      );
      await tester.pumpAndSettle();
      await audio.loadedLibrary!.reload();
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: library),
      );
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const CollectionScreen(
              collection: ListeningCollection.mostPlayed,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('#1 · 2 plays'), findsOneWidget);
      expect(find.textContaining('#2 · 1 play'), findsOneWidget);
    });
  });

  group('AUD-F03 persistent sorting', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('porta-audio-sort-');
    });

    tearDown(() async {
      for (var attempt = 0; ; attempt++) {
        try {
          await directory.delete(recursive: true);
          return;
        } on FileSystemException {
          if (attempt == 10) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    test('each list keeps its own sort across a restart', () async {
      AudioStore open() => AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
      );
      final store = open();
      await store.load();
      await store.setSort('tracks', 'artist', true);
      await store.setSort('albums', 'year', false);
      await store.setCompactList(true);
      final reopened = open();
      await reopened.load();
      expect(reopened.sortFor('tracks'), ('artist', true));
      expect(reopened.sortFor('albums'), ('year', false));
      expect(
        reopened.sortFor('explore'),
        isNull,
        reason: 'untouched lists use defaults',
      );
      expect(reopened.compactList, isTrue);
    });

    test('older saved data without sorts loads with defaults', () async {
      await File('${directory.path}/audio.json')
          .writeAsString('{"history":true,"speed":1.0}');
      final store = AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
      );
      await store.load();
      expect(store.storageFailed, isFalse);
      expect(store.sortFor('tracks'), isNull);
      expect(store.effects.enabled, isFalse);
    });

    testWidgets('the Tracks list opens in the saved order', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final (:audio, players: _) = fakeServices();
      await audio.store.setSort('tracks', 'title', true);
      final library = LocalLibrary();
      for (final name in ['Bb', 'Aa', 'Cc']) {
        await library.toggleFavorite(
          LibraryFile(
            Uri.file('/music/$name.mp3'),
            FileDetails(name: '$name.mp3'),
          ),
        );
      }
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: library),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Audio').first);
      await tester.tap(find.text('Audio').first);
      await tester.pumpAndSettle();
      await audio.loadedLibrary!.reload();
      await tester.pumpAndSettle();
      double top(String text) => tester.getTopLeft(find.text(text).first).dy;
      // Title, descending, as saved: Cc, Bb, Aa.
      expect(top('Cc'), lessThan(top('Bb')));
      expect(top('Bb'), lessThan(top('Aa')));
    });
  });

  group('AUD-F02 adaptive controls', () {
    Future<AudioServices> openLongList(WidgetTester tester, int count) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final (:audio, players: _) = fakeServices();
      final library = LocalLibrary();
      for (var i = 0; i < count; i++) {
        await library.toggleFavorite(
          LibraryFile(
            Uri.file('/music/t$i.mp3'),
            FileDetails(name: 'Track ${i.toString().padLeft(2, '0')}.mp3'),
          ),
        );
      }
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: library),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Audio').first);
      await tester.tap(find.text('Audio').first);
      await tester.pumpAndSettle();
      await audio.loadedLibrary!.reload();
      await tester.pumpAndSettle();
      return audio;
    }

    testWidgets('secondary controls hide going down and return going up', (
      tester,
    ) async {
      await openLongList(tester, 60);
      expect(find.text('Explore'), findsOneWidget);
      expect(find.text('Play all'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);
      expect(find.byType(BriskWorkspaceBanner), findsOneWidget);

      await tester.drag(find.text('Track 03'), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(
        find.text('Explore'),
        findsOneWidget,
        reason: 'Explore stays in the top toolbar',
      );
      expect(
        find.text('Play all').hitTestable(),
        findsNothing,
        reason: 'actions float away',
      );
      expect(
        find.widgetWithText(Tab, 'Tracks').hitTestable(),
        findsNothing,
        reason: 'category bar collapses smoothly when scrolling down',
      );
      expect(
        find.byType(BriskWorkspaceBanner).hitTestable(),
        findsNothing,
        reason: 'hero artwork scrolls off the top',
      );
      expect(
        find.byTooltip('Search audio'),
        findsOneWidget,
        reason: 'header stays',
      );

      // Scrolling back brings the tabs back first, as far as the finger moves.
      await tester.drag(
        find.textContaining('Track').at(3),
        const Offset(0, 170),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Explore'),
        findsOneWidget,
        reason: 'returns on reverse',
      );
      expect(
        tester.getRect(find.byType(TabBar)).bottom,
        greaterThan(tester.getBottomLeft(find.byType(AppBar)).dy),
        reason: 'category bar returns on the first scroll back',
      );
      expect(
        find.byType(BriskWorkspaceBanner).hitTestable(),
        findsNothing,
        reason: 'the banner is the start of the list: back only at the top',
      );

      // Scrolling back all the way to the top brings the hero back.
      await tester.drag(
        find.textContaining('Track').at(3),
        const Offset(0, 1000),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(BriskWorkspaceBanner).hitTestable(),
        findsOneWidget,
        reason: 'hero artwork reappears once offset reaches the top',
      );
    });

    testWidgets('short lists never hide controls', (tester) async {
      await openLongList(tester, 4);
      await tester.drag(find.text('Track 01'), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(find.text('Explore'), findsOneWidget);
      expect(find.text('Play all'), findsOneWidget);
    });

    testWidgets('selection stays reachable while scrolled', (tester) async {
      await openLongList(tester, 60);
      await tester.longPress(find.text('Track 02'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.drag(find.text('Track 02'), const Offset(0, -700));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Cancel selection'), findsOneWidget);
    });
  });

  group('Metadata durations', () {
    test('MP3 and Opus durations are read without playing', () async {
      for (final name in ['mp3', 'opus']) {
        final parsed = await withFileTagSource(
          'test/fixtures/media/tone.$name',
          readAudioTags,
        );
        expect(parsed.duration, isNotNull, reason: name);
        expect(parsed.duration!.inMilliseconds, greaterThan(500), reason: name);
        expect(parsed.duration!.inSeconds, lessThan(60), reason: name);
      }
    });
  });

  group('Audio brief gaps', () {
    test('play counts have their own switch, migrated from history', () async {
      final (:audio, players: _) = fakeServices();
      final store = audio.store;
      final file = Uri.file('/music/a.mp3');
      await store.setRememberHistory(false);
      store.countPlay(file);
      expect(store.entry(file)!.plays, 1, reason: 'history off keeps counting');
      await store.setCountStatistics(false);
      store.countPlay(file);
      expect(store.entry(file)!.plays, 1);

      final directory = await Directory.systemTemp.createTemp('porta-stats-');
      addTearDown(() => directory.delete(recursive: true));
      await File('${directory.path}/a.json').writeAsString('{"history":false}');
      final old = AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/a.json'),
          maxBytes: 1 << 20,
        ),
      );
      await old.load();
      expect(
        old.countStatistics,
        isFalse,
        reason: 'old single switch is respected',
      );
    });

    test('lyrics offsets and edited details are saved per track', () async {
      final directory = await Directory.systemTemp.createTemp('porta-edit-');
      addTearDown(() => directory.delete(recursive: true));
      AudioStore open() => AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/a.json'),
          maxBytes: 1 << 20,
        ),
      );
      final file = Uri.file('/music/a.mp3');
      final store = open();
      await store.load();
      await store.setLyricsOffset(file, const Duration(milliseconds: -1500));
      await store.setOverride(
        file,
        const AudioTags(title: 'Better title', year: 1999),
      );
      final reopened = open();
      await reopened.load();
      expect(reopened.lyricsOffset(file), const Duration(milliseconds: -1500));
      expect(reopened.trackOverride(file)!.title, 'Better title');
      await reopened.setOverride(file, AudioTags.empty);
      await reopened.setLyricsOffset(file, Duration.zero);
      expect(reopened.trackOverride(file), isNull);
      expect(reopened.overrideCount, 0);
    });

    test(
      'edited details change what the library shows, never the file tags',
      () async {
        final (:audio, players: _) = fakeServices();
        final local = LocalLibrary();
        final reference = Uri.file('/music/Song.mp3');
        await local.toggleFavorite(
          LibraryFile(reference, FileDetails(name: 'Song.mp3')),
        );
        final library = audio.library(library: local);
        await library.reload();
        expect(library.track(reference)!.title, 'Song');
        await audio.store.setOverride(
          reference,
          const AudioTags(title: 'Edited', artist: 'Someone'),
        );
        library.refreshOverrides();
        expect(library.track(reference)!.title, 'Edited');
        expect(library.tracks.single.artist, 'Someone');
        expect(
          library.fileTags(reference).title,
          isNull,
          reason: 'file tags untouched',
        );
      },
    );

    test('group sorts keep unknown entries last', () {
      final names = ['beta', 'Alpha', '?', 'gamma'];
      final counts = {'beta': 3, 'Alpha': 1, '?': 9, 'gamma': 3};
      List<String> sorted(GroupSort sort, bool descending) => sortGroups(
        names,
        sort,
        descending,
        name: (n) => n,
        count: (n) => counts[n]!,
        last: (n) => n == '?',
      );
      expect(sorted(GroupSort.name, false), ['Alpha', 'beta', 'gamma', '?']);
      expect(sorted(GroupSort.name, true), ['gamma', 'beta', 'Alpha', '?']);
      expect(sorted(GroupSort.tracks, true), ['beta', 'gamma', 'Alpha', '?']);
      expect(sorted(GroupSort.created, true), ['gamma', '?', 'Alpha', 'beta']);
    });

    testWidgets('Edit track details saves in PORTA and can be reset', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final (:audio, players: _) = fakeServices();
      final local = LocalLibrary();
      await local.toggleFavorite(
        LibraryFile(Uri.file('/music/Song.mp3'), FileDetails(name: 'Song.mp3')),
      );
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: local),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Audio').first);
      await tester.tap(find.text('Audio').first);
      await tester.pumpAndSettle();
      await audio.loadedLibrary!.reload();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options for Song'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit track details'));
      await tester.pumpAndSettle();
      expect(
        find.text('Saved in PORTA only. The audio file is not changed.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Morning Song',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Year'), '0');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Year must be a whole number'),
        findsOneWidget,
      );
      await tester.enterText(find.widgetWithText(TextField, 'Year'), '2001');
      await tester.tap(find.text('Save'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Morning Song'), findsOneWidget);
      expect(
        audio.store.trackOverride(Uri.file('/music/Song.mp3'))!.year,
        2001,
      );

      await tester.tap(find.byTooltip('More options for Morning Song'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit track details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset to file'));
      await tester.pumpAndSettle();
      expect(find.text('Song'), findsWidgets);
      expect(audio.store.trackOverride(Uri.file('/music/Song.mp3')), isNull);
    });
  });
}
