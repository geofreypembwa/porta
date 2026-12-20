import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/lyrics_calibration_sheet.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

final song = AudioTrack(
  reference: Uri.file('/music/Morning Song.mp3'),
  details: const FileDetails(name: 'Morning Song.mp3'),
  tags: const AudioTags(title: 'Morning Song', artist: 'The Band'),
);

final lyrics = parseLyrics(
  '[00:10.00]First line\n[00:40.00]Second line\n[01:30.00]Third line',
);

Future<({AudioServices audio, List<FakePlayer> players})> open(
  WidgetTester tester, {
  bool play = true,
}) async {
  tester.view.physicalSize = const Size(412, 915);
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
  await tester.pumpWidget(
    AudioScope(
      services: audio,
      child: MaterialApp(
        theme: portaTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => unawaited(
                  showLyricsCalibration(context, track: song, lyrics: lyrics),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (play) {
    unawaited(audio.controller.playTracks([song]));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
  }
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return (audio: audio, players: players);
}

Future<void> hear(
  WidgetTester tester,
  List<FakePlayer> players,
  int seconds,
) async {
  final player = players.last;
  player.state = player.state.copyWith(position: Duration(seconds: seconds));
  player.notifyListeners();
  await tester.pump();
}

void main() {
  testWidgets('it asks to play the song first and ignores taps until then', (
    tester,
  ) async {
    await open(tester, play: false);
    expect(find.text('Play this song first, then come back.'), findsOneWidget);
    await tester.tap(find.text('First line'));
    await tester.pump();
    expect(find.textContaining('First: '), findsNothing);
  });

  testWidgets(
    'two heard moments give the shift and the stretch, and Apply saves them',
    (tester) async {
      final (:audio, :players) = await open(tester);
      expect(find.textContaining('1 of 2'), findsOneWidget);

      // "First line" (10 s in the file) is heard at 12 s.
      await hear(tester, players, 12);
      await tester.tap(find.text('First line'));
      await tester.pump();
      expect(
        find.textContaining('First: “First line” at 0:12'),
        findsOneWidget,
      );
      expect(find.textContaining('2 of 2'), findsOneWidget);

      // "Third line" (90 s in the file) is heard at 94 s.
      await hear(tester, players, 94);
      await tester.tap(find.text('Third line'));
      await tester.pump();
      expect(find.textContaining('Done.'), findsOneWidget);
      expect(find.textContaining('stretched by 2.50%'), findsOneWidget);
      expect(
        audio.store.lyricsTiming(song.reference).isNone,
        isTrue,
        reason: 'nothing is saved until Apply',
      );

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      final timing = audio.store.lyricsTiming(song.reference);
      expect(timing.rate, closeTo(1.025, 0.0005));
      expect(timing.offset.inMilliseconds, closeTo(1750, 5));
      expect(
        find.text('Calibrate timing'),
        findsNothing,
        reason: 'sheet closed',
      );
    },
  );

  testWidgets(
    'moments in the wrong order or too close are refused with a reason',
    (tester) async {
      final (:audio, :players) = await open(tester);
      await hear(tester, players, 12);
      await tester.tap(find.text('First line'));
      await tester.pump();
      // The second tap is heard EARLIER than the first.
      await hear(tester, players, 5);
      await tester.tap(find.text('Second line'));
      await tester.pump();
      expect(find.textContaining('too close together'), findsOneWidget);
      expect(find.text('Apply'), findsNothing);
      expect(audio.store.lyricsTiming(song.reference).isNone, isTrue);
    },
  );

  testWidgets('Start over forgets the first moment and Cancel saves nothing', (
    tester,
  ) async {
    final (:audio, :players) = await open(tester);
    await hear(tester, players, 12);
    await tester.tap(find.text('First line'));
    await tester.pump();
    await tester.tap(find.text('Start over'));
    await tester.pump();
    expect(find.textContaining('First: '), findsNothing);
    expect(find.textContaining('1 of 2'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Calibrate timing'), findsNothing);
    expect(audio.store.lyricsTiming(song.reference).isNone, isTrue);
  });

  test(
    'a saved shift and stretch survive a restart and Reset clears both',
    () async {
      final directory = await Directory.systemTemp.createTemp('porta-timing-');
      addTearDown(() => directory.delete(recursive: true));
      AudioStore openStore() => AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
      );
      final store = openStore();
      await store.load();
      await store.setLyricsTiming(
        song.reference,
        const LyricsTiming(Duration(milliseconds: 1500), 1.02),
      );
      await store.flush();

      final reopened = openStore();
      await reopened.load();
      final timing = reopened.lyricsTiming(song.reference);
      expect(timing.rate, closeTo(1.02, 0.0001));
      expect(timing.offset, const Duration(milliseconds: 1500));
      expect(
        reopened.lyricsTiming(Uri.file('/music/other.mp3')).isNone,
        isTrue,
      );

      await reopened.setLyricsTiming(song.reference, LyricsTiming.none);
      await reopened.flush();
      final again = openStore();
      await again.load();
      expect(again.lyricsTiming(song.reference).isNone, isTrue);
    },
  );
}
