import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_common.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/audio/presentation/now_playing_pull_up_bar.dart';
import 'package:porta/features/audio/presentation/now_playing_scroll_handoff.dart';
import 'package:porta/features/audio/presentation/growing_player_card.dart';
import 'package:porta/features/audio/presentation/marquee_text.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/audio/presentation/player_composition.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/home/home_screen.dart';
import 'package:porta/features/home/premium_dock.dart';
import 'package:porta/features/files/file_details.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioServices fakeAudio(List<FakePlayer> players, {Duration? duration}) {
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
        final player = duration == null
            ? FakePlayer(file)
            : FakePlayer(file, duration: duration);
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

/// A destination opens to half height; a hard flick up on its drag zone
/// takes it on to full.
Future<void> pullToFull(WidgetTester tester) async {
  await tester.fling(
    find.bySemanticsLabel('Collapse destination'),
    const Offset(0, -500),
    1800,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
}

Future<void> openAudio(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Audio').first);
  await tester.tap(find.text('Audio').first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Back in Explore returns to Library and leaving Audio remembers Explore',
    (tester) async {
      final audio = AudioServices.inMemory();
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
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

      // The focused Audio workspace has no dock; only Home's four activities
      // do. Leaving Audio while in Explore keeps Explore in this session.
      await tester.tap(find.text('Explore'));
      await tester.pumpAndSettle();
      expect(audio.workspace, AudioWorkspace.explore);
      expect(find.byType(PremiumDock), findsNothing);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.byType(PremiumDock), findsOneWidget);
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
    },
  );

  testWidgets('the mini-player opens Now Playing without a new session', (
    tester,
  ) async {
    final players = <FakePlayer>[];
    // The tall (portrait) player; landscape has its own tests.
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
    // The expanded player shows elapsed time and duration above the slider.
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('3:00'), findsOneWidget);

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

  testWidgets('the long-form transport fits while the Queue sheet is open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final players = <FakePlayer>[];
    final audio = fakeAudio(players, duration: const Duration(minutes: 12));
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    unawaited(audio.controller.playTracks([song]));
    await pumpPlayback(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
    );
    await tester.pumpAndSettle();
    // A track of ten minutes or more adds the skip-back and skip-forward
    // buttons. The transport shrinks into the compact header above the sheet
    // and must scale rather than overflow; an overflow fails the test.
    expect(find.byTooltip('Back 10 seconds'), findsOneWidget);
    await tester.tap(find.byTooltip('Queue'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(NowPlayingDestinationContent), findsOneWidget);

    // Three dots show where you are: the open destination is the long one.
    List<double> dotWidths() => tester
        .widgetList<AnimatedContainer>(
          find.descendant(
            of: find.byType(NowPlayingDestinationContent),
            matching: find.byType(AnimatedContainer),
          ),
        )
        .map(
          (box) => (box.constraints?.maxWidth ?? 0) > 0
              ? box.constraints!.maxWidth
              : 0.0,
        )
        .toList();
    expect(dotWidths().where((w) => w == 22), hasLength(1));
    expect(dotWidths().where((w) => w == 7), hasLength(2));
    for (final label in const ['Equalizer', 'Lyrics', 'Queue']) {
      expect(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byTooltip(label),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('an audio file opened from the picker keeps playing after Back', (
    tester,
  ) async {
    // A tall screen: on a wide one the record turns for as long as a song
    // plays, and these are about the portrait player's controls.
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
    // A tall screen: on a wide one the record turns for as long as a song
    // plays, and these are about the portrait player's controls.
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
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
    await pullToFull(tester);
    await tester.tap(find.byTooltip('Sleep timer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sleep-15')));
    // The countdown ticks every second, so the tree never fully settles.
    await tester.pump(const Duration(milliseconds: 500));
    expect(audio.controller.sleepTimerActive, isTrue);
    audio.controller.cancelSleepTimer();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'dragging the pull-up bar by hand moves the shared player with the finger',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      double progress() => tester
          .widget<PlayerCompositionLayout>(find.byType(PlayerCompositionLayout))
          .progress;
      Rect artwork() => tester.getRect(
        find.byKey(const ValueKey('player-composition-artwork')),
      );

      // A held drag: the finger goes down on the bar and moves in steps, with
      // a frame between each, exactly as a hand does.
      final restingArtwork = artwork();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byTooltip('Lyrics')),
      );
      var last = 0.0;
      for (var step = 0; step < 6; step++) {
        await gesture.moveBy(const Offset(0, -45));
        await tester.pump(const Duration(milliseconds: 16));
        // The first step only gets the finger past the touch slop and starts
        // the drag; every step after it is followed.
        if (step > 0) {
          expect(
            progress(),
            greaterThan(last),
            reason: 'step $step must follow the finger',
          );
        }
        last = progress();
      }
      expect(last, inInclusiveRange(0.1, 0.99));
      expect(find.byType(NowPlayingDestinationContent), findsOneWidget);
      expect(
        artwork().width,
        lessThan(restingArtwork.width),
        reason: 'the cover shrinks while the finger is still down',
      );

      await gesture.up();
      // The destination keeps a loading indicator running, so the tree never
      // settles; the 320 ms open animation is over well within this.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        progress(),
        closeTo(0.65, 0.03),
        reason: 'a pull that lets go between the detents rests on half',
      );

      // And back down by hand, over a third of a second.
      await tester.timedDrag(
        find.bySemanticsLabel('Collapse destination'),
        const Offset(0, 300),
        const Duration(milliseconds: 350),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(progress(), closeTo(0, 0.02));
      expect(find.byType(NowPlayingDestinationContent), findsNothing);
    },
  );

  testWidgets(
    'the compact progress bar spans the header, not a scaled-down part',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      double sliderWidth() => tester
          .getRect(
            find.descendant(
              of: find.byKey(const ValueKey('player-composition-progress')),
              matching: find.byType(Slider),
            ),
          )
          .width;
      final expanded = sliderWidth();
      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pumpAndSettle();
      await pullToFull(tester);
      expect(
        sliderWidth(),
        greaterThanOrEqualTo(expanded),
        reason: 'the bar widens into the compact header, it does not narrow',
      );
      expect(sliderWidth(), greaterThan((412 - 24) * 0.95));
    },
  );

  group('lyrics view', () {
    Future<List<FakePlayer>> openLyrics(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final players = <FakePlayer>[];
      final audio = fakeAudio(players);
      await audio.store.setAddedLyrics(
        song.reference,
        [
          for (var i = 0; i < 60; i++)
            '[${(i ~/ 6).toString().padLeft(2, '0')}:${((i % 6) * 10).toString().padLeft(2, '0')}.00]Line number $i',
        ].join('\n'),
        sourceName: 'long.lrc',
      );
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await pullToFull(tester);
      return players;
    }

    /// Line [i] is sung at (i ~/ 6) minutes and (i % 6) * 10 seconds.
    Future<void> playAt(
      WidgetTester tester,
      List<FakePlayer> players,
      Duration position,
    ) async {
      final player = players.last;
      player.state = player.state.copyWith(position: position);
      player.notifyListeners();
      await tester.pump();
      // The list scrolls to the line in the frame after, over ~380 ms.
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 600));
    }

    double top(WidgetTester tester, String text) => tester
        .getTopLeft(
          find.descendant(
            of: find.byType(NowPlayingDestinationContent),
            matching: find.textContaining(text, findRichText: true),
          ),
        )
        .dy;

    testWidgets('the current line is brought to the upper part and follows', (
      tester,
    ) async {
      final players = await openLyrics(tester);
      await playAt(tester, players, const Duration(minutes: 5));
      expect(top(tester, 'Line number 30'), lessThan(450));
      expect(top(tester, 'Line number 30'), greaterThan(100));
      await playAt(tester, players, const Duration(minutes: 8));
      expect(top(tester, 'Line number 48'), lessThan(450), reason: 'follows');
    });

    testWidgets('scrolling stops following; the button brings it back', (
      tester,
    ) async {
      final players = await openLyrics(tester);
      await playAt(tester, players, const Duration(minutes: 5));
      expect(find.text('Current line'), findsNothing);

      await tester.dragFrom(const Offset(206, 700), const Offset(0, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Current line'), findsOneWidget);
      // The song moves on, the list does not chase it.
      await playAt(tester, players, const Duration(minutes: 8));
      expect(top(tester, 'Line number 48'), greaterThan(915));

      await tester.tap(find.text('Current line'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Current line'), findsNothing);
      expect(top(tester, 'Line number 48'), lessThan(450));
    });

    testWidgets('tapping a line plays from it', (tester) async {
      final players = await openLyrics(tester);
      await playAt(tester, players, Duration.zero);
      await tester.tap(find.text('Line number 2'));
      await tester.pump();
      expect(players.last.seeks, contains(const Duration(seconds: 20)));
    });

    testWidgets('a sweep runs across the current line and the rest fades', (
      tester,
    ) async {
      final players = await openLyrics(tester);
      // 14 letters sung over 1.5 s: half way is about 7 of them.
      await playAt(
        tester,
        players,
        const Duration(seconds: 30, milliseconds: 750),
      );
      final rich = tester.widget<RichText>(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == 'Line number 3',
          ),
        ),
      );
      // Text.rich wraps the line's own span, whose first child is the sung part.
      final line = (rich.text as TextSpan).children!.first as TextSpan;
      final sung = line.children!.first as TextSpan;
      expect(sung.text!.length, inInclusiveRange(5, 9));

      double opacityOf(String text) => tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.textContaining(text, findRichText: true),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity;
      expect(opacityOf('Line number 4'), 0.55);
      expect(opacityOf('Line number 5'), 0.38);
      expect(opacityOf('Line number 9'), 0.26);
    });

    testWidgets('the settings button replaces Done and names the source', (
      tester,
    ) async {
      await openLyrics(tester);
      final lyrics = find.byType(NowPlayingDestinationContent);
      expect(
        find.descendant(of: lyrics, matching: find.text('Done')),
        findsNothing,
        reason: 'Lyrics has no Done button',
      );
      expect(
        find.byIcon(Icons.more_vert),
        findsNWidgets(1),
        reason: 'song menu',
      );
      await tester.tap(
        find.descendant(
          of: lyrics,
          matching: find.byTooltip('Lyrics settings'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Lyrics settings'), findsOneWidget);
      expect(find.text('long.lrc · Synced'), findsOneWidget);
      expect(find.text('Follow the song'), findsOneWidget);
      expect(find.text('Replace .lrc'), findsOneWidget);
    });

    testWidgets('each setting is saved and changes the lyrics', (tester) async {
      final players = await openLyrics(tester);
      final audio = AudioScope.of(
        tester.element(find.byType(NowPlayingScreen)),
      );
      final store = audio.store;
      await playAt(
        tester,
        players,
        const Duration(seconds: 30, milliseconds: 750),
      );

      RichText current() => tester.widget<RichText>(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == 'Line number 3',
          ),
        ),
      );
      // The sweep is on: the line is split into a sung and an unsung part.
      expect(
        ((current().text as TextSpan).children!.first as TextSpan).children,
        hasLength(2),
      );

      await tester.tap(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byTooltip('Lyrics settings'),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> toggle(String title) async {
        await tester.ensureVisible(find.text(title));
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
      }

      await toggle('Highlight sweep');
      expect(store.lyricsSweep, isFalse);
      await toggle('Blur distant lines');
      expect(store.lyricsBlur, isFalse);
      await toggle('Tap a line to play from it');
      expect(store.lyricsTapToSeek, isFalse);
      await toggle('Follow the song');
      expect(store.lyricsFollow, isFalse);

      await tester.ensureVisible(find.text('Airy'));
      await tester.tap(find.text('Airy'));
      await tester.pumpAndSettle();
      expect(store.lyricsSpacing, 1.5);
      await tester.ensureVisible(find.text('Centre'));
      await tester.tap(find.text('Centre'));
      await tester.pumpAndSettle();
      expect(store.lyricsCentered, isTrue);

      await tester.ensureVisible(find.text('+0.5 s'));
      await tester.tap(find.text('+0.5 s'));
      await tester.pumpAndSettle();
      expect(
        store.lyricsOffset(song.reference),
        const Duration(milliseconds: 500),
      );
      await tester.tap(find.text('−0.1 s'));
      await tester.pumpAndSettle();
      expect(
        store.lyricsOffset(song.reference),
        const Duration(milliseconds: 400),
      );
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(store.lyricsOffset(song.reference), Duration.zero);

      await tester.ensureVisible(find.text('Reset display settings'));
      await tester.tap(find.text('Reset display settings'));
      await tester.pumpAndSettle();
      expect(
        store.lyricsSweep && store.lyricsBlur && store.lyricsFollow,
        isTrue,
      );
      expect(store.lyricsTapToSeek, isTrue);
      expect(store.lyricsSpacing, 1.0);
      expect(store.lyricsCentered, isFalse);
    });

    testWidgets(
      'with the sweep off the line is not split; with follow off it stays',
      (tester) async {
        final players = await openLyrics(tester);
        final audio = AudioScope.of(
          tester.element(find.byType(NowPlayingScreen)),
        );
        await audio.store.setLyricsStyle(
          sweep: false,
          follow: false,
          tapToSeek: false,
        );
        await tester.pump();
        await playAt(
          tester,
          players,
          const Duration(minutes: 5, milliseconds: 750),
        );
        // The sweep is off: the current line is one plain, fully bright run.
        final plain = find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text.toPlainText() == 'Line number 30' &&
                (w.text as TextSpan).children != null,
          ),
        );
        expect(plain, findsNothing, reason: 'no split into sung and unsung');
        // Follow is off: the list stays where it was (line 30 is far down).
        final line30 = find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.textContaining('Line number 30', findRichText: true),
        );
        expect(tester.getTopLeft(line30).dy, greaterThan(915));
        expect(find.text('Current line'), findsNothing);
        // Tapping a line does not seek.
        final before = players.last.seeks.length;
        await tester.tap(find.text('Line number 2'));
        await tester.pump();
        expect(players.last.seeks.length, before);
      },
    );
  });

  group('destination heights', () {
    Future<double Function()> openPlayer(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();
      return () => tester
          .widget<PlayerCompositionLayout>(find.byType(PlayerCompositionLayout))
          .progress;
    }

    testWidgets('the star and menu glide below the details as the half opens', (
      tester,
    ) async {
      final progress = await openPlayer(tester);
      Offset star() => tester.getCenter(find.byTooltip('Add to Favorites'));
      Offset menu() => tester.getCenter(find.byTooltip('More options'));
      final titleFinder = find.byKey(const ValueKey('now-playing-title'));
      // Expanded: a row at the right of the title.
      expect(star().dy, closeTo(menu().dy, 1));
      expect(star().dx, greaterThan(tester.getRect(titleFinder).right));

      await tester.tap(find.byTooltip('Queue'));
      final steps = <Offset>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        steps.add(star());
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(progress(), closeTo(0.65, 0.03));

      // They moved smoothly: no frame jumps them by a big step.
      var biggest = 0.0;
      // (The first frames are the sheet's own quick ease-out start.)
      for (var i = 4; i < steps.length; i++) {
        biggest = math.max(biggest, (steps[i] - steps[i - 1]).distance);
      }
      expect(biggest, lessThan(60), reason: 'no snap between two layouts');
      expect((steps.first - star()).distance, greaterThan(60), reason: 'moved');

      // Half: still a row, now under the title and the artist, not beside.
      expect(star().dy, closeTo(menu().dy, 1), reason: 'still horizontal');
      final artist = tester.getRect(
        find.byKey(const ValueKey('now-playing-artist')),
      );
      expect(star().dy, greaterThan(artist.bottom), reason: 'below details');
      final title = tester.getRect(titleFinder);
      expect(
        title.right,
        greaterThan(star().dx),
        reason: 'the title may use the full width',
      );
    });

    testWidgets(
      'rising towards full fades the times, header and bar; the destination fades in',
      (tester) async {
        final progress = await openPlayer(tester);
        await tester.tap(find.byTooltip('Queue'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(progress(), closeTo(0.65, 0.03), reason: 'half');

        // Opacity of the nearest fading wrapper around something.
        double fadeOf(Finder of) => tester
            .widget<Opacity>(
              find.ancestor(of: of, matching: find.byType(Opacity)).first,
            )
            .opacity;
        final times = find.text('0:00', skipOffstage: false);
        final header = find.byTooltip('Collapse', skipOffstage: false);

        // At half the times are plain, the header is gone, the destination is in.
        expect(fadeOf(times), 1, reason: 'times visible at half');
        expect(fadeOf(header), 0, reason: 'the header is out at half');

        // A held drag up towards full: part way, the times are half faded.
        final zone = tester.getCenter(
          find.bySemanticsLabel('Collapse destination'),
        );
        final drag = await tester.startGesture(zone);
        await drag.moveBy(const Offset(0, -20));
        await tester.pump();
        var sawPartial = false;
        for (var i = 0; i < 12; i++) {
          await drag.moveBy(const Offset(0, -22));
          await tester.pump();
          final v = fadeOf(times);
          if (v > 0.02 && v < 0.98) sawPartial = true;
        }
        expect(
          sawPartial,
          isTrue,
          reason: 'the times fade on the way, not cut',
        );
        expect(progress(), greaterThan(0.8));
        await drag.up();
        await tester.pumpAndSettle();
        expect(progress(), closeTo(1, 0.02));
        expect(fadeOf(times), lessThan(0.05), reason: 'gone at full');
      },
    );

    testWidgets(
      'closing fades the header, the bar and the destination instead of cutting them',
      (tester) async {
        final progress = await openPlayer(tester);
        await tester.tap(find.byTooltip('Queue'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(progress(), closeTo(0.65, 0.03));

        double fadeOf(Finder of) => tester
            .widget<Opacity>(
              find.ancestor(of: of, matching: find.byType(Opacity)).first,
            )
            .opacity;
        final header = find.byTooltip('Collapse', skipOffstage: false);
        final bar = find.byTooltip('Equalizer', skipOffstage: false);
        final destination = find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.text('Queue'),
        );
        expect(fadeOf(header), 0, reason: 'header out at half');
        expect(fadeOf(destination), 1, reason: 'destination in at half');

        // Drag it most of the way down.
        final zone = tester.getCenter(
          find.bySemanticsLabel('Collapse destination'),
        );
        final drag = await tester.startGesture(zone);
        await drag.moveBy(const Offset(0, 20));
        await tester.pump();
        await drag.moveBy(const Offset(0, 260));
        await tester.pump();
        expect(progress(), inInclusiveRange(0.1, 0.5), reason: 'part way');
        expect(fadeOf(header), inExclusiveRange(0, 1), reason: 'header in');
        expect(
          fadeOf(destination),
          inExclusiveRange(0, 1),
          reason: 'destination out',
        );
        expect(fadeOf(bar), greaterThan(0), reason: 'the bar is coming back');
        await drag.up();
        await tester.pumpAndSettle();
      },
    );

    for (final tooltip in const ['Equalizer', 'Lyrics', 'Queue']) {
      testWidgets('a tap on $tooltip opens it to half, a flick goes to full', (
        tester,
      ) async {
        final progress = await openPlayer(tester);
        await tester.tap(find.byTooltip(tooltip));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(progress(), closeTo(0.65, 0.03), reason: 'half');

        await pullToFull(tester);
        expect(progress(), closeTo(1, 0.02), reason: 'full');

        // A flick down from full stops at half, the next one closes.
        await tester.fling(
          find.bySemanticsLabel('Collapse destination'),
          const Offset(0, 300),
          1800,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(progress(), closeTo(0.65, 0.03), reason: 'back to half');
        await tester.fling(
          find.bySemanticsLabel('Collapse destination'),
          const Offset(0, 300),
          1800,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(progress(), closeTo(0, 0.02), reason: 'closed');
      });
    }

    testWidgets(
      'content scrolls only at full; below it the sheet takes the drag',
      (tester) async {
        final progress = await openPlayer(tester);
        await tester.tap(find.byTooltip('Equalizer'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        // What the scroll view really does, not what it is configured with.
        bool canScroll() {
          final position = tester
              .state<ScrollableState>(
                find
                    .descendant(
                      of: find.byType(SheetScrollHandoff),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              )
              .position;
          return position.physics.shouldAcceptUserOffset(position);
        }

        expect(canScroll(), isFalse, reason: 'half');
        // A drag on the content at half raises the sheet.
        await tester.dragFrom(const Offset(206, 560), const Offset(0, -200));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 700));
        expect(progress(), greaterThan(0.7), reason: 'the sheet rose');
        await pullToFull(tester);
      },
    );

    testWidgets('long lyrics: a drag at half raises the sheet before scrolling', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final audio = fakeAudio([]);
      await audio.store.setAddedLyrics(
        song.reference,
        [
          for (var i = 0; i < 60; i++)
            '[${(i ~/ 6).toString().padLeft(2, '0')}:${((i % 6) * 10).toString().padLeft(2, '0')}.00]Line number $i',
        ].join('\n'),
        sourceName: 'long.lrc',
      );
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();
      double progress() => tester
          .widget<PlayerCompositionLayout>(find.byType(PlayerCompositionLayout))
          .progress;
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(progress(), closeTo(0.65, 0.03));
      final list = find.descendant(
        of: find.byType(NowPlayingDestinationContent),
        matching: find.byType(Scrollable),
      );
      ScrollPosition position() =>
          tester.state<ScrollableState>(list.first).position;
      await tester.dragFrom(const Offset(206, 700), const Offset(0, -150));
      await tester.pump();
      expect(progress(), greaterThan(0.7), reason: 'the sheet followed');
      expect(position().pixels, 0, reason: 'and the list did not scroll');
      final scrollView = tester.state<ScrollableState>(list.first).position;
      expect(
        scrollView.physics.shouldAcceptUserOffset(scrollView),
        isFalse,
        reason: 'the lyrics list itself does not take drags below full',
      );

      // At full the long list scrolls by itself.
      await pullToFull(tester);
      final atFull = tester.state<ScrollableState>(list.first).position;
      expect(atFull.physics.shouldAcceptUserOffset(atFull), isTrue);
      await tester.dragFrom(const Offset(206, 700), const Offset(0, -200));
      await tester.pump();
      expect(position().pixels, greaterThan(0), reason: 'it scrolled');
    });

    NowPlayingSheetKind openKind(WidgetTester tester) => tester
        .widget<NowPlayingDestinationContent>(
          find.byType(NowPlayingDestinationContent),
        )
        .kind;

    testWidgets('a swipe on the heading moves between the three destinations', (
      tester,
    ) async {
      await openPlayer(tester);
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(openKind(tester), NowPlayingSheetKind.lyrics);

      // The heading is the strip right under the dots; swipe left goes on.
      final dots = tester.getCenter(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byTooltip('Lyrics'),
        ),
      );
      await tester.dragFrom(dots + const Offset(0, 40), const Offset(-160, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(openKind(tester), NowPlayingSheetKind.queue);

      // Past the last destination nothing happens.
      await tester.dragFrom(dots + const Offset(0, 40), const Offset(-160, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(openKind(tester), NowPlayingSheetKind.queue);

      // Swipe right goes back, twice to the first.
      await tester.dragFrom(dots + const Offset(0, 40), const Offset(160, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(openKind(tester), NowPlayingSheetKind.lyrics);
      await tester.dragFrom(dots + const Offset(0, 40), const Offset(160, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(openKind(tester), NowPlayingSheetKind.eq);
    });

    testWidgets('the swipe strip leaves the heading buttons tappable', (
      tester,
    ) async {
      final progress = await openPlayer(tester);
      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(NowPlayingDestinationContent), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingDestinationContent), findsNothing);
      expect(progress(), closeTo(0, 0.02));
    });

    testWidgets('the destination has no layer of its own over the backdrop', (
      tester,
    ) async {
      await openPlayer(tester);
      await tester.tap(find.byTooltip('Queue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      final layer = tester.widget<ColoredBox>(
        find
            .ancestor(
              of: find.byType(NowPlayingDestinationContent),
              matching: find.byType(ColoredBox),
            )
            .first,
      );
      expect(layer.color.a, 0, reason: 'it shows the same background');
    });

    testWidgets('tapping a queued song plays it and the list does not move', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final audio = fakeAudio([]);
      final tracks = [
        for (var i = 0; i < 30; i++)
          AudioTrack(
            reference: Uri.file('/music/Queued $i.mp3'),
            details: FileDetails(name: 'Queued $i.mp3'),
            tags: AudioTags(title: 'Queued $i', artist: 'The Band'),
          ),
      ];
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks(tracks));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Queued 0'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Queue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await pullToFull(tester);

      ScrollPosition position() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(NowPlayingDestinationContent),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      // It opens with the playing song itself at the top (the shrunk player
      // above shows it, so there is no second pinned card), here the first.
      expect(position().pixels, closeTo(0, 1));
      expect(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.text('Queued 0'),
        ),
        findsOneWidget,
        reason: 'highlighted in the list only, not pinned again above it',
      );

      await tester.dragFrom(const Offset(206, 600), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(position().pixels, greaterThan(200), reason: 'scrolled down');
      final row = find.widgetWithText(ListTile, 'Queued 9');
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      final scrolled = position().pixels;
      final rowTop = tester.getTopLeft(row).dy;

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(audio.controller.title, 'Queued 9', reason: 'it plays');
      expect(position().pixels, scrolled, reason: 'the list did not scroll');
      expect(
        tester.getTopLeft(row).dy,
        closeTo(rowTop, 0.5),
        reason: 'and the tapped row stayed where it was',
      );
      // Songs already played are still in the list.
      expect(audio.controller.queue.entries, hasLength(30));
    });

    testWidgets('dragging an Equalizer band does not lower the sheet', (
      tester,
    ) async {
      final progress = await openPlayer(tester);
      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await pullToFull(tester);
      expect(progress(), closeTo(1, 0.02));
      final slider = find.descendant(
        of: find.byType(NowPlayingDestinationContent),
        matching: find.byType(Slider),
      );
      await tester.drag(slider.first, const Offset(0, 320));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(progress(), closeTo(1, 0.02), reason: 'the slider kept the drag');
    });
  });

  for (final start in const ['title', 'cover', 'tab row']) {
    testWidgets('a downward drag from the $start closes the open destination', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pumpAndSettle();

      double progress() => tester
          .widget<PlayerCompositionLayout>(find.byType(PlayerCompositionLayout))
          .progress;
      expect(progress(), closeTo(0.65, 0.03), reason: 'opens to half');

      final target = switch (start) {
        'title' => find.byKey(const ValueKey('player-composition-metadata')),
        'cover' => find.byKey(const ValueKey('player-composition-artwork')),
        _ => find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byTooltip('Lyrics'),
        ),
      };
      // Start on the thing itself, not on the middle of its box.
      final from = switch (start) {
        'title' => tester.getTopLeft(target) + const Offset(20, 10),
        _ => tester.getCenter(target),
      };
      final gesture = await tester.startGesture(from);
      var last = progress();
      for (var step = 0; step < 8; step++) {
        await gesture.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(progress(), lessThan(last), reason: 'it follows the finger');
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(progress(), closeTo(0, 0.02));
      expect(find.byType(NowPlayingDestinationContent), findsNothing);
    });
  }

  testWidgets('tapping a destination tab still switches without a drag', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final audio = fakeAudio([]);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    unawaited(audio.controller.playTracks([song]));
    await pumpPlayback(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Equalizer'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NowPlayingDestinationContent),
        matching: find.byTooltip('Queue'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NowPlayingDestinationContent>(
            find.byType(NowPlayingDestinationContent),
          )
          .kind,
      NowPlayingSheetKind.queue,
    );
  });

  testWidgets(
    'the compact player header stays clear of the status bar and the toolbar returns',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 24);
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      Rect artwork() => tester.getRect(
        find.byKey(const ValueKey('player-composition-artwork')),
      );
      expect(find.byTooltip('Collapse'), findsOneWidget);
      final toolbar = tester.getRect(find.byTooltip('Collapse'));
      expect(toolbar.top, greaterThanOrEqualTo(48));

      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pumpAndSettle();
      expect(
        artwork().top,
        greaterThanOrEqualTo(48),
        reason: 'the compact header must not run under the status bar',
      );
      expect(find.byTooltip('Collapse').hitTestable(), findsNothing);

      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Collapse').hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byTooltip('Collapse')).top, toolbar.top);
    },
  );

  testWidgets(
    'Now Playing shared geometry transforms every element through 0, 25, 50, 75 and 100%',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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

      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NowPlayingDestinationContent>(
              find.byType(NowPlayingDestinationContent),
            )
            .kind,
        NowPlayingSheetKind.eq,
      );
      expect(find.text('AUDIO ENGINE'), findsOneWidget);

      await tester.drag(
        find.bySemanticsLabel('Collapse destination'),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingDestinationContent), findsNothing);
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .progress,
        closeTo(0, 0.02),
      );

      await tester.tap(find.byTooltip('Equalizer'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byTooltip('Lyrics'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NowPlayingDestinationContent>(
              find.byType(NowPlayingDestinationContent),
            )
            .kind,
        NowPlayingSheetKind.lyrics,
      );
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .progress,
        closeTo(0.65, 0.03),
        reason: 'switching destinations keeps the height',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.byTooltip('Equalizer'),
        ),
      );
      await tester.pumpAndSettle();
      await pullToFull(tester);
      // Presets are grouped: Vocal is under Voice.
      await tester.tap(find.byKey(const ValueKey('eq-category-Voice')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Vocal'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Vocal'));
      await tester.pumpAndSettle();
      expect(audio.store.effects.enabled, isTrue);
      expect(audio.store.effects.preset, 'Vocal');

      // The sheet is long enough to scroll, so bring its heading back.
      await tester.ensureVisible(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('AUDIO ENGINE'), findsNothing);
      expect(audio.store.effects.preset, 'Vocal');

      // Lyrics uses the same shared composition and timed line seeks track.
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pumpAndSettle();
      expect(find.text('LYRICS'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.text('Second Synced Line'),
        ),
      );
      await tester.pumpAndSettle();
      expect(players.last.seeks.last, const Duration(seconds: 5));

      // System Back dismisses open pull-up sheet while staying on Now Playing.
      await Navigator.maybePop(tester.element(find.byType(NowPlayingScreen)));
      await tester.pumpAndSettle();
      expect(find.text('LYRICS'), findsNothing);
      expect(find.byType(NowPlayingScreen), findsOneWidget);

      // Queue reuses the same composition and retains current/upcoming behavior.
      await tester.tap(find.byTooltip('Queue'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.text('Queue'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.text('Morning Song'),
        ),
        findsWidgets,
        reason: 'pinned on top and highlighted in the list',
      );
      expect(
        find.descendant(
          of: find.byType(NowPlayingDestinationContent),
          matching: find.text('Evening Song'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip(RegExp('Remove .* from queue')), findsNothing);
    },
  );

  testWidgets(
    'Now Playing favorite star matches bare icon actions without background highlight',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      final addButton = find.byTooltip('Add to Favorites');
      final moreButton = find.byTooltip('More options');
      expect(addButton, findsOneWidget);
      expect(moreButton, findsOneWidget);
      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);
      final unselectedMaterial = tester.widget<Material>(
        find.descendant(of: addButton, matching: find.byType(Material)),
      );
      expect(unselectedMaterial.color, Colors.transparent);
      expect(unselectedMaterial.shape, const CircleBorder());
      expect(
        tester
            .widget<Icon>(
              find.descendant(of: addButton, matching: find.byType(Icon)),
            )
            .size,
        22,
      );
      expect(tester.getSize(addButton), const Size(44, 44));
      expect(tester.getSize(moreButton), const Size(44, 44));
      expect(
        tester.getCenter(addButton).dy,
        closeTo(tester.getCenter(moreButton).dy, 0.5),
      );
      expect(
        tester.getCenter(find.byIcon(Icons.star_outline_rounded)).dy,
        closeTo(tester.getCenter(find.byIcon(Icons.more_vert)).dy, 0.5),
      );

      await tester.tap(addButton);
      await tester.pumpAndSettle();

      final removeButton = find.byTooltip('Remove from Favorites');
      expect(removeButton, findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      final selectedMaterial = tester.widget<Material>(
        find.descendant(of: removeButton, matching: find.byType(Material)),
      );
      expect(selectedMaterial.color, Colors.transparent);
      expect(selectedMaterial.shape, const CircleBorder());

      // More options opens a full popup menu rather than being constrained to
      // the 44x44 icon button box.
      await tester.tap(moreButton);
      await tester.pumpAndSettle();
      expect(find.text('Bookmarks'), findsOneWidget);
      expect(find.text('Playback speed'), findsOneWidget);
      expect(find.text('File information'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Now Playing bottom bar widens EQ and Queue touch wings while keeping visible sizes',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      final song2 = AudioTrack(
        reference: Uri.file('/music/Evening Song.mp3'),
        details: const FileDetails(name: 'Evening Song.mp3'),
        tags: const AudioTags(title: 'Evening Song', artist: 'The Band'),
      );
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      // Track without lyrics keeps plain 'Lyrics' label at exact fontSize 21.
      unawaited(audio.controller.playTracks([song2, song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Evening Song'),
        ),
      );
      await tester.pumpAndSettle();

      final eqZoneRect = tester.getRect(find.byTooltip('Equalizer'));
      final queueZoneRect = tester.getRect(find.byTooltip('Queue'));
      expect(eqZoneRect.width, 96);
      expect(eqZoneRect.height, 64);
      expect(queueZoneRect.width, 96);
      expect(queueZoneRect.height, 64);

      final eqIconRect = tester.getRect(find.byIcon(Icons.tune_rounded));
      final queueIconRect = tester.getRect(
        find.byIcon(Icons.queue_music_rounded),
      );
      final lyricsRect = tester.getRect(find.text('Lyrics'));
      final lyricsText = tester.widget<Text>(find.text('Lyrics'));
      expect(eqIconRect.width, 23);
      expect(eqIconRect.center.dx, closeTo(36, 1));
      expect(queueIconRect.width, 23);
      expect(queueIconRect.center.dx, closeTo(494 - 36, 1));
      expect(lyricsText.style?.fontSize, 21);
      expect(lyricsRect.center.dx, closeTo(494 / 2, 1));

      // Tapping inside the widened 96dp outer wings (beyond the 58dp icon slot)
      // opens EQ / Queue without intruding near Lyrics.
      await tester.tapAt(Offset(eqZoneRect.right - 12, eqZoneRect.center.dy));
      await tester.pumpAndSettle();
      expect(find.text('AUDIO ENGINE'), findsOneWidget);
      expect(
        tester
            .widget<NowPlayingDestinationContent>(
              find.byType(NowPlayingDestinationContent),
            )
            .kind,
        NowPlayingSheetKind.eq,
      );
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      await audio.store.setAddedLyrics(
        song2.reference,
        '[00:01.00]Evening Line\n',
        sourceName: 'evening.lrc',
      );
      await tester.pumpAndSettle();
      expect(find.text('Evening Line'), findsOneWidget);

      await tester.tapAt(Offset(150, eqZoneRect.center.dy));
      await tester.pumpAndSettle();
      expect(find.text('LYRICS'), findsOneWidget);
      expect(
        tester
            .widget<NowPlayingDestinationContent>(
              find.byType(NowPlayingDestinationContent),
            )
            .kind,
        NowPlayingSheetKind.lyrics,
      );
      await Navigator.maybePop(tester.element(find.byType(NowPlayingScreen)));
      await tester.pumpAndSettle();

      await tester.tapAt(
        Offset(queueZoneRect.left + 12, queueZoneRect.center.dy),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NowPlayingDestinationContent>(
              find.byType(NowPlayingDestinationContent),
            )
            .kind,
        NowPlayingSheetKind.queue,
      );
      expect(find.text('Queue'), findsOneWidget);
    },
  );

  testWidgets(
    'Now Playing cover ignores single tap and double-taps left, middle, and right zones',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final players = <FakePlayer>[];
      final audio = fakeAudio(players);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      players.last.advance(const Duration(seconds: 45));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      final cover = find.byType(AudioArtwork).last;
      final rect = tester.getRect(cover);

      // Single tap does not open an enlarge preview dialog.
      await tester.tapAt(rect.center);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(audio.controller.playing, isTrue);

      Future<void> doubleTapAt(Offset target) async {
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(target);
        await tester.pump(const Duration(milliseconds: 20));
      }

      // Middle double-tap toggles play/pause.
      await doubleTapAt(rect.center);
      expect(audio.controller.playing, isFalse);
      await tester.pump(const Duration(milliseconds: 700));
      await doubleTapAt(rect.center);
      expect(audio.controller.playing, isTrue);
      await tester.pump(const Duration(milliseconds: 700));

      // Left double-tap seeks backward by skipBack (10s default).
      await doubleTapAt(Offset(rect.left + rect.width * 0.15, rect.center.dy));
      expect(players.last.seeks.last, const Duration(seconds: 35));
      await tester.pump(const Duration(milliseconds: 700));

      // Right double-tap seeks forward by skipForward (30s default).
      await doubleTapAt(Offset(rect.right - rect.width * 0.15, rect.center.dy));
      expect(players.last.seeks.last, const Duration(seconds: 65));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'dragging the Mini-Player up grows a card and leaves the screen behind visible',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);

      final mini = tester.getRect(
        find.byKey(const ValueKey('mini-player-card')),
      );
      expect(find.byType(HomeScreen), findsOneWidget);

      final drag = await tester.startGesture(mini.center);
      await drag.moveBy(const Offset(0, -32));
      await tester.pump();
      await drag.moveBy(const Offset(0, -300));
      await tester.pump();

      ClipRRect card() => tester.widget<ClipRRect>(
        find
            .descendant(
              of: find.byType(GrowingPlayerCard),
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      final clip = card().clipper!.getClip(const Size(494, 900));
      expect(
        clip.top,
        greaterThan(200),
        reason: 'a card, not the whole screen',
      );
      expect(clip.top, lessThan(mini.top));
      expect(clip.bottom, inInclusiveRange(mini.bottom, 900));
      expect(clip.tlRadiusX, greaterThan(0));

      // The screen it came from is still there and painted behind the card.
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(HomeScreen, skipOffstage: true), findsOneWidget);
      final scrim = tester.widget<ColoredBox>(
        find.byKey(const ValueKey('growing-card-scrim')),
      );
      expect(scrim.color.a, inInclusiveRange(0.05, 0.5));

      await drag.up();
      await tester.pumpAndSettle();
      final full = tester.widget<ClipRRect>(
        find
            .descendant(
              of: find.byType(GrowingPlayerCard),
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      expect(full.clipBehavior, Clip.none);
    },
  );

  testWidgets(
    'the player body does not resize when the transition ends and the header arrives in motion',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 30, bottom: 20);
      tester.view.viewPadding = const FakeViewPadding(top: 30, bottom: 20);
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);

      final mini = tester.getRect(
        find.byKey(const ValueKey('mini-player-card')),
      );
      final drag = await tester.startGesture(mini.center);
      await drag.moveBy(const Offset(0, -32));
      await tester.pump();
      await drag.moveBy(Offset(0, -mini.top * 0.9));
      await tester.pump();

      final midSize = tester.getSize(find.byType(PlayerCompositionLayout));
      final midHeader = tester.getRect(
        find.byTooltip('Collapse', skipOffstage: false),
      );
      final midBar = tester.getRect(
        find.byTooltip('Lyrics', skipOffstage: false),
      );

      await drag.up();
      await tester.pumpAndSettle();
      final restSize = tester.getSize(find.byType(PlayerCompositionLayout));
      final restHeader = tester.getRect(find.byTooltip('Collapse'));
      final restBar = tester.getRect(find.byTooltip('Lyrics'));

      expect(midSize, restSize, reason: 'no jump when the transition ends');
      // The header rides the card's top edge, so mid-transition it is below
      // its resting place and rises into it with the card.
      expect(midHeader.top, greaterThan(restHeader.top));
      expect(midHeader.top - restHeader.top, lessThan(mini.top * 0.2));
      expect(
        midBar.top,
        greaterThanOrEqualTo(restBar.top),
        reason: 'the bar rises from below instead of appearing in place',
      );
    },
  );

  testWidgets(
    'pausing adds Stop on the left and leaves previous, play and next in place',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);

      Rect inMini(String tooltip) => tester.getRect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.byTooltip(tooltip),
        ),
      );
      expect(audio.controller.playing, isTrue);
      final next = inMini('Next');
      final previous = inMini('Previous');
      final play = inMini('Pause');

      await audio.controller.togglePlay();
      await tester.pumpAndSettle();
      expect(audio.controller.playing, isFalse);
      expect(inMini('Next'), next);
      expect(inMini('Previous'), previous);
      expect(inMini('Play'), play);
      final stop = inMini('Stop and close player');
      expect(stop.right, lessThanOrEqualTo(previous.left + 0.5));
    },
  );

  testWidgets(
    'a long line scrolls slowly to show the rest and back; a short one stays still',
    (tester) async {
      MarqueeText.enabled = true;
      addTearDown(() => MarqueeText.enabled = false);

      Future<double> offsetAfter(Duration time, String text) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 100,
                child: MarqueeText(text, textKey: const ValueKey('line')),
              ),
            ),
          ),
        );
        await tester.pump(time);
        return tester.getTopLeft(find.byKey(const ValueKey('line'))).dx;
      }

      // A 100 dp box centred on the 800 dp test surface.
      const home = 350.0;
      expect(
        await offsetAfter(
          Duration.zero,
          'A very long track title that cannot fit',
        ),
        home,
      );
      // It rests first, then moves left (showing the end), and later returns.
      expect(
        await offsetAfter(
          const Duration(milliseconds: 800),
          'A very long track title that cannot fit',
        ),
        home,
      );
      final moving = await offsetAfter(
        const Duration(seconds: 4),
        'A very long track title that cannot fit',
      );
      expect(moving, lessThan(home - 20));
      final later = await offsetAfter(
        const Duration(seconds: 5),
        'A very long track title that cannot fit',
      );
      expect(later, lessThan(moving));
      // Slow: well under 60 dp in the first second of motion.
      expect(home - moving, lessThan(28 * 4));

      // A line that fits does not move and asks for no frames.
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SizedBox(width: 300, child: MarqueeText('Short')),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(tester.hasRunningAnimations, isFalse);
    },
  );

  testWidgets(
    'the header moves down with the closing card and fades instead of being cut',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();
      final restTop = tester.getRect(find.byTooltip('Collapse')).top;

      final drag = await tester.startGesture(const Offset(247, 300));
      await drag.moveBy(const Offset(0, 30));
      await tester.pump();
      await drag.moveBy(const Offset(0, 200));
      await tester.pump();

      final header = tester.getRect(
        find.byTooltip('Collapse', skipOffstage: false),
      );
      final card = tester
          .widget<ClipRRect>(
            find
                .descendant(
                  of: find.byType(GrowingPlayerCard),
                  matching: find.byType(ClipRRect),
                )
                .first,
          )
          .clipper!
          .getClip(const Size(494, 900));
      expect(
        header.top,
        greaterThan(restTop),
        reason: 'moved down with the card',
      );
      expect(
        header.top,
        greaterThanOrEqualTo(card.top),
        reason: 'inside the card, not cut by its edge',
      );
      final fade = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byTooltip('Collapse', skipOffstage: false),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(fade.opacity, lessThan(1));
      await drag.up();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'the third line (album) fades out as the player shrinks instead of being cut',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final withAlbum = AudioTrack(
        reference: Uri.file('/music/Album Song.mp3'),
        details: const FileDetails(name: 'Album Song.mp3'),
        tags: const AudioTags(
          title: 'Album Song',
          artist: 'The Band',
          album: 'The Long Album',
        ),
      );
      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([withAlbum]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Album Song'),
        ),
      );
      await tester.pumpAndSettle();

      double albumOpacity() => tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.text('The Long Album', skipOffstage: false),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      expect(albumOpacity(), 1);

      // Half way into the compact header the line is already well faded.
      final bar = await tester.startGesture(
        tester.getCenter(find.byTooltip('Lyrics')),
      );
      await bar.moveBy(const Offset(0, -20));
      await tester.pump();
      await bar.moveBy(const Offset(0, -150));
      await tester.pump();
      final mid = albumOpacity();
      expect(mid, lessThan(1));
      await bar.moveBy(const Offset(0, -300));
      await tester.pump();
      expect(albumOpacity(), lessThan(mid + 0.0001));
      await bar.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await pullToFull(tester);
      expect(albumOpacity(), 0);
    },
  );

  group('full-bleed artwork', () {
    final withArt = AudioTrack(
      reference: Uri.file('/music/Covered.mp3'),
      details: const FileDetails(name: 'Covered.mp3'),
      tags: const AudioTags(
        title: 'Covered',
        artist: 'The Band',
        hasArtwork: true,
      ),
    );

    Future<dynamic> openPlayer(
      WidgetTester tester,
      AudioTrack track,
      String title,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([track]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text(title),
        ),
      );
      await tester.pumpAndSettle();
      return audio;
    }

    Rect cover(WidgetTester tester) => tester.getRect(
      find.byKey(const ValueKey('player-composition-artwork')),
    );

    testWidgets(
      'a tap stretches the cover to the top, above the title, and a second tap returns it',
      (tester) async {
        await openPlayer(tester, withArt, 'Covered');
        final card = cover(tester);
        expect(card.width, lessThan(412));
        final titleBefore = tester.getRect(
          find.byKey(const ValueKey('now-playing-title')),
        );

        await tester.tapAt(card.center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final full = cover(tester);
        expect(full.left, closeTo(0, 0.5));
        expect(full.top, closeTo(0, 0.5));
        expect(full.width, closeTo(412, 0.5));
        // It stops above the title; it does not cover the whole screen.
        expect(full.bottom, lessThan(titleBefore.top));
        expect(full.bottom, greaterThan(card.bottom - 1));
        // Everything below stays exactly where it was.
        expect(
          tester.getRect(find.byKey(const ValueKey('now-playing-title'))),
          titleBefore,
        );
        expect(find.byTooltip('Next'), findsOneWidget);
        // The header stays, over the picture.
        final fade = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byTooltip('Collapse', skipOffstage: false),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(fade.opacity, 1);

        await tester.tapAt(const Offset(206, 300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final back = cover(tester);
        expect(back.width, closeTo(card.width, 0.5));
        expect(back.top, closeTo(card.top, 0.5));
      },
    );

    testWidgets(
      'the tall cover fades at its bottom edge and has only a light veil at the top',
      (tester) async {
        await openPlayer(tester, withArt, 'Covered');
        await tester.tapAt(cover(tester).center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final box = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('player-composition-scrim')),
        );
        final colors = (box.decoration as BoxDecoration).gradient!.colors;
        for (final color in colors) {
          expect(
            color.a,
            lessThanOrEqualTo(0.45),
            reason: 'no heavy dark layer',
          );
        }
        // The cover's own bottom edge is masked so it melts into the page.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('player-composition-artwork')),
            matching: find.byType(ShaderMask),
          ),
          findsOneWidget,
        );
        expect(cover(tester).bottom, lessThan(915 * 0.7));
      },
    );

    testWidgets('the tall cover has no drop shadow under its fading bottom', (
      tester,
    ) async {
      await openPlayer(tester, withArt, 'Covered');
      await tester.tapAt(cover(tester).center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final shadows = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byKey(const ValueKey('player-composition-artwork')),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .expand((d) => d.boxShadow ?? const <BoxShadow>[]);
      expect(shadows, isNotEmpty);
      for (final shadow in shadows) {
        expect(shadow.color.a, 0, reason: 'it would show as a dark band');
      }
    });

    testWidgets('the cover grows continuously, not in one step', (
      tester,
    ) async {
      await openPlayer(tester, withArt, 'Covered');
      await tester.tapAt(cover(tester).center);
      await tester.pump();
      var last = cover(tester).height;
      var steps = 0;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        final h = cover(tester).height;
        expect(h, greaterThanOrEqualTo(last - 0.01));
        expect(h - last, lessThan(120), reason: 'no jump');
        if (h > last) steps++;
        last = h;
      }
      expect(steps, greaterThan(8));
    });

    testWidgets('the tall cover is remembered for every song', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      AudioTrack art(String name) => AudioTrack(
        reference: Uri.file('/music/$name.mp3'),
        details: FileDetails(name: '$name.mp3'),
        tags: AudioTags(title: name, artist: 'The Band', hasArtwork: true),
      );
      final plain = AudioTrack(
        reference: Uri.file('/music/Plain.mp3'),
        details: const FileDetails(name: 'Plain.mp3'),
        tags: const AudioTags(title: 'Plain', artist: 'The Band'),
      );
      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(
        audio.controller.playTracks([art('First'), plain, art('Third')]),
      );
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('First'),
        ),
      );
      await tester.pumpAndSettle();
      expect(audio.store.tallCover, isFalse);

      await tester.tapAt(cover(tester).center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(cover(tester).width, closeTo(412, 0.5));
      expect(audio.store.tallCover, isTrue, reason: 'the choice is stored');

      // The next song keeps the mode.
      unawaited(audio.controller.next());
      await pumpPlayback(tester);
      // (a song without its own picture cannot be tall: it shows the card)
      expect(cover(tester).width, lessThan(412));
      expect(audio.store.tallCover, isTrue, reason: 'but the choice stays');

      unawaited(audio.controller.next());
      await pumpPlayback(tester);
      expect(cover(tester).width, closeTo(412, 0.5), reason: 'tall again');

      // Tapping it again turns the mode off for every song.
      await tester.tapAt(cover(tester).center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(cover(tester).width, lessThan(412));
      expect(audio.store.tallCover, isFalse);
    });

    testWidgets('a player opened with the tall choice on starts tall', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final audio = fakeAudio([]);
      await audio.store.setTallCover(true);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([withArt]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Covered'),
        ),
      );
      // From the first frame: it does not grow after the screen has opened.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .immersion,
        1,
      );
      await tester.pumpAndSettle();
      expect(cover(tester).width, closeTo(412, 0.5));
    });

    testWidgets(
      'a double tap in the middle plays or pauses and leaves the cover a card',
      (tester) async {
        final audio = await openPlayer(tester, withArt, 'Covered');
        final card = cover(tester);
        expect(audio.controller.playing, isTrue);
        await tester.tapAt(card.center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(card.center);
        await tester.pumpAndSettle();
        expect(
          audio.controller.playing,
          isFalse,
          reason: 'the middle double-tap paused',
        );
        expect(
          cover(tester).width,
          closeTo(card.width, 0.5),
          reason: 'and the cover stayed a card',
        );
      },
    );

    testWidgets('a track without its own picture does not go full-bleed', (
      tester,
    ) async {
      await openPlayer(tester, song, 'Morning Song');
      final card = cover(tester);
      await tester.tapAt(card.center);
      await tester.pumpAndSettle();
      expect(cover(tester), card);
    });

    testWidgets('opening Lyrics leaves full-bleed', (tester) async {
      await openPlayer(tester, withArt, 'Covered');
      final card = cover(tester);
      await tester.tapAt(card.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(cover(tester).width, closeTo(412, 0.5));
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 700));
      expect(cover(tester).width, lessThan(412));
      expect(find.byType(NowPlayingDestinationContent), findsOneWidget);
    });
  });

  test('the growing card starts on the Mini-Player and ends on the screen', () {
    const screen = Size(400, 800);
    const mini = Rect.fromLTWH(0, 724, 400, 76);
    final start = growingCardFrame(screen, mini, 0);
    expect(start.rect, mini);
    expect(start.radius, 0);
    final end = growingCardFrame(screen, mini, 1);
    expect(end.rect, Offset.zero & screen);
    expect(end.radius, 0);
    final half = growingCardFrame(screen, mini, 0.5);
    expect(half.rect.top, closeTo(362, 0.01));
    expect(half.radius, greaterThan(10));
    var last = 724.0;
    for (var i = 1; i <= 100; i++) {
      final top = growingCardFrame(screen, mini, i / 100).rect.top;
      expect(top, lessThanOrEqualTo(last));
      last = top;
    }
  });

  testWidgets(
    'MiniPlayer swipe up and Now Playing swipe down track finger motion',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song]));
      await pumpPlayback(tester);

      final miniCardCenter = tester.getCenter(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      final dragUp = await tester.startGesture(miniCardCenter);
      await dragUp.moveBy(const Offset(0, -32));
      await tester.pump();
      await dragUp.moveBy(const Offset(0, -180));
      await tester.pump();
      await dragUp.moveBy(const Offset(0, -160));
      await tester.pump();

      expect(find.byType(NowPlayingScreen), findsOneWidget);
      final midComposition = tester.widget<PlayerCompositionLayout>(
        find.byType(PlayerCompositionLayout),
      );
      expect(midComposition.routeProgress, greaterThan(0));
      expect(midComposition.routeProgress, lessThan(1));
      final midArtwork = tester.getRect(
        find.byKey(const ValueKey('player-composition-artwork')),
      );
      expect(midArtwork.top, greaterThan(100));
      expect(midArtwork.top, lessThan(650));
      // No Opacity layer stalls or hides the rising card during upward drag.
      expect(
        find.ancestor(
          of: find.byType(NowPlayingScreen),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );

      await dragUp.up();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .routeProgress,
        closeTo(1, 0.02),
      );

      // Small downward tug snaps cleanly back open.
      final smallDown = await tester.startGesture(const Offset(247, 300));
      await smallDown.moveBy(const Offset(0, 28));
      await tester.pump();
      await smallDown.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .routeProgress,
        lessThan(1),
      );
      await smallDown.up();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .routeProgress,
        closeTo(1, 0.02),
      );

      // Deliberate downward drag tracks finger and dismisses back to MiniPlayer.
      final fullDown = await tester.startGesture(const Offset(247, 300));
      await fullDown.moveBy(const Offset(0, 28));
      await tester.pump();
      await fullDown.moveBy(const Offset(0, 320));
      await tester.pump();
      expect(
        tester
            .widget<PlayerCompositionLayout>(
              find.byType(PlayerCompositionLayout),
            )
            .routeProgress,
        lessThan(0.7),
      );
      await fullDown.up();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsNothing);
      expect(find.byType(MiniPlayer), findsOneWidget);
    },
  );

  testWidgets(
    'Now Playing horizontal cover drag slides artwork smoothly and switches tracks',
    (tester) async {
      tester.view.physicalSize = const Size(494, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final audio = fakeAudio([]);
      final song2 = AudioTrack(
        reference: Uri.file('/music/Evening Song.mp3'),
        details: const FileDetails(name: 'Evening Song.mp3'),
        tags: const AudioTags(title: 'Evening Song', artist: 'The Band'),
      );
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(audio.controller.playTracks([song, song2]));
      await pumpPlayback(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Morning Song'),
        ),
      );
      await tester.pumpAndSettle();

      final initialRect = tester.getRect(find.byType(AudioArtwork).last);
      final swipeLeft = await tester.startGesture(initialRect.center);
      await swipeLeft.moveBy(const Offset(-28, 0));
      await tester.pump();
      await swipeLeft.moveBy(const Offset(-90, 0));
      await tester.pump();
      // While dragging left, the next cover peeks in alongside the shifted cover.
      expect(find.byType(AudioArtwork), findsNWidgets(2));
      expect(
        tester.getCenter(find.byType(AudioArtwork).last).dx,
        lessThan(initialRect.center.dx - 50),
      );

      await swipeLeft.moveBy(const Offset(-140, 0));
      await swipeLeft.up();
      await tester.pumpAndSettle();
      expect(audio.controller.track, song2);
      expect(
        tester.widget<AudioArtwork>(find.byType(AudioArtwork).last).key,
        ValueKey(song2.reference),
      );

      // Swiping right switches smoothly back to the previous track.
      final nextRect = tester.getRect(find.byType(AudioArtwork).last);
      final swipeRight = await tester.startGesture(nextRect.center);
      await swipeRight.moveBy(const Offset(28, 0));
      await tester.pump();
      await swipeRight.moveBy(const Offset(220, 0));
      await tester.pump();
      expect(find.byType(AudioArtwork), findsNWidgets(2));
      await swipeRight.up();
      await tester.pumpAndSettle();
      expect(audio.controller.track, song);
      expect(
        tester.widget<AudioArtwork>(find.byType(AudioArtwork).last).key,
        ValueKey(song.reference),
      );
    },
  );

  testWidgets(
    'Queue destination keeps source context, a pinned current row and the whole queue in order',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final players = <FakePlayer>[];
      final audio = fakeAudio(players);
      final t1 = AudioTrack(
        reference: Uri.file('/music/First.mp3'),
        details: const FileDetails(name: 'First.mp3'),
        tags: const AudioTags(title: 'First Song', artist: 'Artist 1'),
      );
      final t2 = AudioTrack(
        reference: Uri.file('/music/Second.mp3'),
        details: const FileDetails(name: 'Second.mp3'),
        tags: const AudioTags(title: 'Second Song', artist: 'Artist 2'),
      );
      final t3 = AudioTrack(
        reference: Uri.file('/music/Third.mp3'),
        details: const FileDetails(name: 'Third.mp3'),
        tags: const AudioTags(title: 'Third Song', artist: 'Artist 3'),
      );
      final nextUp = AudioTrack(
        reference: Uri.file('/music/NextUp.mp3'),
        details: const FileDetails(name: 'NextUp.mp3'),
        tags: const AudioTags(title: 'Queued Next Track', artist: 'Guest'),
      );

      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      unawaited(
        audio.controller.playTracks(
          [t1, t2, t3],
          start: 1,
          sourceLabel: 'Night Mix',
        ),
      );
      await pumpPlayback(tester);
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.text('Second Song'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Queue'));
      await tester.pumpAndSettle();

      final sheet = find.byType(NowPlayingDestinationContent);
      expect(
        tester.widget<NowPlayingDestinationContent>(sheet).kind,
        NowPlayingSheetKind.queue,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Queue')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Playing Night Mix')),
        findsOneWidget,
      );

      // The playing song is pinned on top and highlighted in the list, which
      // keeps every song in order: the played one stays in it too.
      expect(
        find.descendant(of: sheet, matching: find.text('Second Song')),
        findsWidgets,
      );
      expect(audio.controller.queue.entries, hasLength(3));
      expect(
        find.descendant(of: sheet, matching: find.text('Third Song')),
        findsOneWidget,
      );

      // Play next + Shuffle keeps Next in queue cleanly separate from Shuffling from.
      unawaited(audio.controller.playNext([nextUp]));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Shuffle queue'));
      await tester.pumpAndSettle();

      // A song queued to play next is marked, not given a section of its own.
      expect(
        find.descendant(of: sheet, matching: find.text('NEXT')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Queued Next Track')),
        findsOneWidget,
      );
      expect(find.byTooltip(RegExp('Remove .* from queue')), findsNothing);
      expect(find.text('Timer'), findsNothing);
    },
  );
}
