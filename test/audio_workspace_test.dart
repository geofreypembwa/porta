import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/audio/presentation/now_playing_theme.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/home/premium_dock.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/bottom_chrome.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioServices fakeAudio(List<FakePlayer> players) {
  final store = AudioStore();
  return AudioServices(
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
}

final song = AudioTrack(
  reference: Uri.file('/music/Morning Song.mp3'),
  details: const FileDetails(name: 'Morning Song.mp3'),
  tags: const AudioTags(title: 'Morning Song', artist: 'The Band'),
);

/// Lets the fake player open and start. Each step needs a turn of the
/// event loop, which only happens when the test pumps.
Future<void> pumpPlayback(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  // The mini-player grows into place.
  await tester.pumpAndSettle();
}

Future<void> openAudio(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Audio').first);
  await tester.tap(find.text('Audio').first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Audio opens on Library, and Back from Explore returns there', (
    tester,
  ) async {
    final audio = AudioServices.inMemory();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    await openAudio(tester);
    expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);
    expect(audio.workspace, AudioWorkspace.player);

    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(find.text('All audio files'), findsOneWidget);
    expect(audio.workspace, AudioWorkspace.explore);

    // Back at the top of Explore goes to Library, not Home.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AudioWorkspaceScreen), findsOneWidget);
    expect(audio.workspace, AudioWorkspace.player);
    expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);

    // Back in Library leaves Audio. Explore, though mounted, does not
    // catch it.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AudioWorkspaceScreen), findsNothing);

    // Home always opens Audio on Library, whatever was last shown.
    audio.workspace = AudioWorkspace.explore;
    await openAudio(tester);
    expect(audio.workspace, AudioWorkspace.player);
    expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);
    expect(find.text('All audio files'), findsNothing);
  });

  testWidgets('Back in an Explore view moves up before returning to Library', (
    tester,
  ) async {
    final audio = AudioServices.inMemory();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    await openAudio(tester);
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All audio files'));
    await tester.pumpAndSettle();
    expect(audio.exploreFolder, isNotNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(audio.workspace, AudioWorkspace.explore);
    expect(audio.exploreFolder, isNull);
    expect(find.text('All audio files'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(audio.workspace, AudioWorkspace.player);
    expect(find.byType(AudioWorkspaceScreen), findsOneWidget);
  });

  testWidgets('Now Playing without artwork takes a cool colour for the track', (
    tester,
  ) async {
    final players = <FakePlayer>[];
    final audio = fakeAudio(players);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    unawaited(audio.controller.playTracks([song]));
    await pumpPlayback(tester);

    Future<Color> nowPlayingPrimary() async {
      // The route's future ends when it closes, so it is not awaited.
      unawaited(openNowPlaying(tester.element(find.byType(MiniPlayer))));
      await tester.pumpAndSettle();
      final primary = Theme.of(tester.element(find.text('Now Playing')))
          .colorScheme
          .primary;
      await tester.tap(find.byTooltip('Collapse'));
      await tester.pumpAndSettle();
      return primary;
    }

    final first = await nowPlayingPrimary();
    final seed = NowPlayingTheme.coolSeedFor(song.reference);
    expect(NowPlayingTheme.coolSeeds, contains(seed));
    final brightness = Theme.of(tester.element(find.byType(MiniPlayer)))
        .brightness;
    expect(
      first,
      ColorScheme.fromSeed(seedColor: seed, brightness: brightness).primary,
    );
    // The same track keeps its colour for the session.
    expect(await nowPlayingPrimary(), first);
    await audio.controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('the mini-player opens Now Playing without a new session', (
    tester,
  ) async {
    final players = <FakePlayer>[];
    final audio = fakeAudio(players);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.text('Morning Song'), findsNothing);

    // Timers advance only when the test pumps, so playback is not awaited.
    unawaited(audio.controller.playTracks([song]));
    await pumpPlayback(tester);
    expect(audio.controller.playing, isTrue);
    expect(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.text('Now Playing'), findsOneWidget);

    await tester.tap(find.byTooltip('Collapse'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(players, hasLength(1), reason: 'no second session was started');
    expect(audio.controller.playing, isTrue);

    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(audio.controller.playing, isFalse);
    await tester.tap(find.byTooltip('Stop and close player'));
    await tester.pumpAndSettle();
    expect(find.text('Morning Song'), findsNothing);
  });

  testWidgets('scrolling hides the dock but the mini-player stays', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.reset);
    final players = <FakePlayer>[];
    final audio = fakeAudio(players);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    unawaited(audio.controller.playTracks([song]));
    await pumpPlayback(tester);

    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -420),
      1200,
    );
    await tester.pumpAndSettle();
    final dock = find.byType(PremiumDock, skipOffstage: false).first;
    expect(BottomChromeScope.maybeOf(tester.element(dock))!.hidden, 1);
    expect(find.byType(PremiumDock).hitTestable(), findsNothing);

    // The mini-player now sits where the dock was and still opens Now
    // Playing.
    final title = find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.text('Morning Song'),
    );
    expect(title.hitTestable(), findsOneWidget);
    final bottom = tester.getBottomLeft(find.byType(MiniPlayer)).dy;
    expect(bottom, closeTo(680, 1));
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Collapse'));
    await tester.pumpAndSettle();
    await audio.controller.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('Library Folders groups by storage and stays in Library', (
    tester,
  ) async {
    final players = <FakePlayer>[];
    final base = fakeAudio(players);
    final store = base.store;
    await store.addMusicFolder('/storage');
    final local = LocalLibrary();
    AudioTrack file(String name, String folder) => AudioTrack(
      reference: Uri.file('$folder/$name'),
      details: FileDetails(name: name),
      folder: folder,
      tags: AudioTags(title: name.split('.').first),
    );
    final library = AudioLibrary(
      store: store,
      library: local,
      source: AudioLibrarySource.musicFolders,
      listFolder: (_) => Stream.fromIterable([
        file('One.mp3', '/storage/emulated/0/Music'),
        file('Two.mp3', '/storage/1234-ABCD/Songs'),
      ]),
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
    );
    final audio = AudioServices(
      store: store,
      controller: base.controller,
      library: library,
    );
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, audio: audio, library: local),
    );
    await openAudio(tester);
    await library.reload();
    await tester.pumpAndSettle();

    final folders = find.widgetWithText(Tab, 'Folders');
    await tester.ensureVisible(folders);
    await tester.pumpAndSettle();
    await tester.tap(folders);
    await tester.pumpAndSettle();
    expect(find.text('Internal storage'), findsOneWidget);
    expect(find.text('SD card'), findsOneWidget);
    expect(find.text('Other locations'), findsNothing, reason: 'none here');

    await tester.tap(find.widgetWithText(ListTile, 'Music'));
    await tester.pumpAndSettle();
    expect(
      find.text('Internal storage · /storage/emulated/0/Music'),
      findsOneWidget,
    );
    expect(audio.workspace, AudioWorkspace.player, reason: 'not Explore');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('SD card'), findsOneWidget);
    expect(audio.workspace, AudioWorkspace.player);
  });

  testWidgets('an audio file opened from the picker keeps playing after Back', (
    tester,
  ) async {
    final players = <FakePlayer>[];
    final audio = fakeAudio(players);
    final wav = File('test/fixtures/media/tone.wav').readAsBytesSync();
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async => memorySelection('tone.wav', wav),
        audio: audio,
      ),
    );
    await tester.tap(find.text('Open a file'));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(players, hasLength(1));
    expect(players.single.file.details.name, 'tone.wav');

    await tester.tap(find.byTooltip('Collapse'));
    await tester.pumpAndSettle();
    expect(audio.controller.playing, isTrue);
    expect(
      find.descendant(of: find.byType(MiniPlayer), matching: find.text('tone')),
      findsOneWidget,
      reason: 'shown in the mini-player',
    );
  });

  testWidgets('Now Playing reflects shuffle, repeat and the sleep timer', (
    tester,
  ) async {
    final audio = fakeAudio([]);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    unawaited(audio.controller.playTracks([song, song]));
    await pumpPlayback(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Shuffle off'));
    await tester.pump();
    expect(audio.controller.shuffle, isTrue);
    await tester.tap(find.byTooltip('Repeat off. Tap to change.'));
    await tester.pump();
    expect(find.byTooltip('Repeat all. Tap to change.'), findsOneWidget);
    expect(
      find.text('ALL'),
      findsOneWidget,
      reason: 'state is not colour alone',
    );

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sleep timer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 minutes'));
    // The countdown ticks every second, so the tree never fully settles.
    await tester.pump(const Duration(milliseconds: 500));
    expect(audio.controller.sleepTimerActive, isTrue);
    audio.controller.cancelSleepTimer();
    await tester.pumpAndSettle();
  });

  Future<AudioServices> openNowPlayingFor(
    WidgetTester tester,
    List<AudioTrack> tracks,
  ) async {
    final audio = fakeAudio([]);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    unawaited(audio.controller.playTracks(tracks));
    await pumpPlayback(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    return audio;
  }

  testWidgets('Now Playing keeps five controls and moves tools to its menu', (
    tester,
  ) async {
    await openNowPlayingFor(tester, [song]);
    for (final tooltip in [
      'Shuffle off',
      'Previous',
      'Next',
      'Repeat off. Tap to change.',
    ]) {
      expect(find.byTooltip(tooltip), findsOneWidget, reason: tooltip);
    }
    expect(find.text('Bookmarks'), findsNothing, reason: 'no control grid');
    // The bottom row: equalizer, the lyric line and the queue.
    expect(find.byTooltip('Equalizer off'), findsOneWidget);
    expect(find.text('Tap for lyrics'), findsOneWidget);
    expect(find.byTooltip('Queue'), findsOneWidget);

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    for (final label in [
      'Equalizer',
      'Playback speed',
      'Sleep timer',
      'Bookmarks',
      'Lyrics',
      'Track information',
      'Stop and close player',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('1.0×'), findsOneWidget, reason: 'current speed shown');
    await tester.tap(find.text('Track information'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('dragging Now Playing down collapses it; a short drag returns', (
    tester,
  ) async {
    final audio = await openNowPlayingFor(tester, [song]);
    final height =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;

    await tester.timedDrag(
      find.text('Now Playing'),
      Offset(0, height * 0.1),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    await tester.timedDrag(
      find.text('Now Playing'),
      Offset(0, height * 0.4),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(audio.controller.playing, isTrue, reason: 'collapse never stops');
    expect(find.byType(MiniPlayer), findsOneWidget);
  });

  testWidgets('Queue slides up over Now Playing and drags down to close', (
    tester,
  ) async {
    final audio = await openNowPlayingFor(tester, [song, song]);
    await tester.tap(find.byTooltip('Queue'));
    await tester.pumpAndSettle();
    expect(find.text('Up next'), findsOneWidget);
    expect(find.text('Track 1 of 2'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));

    // The pinned header has its own play/pause.
    await tester.tap(find.byTooltip('Pause').last);
    await tester.pump();
    expect(audio.controller.playing, isFalse);

    await tester.timedDrag(
      find.text('Up next'),
      const Offset(0, 500),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Up next'), findsNothing);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
  });
}
