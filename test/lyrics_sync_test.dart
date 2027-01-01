import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/lyrics_sync_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/shared/keep_awake.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

final song = AudioTrack(
  reference: Uri.parse('content://songs/one'),
  details: FileDetails(name: 'one.mp3'),
  folder: 'Music',
  tags: const AudioTags(title: 'One'),
);

void main() {
  late AudioServices audio;
  Lyrics? result;

  setUp(() {
    final store = AudioStore();
    audio = AudioServices(
      store: store,
      controller: AudioController(
        store: store,
        open: (t) async => SelectedFile(
          details: t.details,
          access: TestFileAccess(Uint8List(0)),
          reference: t.reference,
        ),
        createPlayer: FakePlayer.new,
      ),
    );
    result = null;
    final apply = KeepAwake.apply;
    KeepAwake.apply = (on) async {};
    addTearDown(() => KeepAwake.apply = apply);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await openLyricsSync(
                context,
                song,
                parseLyrics('First\n\nSecond\nThird'),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    await tester.tap(find.text('Start'));
    await settle(tester);
  }

  String next(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('sync-next-line'))).data!;

  /// Lets the song reach [position], then taps.
  Future<void> tapAt(WidgetTester tester, int seconds) async {
    await audio.controller.seek(Duration(seconds: seconds));
    await tester.tap(find.byKey(const Key('sync-tap')));
    await tester.pump();
  }

  testWidgets('tapping times the lines, and nothing is saved until Save', (
    tester,
  ) async {
    // A shift set for the old lines must not move the new ones.
    await audio.store.setLyricsOffset(
      song.reference,
      const Duration(seconds: 2),
    );
    await open(tester);
    expect(audio.controller.track, song);
    expect(audio.controller.playing, isTrue);
    expect(next(tester), 'First');
    await tapAt(tester, 4);
    // The empty line is not one to tap.
    expect(next(tester), 'Second');
    await tapAt(tester, 9);
    await tapAt(tester, 15);

    expect(find.text('0:04.0'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(song.reference), isFalse);
    await tester.tap(find.text('Save'));
    await settle(tester);

    expect(
      audio.store.addedLyricsFor(song.reference)!.text,
      '[00:04.00]First\n[00:09.00]Second\n[00:15.00]Third\n',
    );
    expect(audio.store.lyricsTiming(song.reference).isNone, isTrue);
    expect(result!.synced, isTrue);
    expect(find.text('go'), findsOneWidget);
    await audio.controller.pause();
  });

  testWidgets('undo, back 5 seconds and play or pause', (tester) async {
    await open(tester);
    await tapAt(tester, 4);
    await tapAt(tester, 9);
    await tester.tap(find.byTooltip('Undo the last tap'));
    await tester.pump();
    expect(next(tester), 'Second');

    await tapAt(tester, 8);
    // Back past a tapped line forgets that line's time.
    await tester.tap(find.byTooltip('Back 5 seconds'));
    await settle(tester);
    expect(audio.controller.state.position, const Duration(seconds: 3));
    expect(next(tester), 'First');

    await tester.tap(find.byTooltip('Pause'));
    await settle(tester);
    expect(audio.controller.playing, isFalse);
    await tester.tap(find.byTooltip('Play'));
    await settle(tester);
    expect(audio.controller.playing, isTrue);
    await audio.controller.pause();
  });

  testWidgets('a tap before the last line is refused', (tester) async {
    await open(tester);
    await tapAt(tester, 10);
    await tapAt(tester, 6);
    expect(next(tester), 'Second');
    expect(find.textContaining('before the last line'), findsOneWidget);
    await audio.controller.pause();
  });

  testWidgets('times can be nudged and redone before saving', (tester) async {
    await open(tester);
    await tapAt(tester, 4);
    await tapAt(tester, 5);
    await tapAt(tester, 15);

    await tester.tap(find.byTooltip('Later by 0.2 seconds').first);
    await settle(tester);
    expect(find.text('0:04.2'), findsOneWidget);
    expect(audio.controller.state.position, const Duration(milliseconds: 4200));
    // A nudge stops short of the neighbouring line.
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byTooltip('Later by 0.2 seconds').first);
      await settle(tester);
    }
    expect(find.text('0:04.9'), findsOneWidget);

    await tester.tap(find.byTooltip('Tap again from this line').at(1));
    await settle(tester);
    expect(next(tester), 'Second');
    expect(audio.controller.state.position, const Duration(seconds: 2));
    await audio.controller.pause();
  });

  testWidgets('leaving with unsaved times asks first', (tester) async {
    await open(tester);
    await tapAt(tester, 4);
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Discard the times?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(next(tester), 'Second');

    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.text('Discard'));
    await settle(tester);
    expect(find.text('go'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(song.reference), isFalse);
    await audio.controller.pause();
  });
}
