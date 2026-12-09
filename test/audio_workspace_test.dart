import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';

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
  testWidgets('Back in Explore returns to Library and dock navigation remembers Explore', (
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

    // Back from Explore returns to Library mode instead of popping to Home.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(audio.workspace, AudioWorkspace.player);
    expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);
    expect(find.text('All audio files'), findsNothing);

    // Leaving Audio via the dock while in Explore keeps Explore in this session.
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(audio.workspace, AudioWorkspace.explore);
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await openAudio(tester);
    expect(find.text('All audio files'), findsOneWidget);
    expect(audio.workspace, AudioWorkspace.explore);

    // A new application session starts on Player again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, audio: AudioServices.inMemory()),
    );
    await tester.pumpAndSettle();
    await openAudio(tester);
    expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);
    expect(find.text('All audio files'), findsNothing);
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
      find.byIcon(Icons.repeat),
      findsOneWidget,
      reason: 'the on-state is a tonal field with the repeat glyph',
    );

    await tester.tap(find.byTooltip('Equalizer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Sleep timer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 minutes'));
    // The countdown ticks every second, so the tree never fully settles.
    await tester.pump(const Duration(milliseconds: 500));
    expect(audio.controller.sleepTimerActive, isTrue);
    audio.controller.cancelSleepTimer();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'Now Playing bottom section opens EQ, Lyrics and Queue by drag or tap',
    (tester) async {
      final players = <FakePlayer>[];
      final audio = fakeAudio(players);
      final song2 = AudioTrack(
        reference: Uri.file('/music/Evening Song.mp3'),
        details: const FileDetails(name: 'Evening Song.mp3'),
        tags: const AudioTags(title: 'Evening Song', artist: 'The Band'),
      );
      await audio.store.setAddedLyrics(
        song.reference,
        '[00:01.00]Ahadi Line One\n[00:05.00]Second Synced Line\n',
        sourceName: 'song.lrc',
      );
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song, song2]));
      await pumpPlayback(tester);
      players.last.advance(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      // The bottom section names its destinations; the lyric itself lives in
      // the panel, which keeps this row steady as lines change.
      expect(find.text('Lyrics'), findsOneWidget);

      // Tiny post-slop upward drag stays below threshold and snaps closed.
      await tester.drag(find.byTooltip('Equalizer'), const Offset(0, -24));
      await tester.pumpAndSettle();
      expect(find.text('AUDIO ENGINE'), findsNothing);

      // Deliberate upward drag opens EQ sheet and applies real preset.
      await tester.drag(find.byTooltip('Equalizer'), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(find.text('AUDIO ENGINE'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Vocal'));
      await tester.pumpAndSettle();
      expect(audio.store.effects.enabled, isTrue);
      expect(audio.store.effects.preset, 'Vocal');

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('AUDIO ENGINE'), findsNothing);
      expect(audio.store.effects.preset, 'Vocal');

      // Tapping live lyric opens Lyrics sheet and timed line seeks track.
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pumpAndSettle();
      expect(find.text('SYNCED LYRICS'), findsOneWidget);
      await tester.tap(find.text('Second Synced Line'));
      await tester.pumpAndSettle();
      expect(players.last.seeks.last, const Duration(seconds: 5));

      // System Back dismisses open pull-up sheet while staying on Now Playing.
      await Navigator.maybePop(
        tester.element(find.byType(NowPlayingScreen)),
      );
      await tester.pumpAndSettle();
      expect(find.text('SYNCED LYRICS'), findsNothing);
      expect(find.byType(NowPlayingScreen), findsOneWidget);

      // Upward drag on Queue opens Queue pull-up sheet with queued tracks.
      await tester.drag(find.byTooltip('Queue'), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(find.text('UP NEXT · 2 TRACKS'), findsOneWidget);
      expect(find.text('Evening Song'), findsOneWidget);
    },
  );
}
