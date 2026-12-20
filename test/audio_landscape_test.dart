import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/audio/presentation/vinyl_record.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

final song = AudioTrack(
  reference: Uri.file('/music/Morning Song.mp3'),
  details: const FileDetails(name: 'Morning Song.mp3'),
  tags: const AudioTags(
    title: 'Morning Song',
    artist: 'The Band',
    album: 'Sunrise',
  ),
);

/// Opens Now Playing on a screen of [size] (logical pixels).
Future<({AudioServices audio, List<FakePlayer> players})> openPlayer(
  WidgetTester tester,
  Size size,
) async {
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
  // The record turns for as long as a song plays, so the screen never settles:
  // let the route finish opening by time instead.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 900));
  return (audio: audio, players: players);
}

/// Lets a pane or route finish moving. `pumpAndSettle` never ends here: the
/// Lyrics spinner and the turning record both run for ever.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 800));
}

void main() {
  // A phone held sideways in three common sizes (logical pixels).
  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    group('landscape ${size.width.round()}x${size.height.round()}', () {
      testWidgets('shows the landscape player with every control in reach', (
        tester,
      ) async {
        await openPlayer(tester, size);
        expect(
          find.byKey(const ValueKey('now-playing-landscape')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        final screen = Offset.zero & size;
        for (final finder in [
          find.byKey(const ValueKey('now-playing-title')),
          find.bySemanticsLabel('Pause'),
          find.byTooltip('Next'),
          find.byTooltip('Previous'),
          find.byTooltip('Equalizer'),
          find.byTooltip('Lyrics'),
          find.byTooltip('Queue'),
          find.byTooltip('Add to Favorites'),
          find.byType(Slider),
        ]) {
          expect(finder, findsWidgets, reason: '$finder');
          final box = tester.getRect(finder.first);
          expect(screen.contains(box.center), isTrue, reason: '$finder $box');
        }
        expect(find.text('Morning Song'), findsWidgets);
      });

      testWidgets('a destination rises as a sheet without overflow', (
        tester,
      ) async {
        await openPlayer(tester, size);
        for (final label in ['Equalizer', 'Lyrics', 'Queue']) {
          await tester.tap(find.byKey(ValueKey('landscape-$label')));
          await settle(tester);
          expect(
            find.byKey(const ValueKey('landscape-pane')),
            findsOneWidget,
            reason: label,
          );
          expect(tester.takeException(), isNull, reason: label);
          // The sheet rises from the bottom edge to under the title row, over
          // the right side only: the title stays above it.
          final pane = tester.getRect(
            find.byKey(const ValueKey('landscape-pane')),
          );
          expect(pane.bottom, size.height, reason: label);
          expect(pane.right, size.width, reason: label);
          expect(
            tester
                .getRect(find.byKey(const ValueKey('now-playing-title')))
                .bottom,
            lessThanOrEqualTo(pane.top),
            reason: label,
          );
          // The record keeps its place beside the sheet.
          expect(find.byKey(const ValueKey('vinyl-record')), findsOneWidget);
          // Back closes the sheet, ready for the next one.
          await tester.binding.handlePopRoute();
          await settle(tester);
          expect(find.byKey(const ValueKey('landscape-pane')), findsNothing);
        }
      });
    });
  }

  testWidgets('the sheet closes with Back, with Done, by tapping its button '
      'again and by pulling it down', (tester) async {
    await openPlayer(tester, const Size(1070, 494));
    final pane = find.byKey(const ValueKey('landscape-pane'));
    expect(pane, findsNothing);

    await tester.tap(find.byKey(const ValueKey('landscape-Equalizer')));
    await settle(tester);
    expect(pane, findsOneWidget);
    expect(find.text('AUDIO ENGINE'), findsOneWidget);
    // The sheet has its own switcher between destinations.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(pane, findsNothing);

    await tester.tap(find.byKey(const ValueKey('landscape-Queue')));
    await settle(tester);
    expect(pane, findsOneWidget);
    // Back closes the pane first and stays in the player.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(pane, findsNothing);
    expect(find.byKey(const ValueKey('now-playing-landscape')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('landscape-Equalizer')));
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(pane, findsNothing);

    // Pulling the sheet down by its handle closes it.
    await tester.tap(find.byKey(const ValueKey('landscape-Queue')));
    await settle(tester);
    expect(pane, findsOneWidget);
    await tester.fling(
      find.byIcon(Icons.keyboard_arrow_down_rounded).last,
      const Offset(0, 300),
      1500,
    );
    await settle(tester);
    expect(pane, findsNothing);
    expect(find.byKey(const ValueKey('now-playing-landscape')), findsOneWidget);

    // Back again leaves the player.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byKey(const ValueKey('now-playing-landscape')), findsNothing);
  });

  testWidgets('the collapse button leaves the player', (tester) async {
    await openPlayer(tester, const Size(1070, 494));
    await tester.tap(find.byTooltip('Collapse'));
    await settle(tester);
    expect(find.byKey(const ValueKey('now-playing-landscape')), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
  });

  testWidgets('the Equalizer works inside the pane', (tester) async {
    final (:audio, :players) = await openPlayer(tester, const Size(1070, 494));
    await tester.tap(find.byKey(const ValueKey('landscape-Equalizer')));
    await settle(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('eq-category-Genres')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('eq-category-Genres')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('eq-preset-Rock')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('eq-preset-Rock')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(audio.store.effects.preset, 'Rock');
    expect(players.last.properties['af'], contains('equalizer=f=31'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a song with lyrics shows them beside the record, one without '
      'does not', (tester) async {
    final (:audio, :players) = await openPlayer(tester, const Size(1070, 494));
    expect(find.text('Hold on to the morning'), findsNothing);
    expect(find.byKey(const ValueKey('vinyl-record')), findsOneWidget);
    await audio.store.setAddedLyrics(
      song.reference,
      '[00:01.00]Hold on to the morning\n[00:05.00]Sing it again',
      sourceName: 'morning.lrc',
    );
    // The player resolves lyrics once per song: open it again.
    await tester.tap(find.byTooltip('Collapse'));
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.text('Morning Song'),
      ),
    );
    await settle(tester);
    expect(find.text('Hold on to the morning'), findsOneWidget);
    // Opening the Equalizer covers them with the sheet.
    final lyricsBox = tester.getRect(find.text('Hold on to the morning'));
    await tester.tap(find.byKey(const ValueKey('landscape-Equalizer')));
    await settle(tester);
    expect(
      tester
          .getRect(find.byKey(const ValueKey('landscape-pane')))
          .overlaps(lyricsBox),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('turning the record seeks: clockwise forward, the other way '
      'back, with the times following the finger', (tester) async {
    final (:audio, :players) = await openPlayer(tester, const Size(1070, 494));
    final player = players.single;
    player.advance(const Duration(seconds: 60));
    await settle(tester);
    final centre = tester.getCenter(find.byKey(const ValueKey('vinyl-record')));
    final r =
        tester.getSize(find.byKey(const ValueKey('vinyl-record'))).width /
        (1 + 2 * VinylRecord.margin) /
        2;
    Offset at(double degrees) {
      final a = degrees * math.pi / 180;
      return centre + Offset(math.cos(a), math.sin(a)) * (r * 0.75);
    }

    // Half a turn clockwise: a three-minute song is worth 15 s a turn.
    var gesture = await tester.startGesture(at(0));
    await gesture.moveTo(at(90));
    await gesture.moveTo(at(180));
    await tester.pump();
    expect(
      find.text('1:07'),
      findsOneWidget,
      reason: 'times follow the finger',
    );
    expect(player.seeks, isEmpty, reason: 'no seek until the finger lifts');
    await gesture.up();
    await settle(tester);
    expect(player.seeks.last.inMilliseconds, closeTo(67500, 50));

    // A full turn back.
    gesture = await tester.startGesture(at(0));
    for (final degrees in [-90, -180, -270, -360]) {
      await gesture.moveTo(at(degrees.toDouble()));
    }
    await gesture.up();
    await settle(tester);
    expect(player.seeks.last.inMilliseconds, closeTo(52500, 50));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the player fills the window under the bars and the cutout, with '
      'its controls clear of them', (tester) async {
    tester.view.viewPadding = const FakeViewPadding(
      left: 30,
      top: 24,
      bottom: 20,
    );
    tester.view.padding = const FakeViewPadding(left: 30, top: 24, bottom: 20);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    await openPlayer(tester, const Size(1070, 494));
    final record = tester.getRect(find.byKey(const ValueKey('vinyl-record')));
    expect(record.top, lessThan(24), reason: 'the record reaches the top');
    expect(record.left, lessThan(0));
    expect(record.bottom, greaterThan(494 - 20));
    final title = tester.getRect(
      find.byKey(const ValueKey('now-playing-title')),
    );
    expect(title.top, greaterThanOrEqualTo(24));
    for (final name in ['Equalizer', 'Lyrics', 'Queue']) {
      expect(
        tester.getRect(find.byKey(ValueKey('landscape-$name'))).bottom,
        lessThanOrEqualTo(494 - 20),
        reason: name,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tall portrait phone keeps the portrait player', (
    tester,
  ) async {
    await openPlayer(tester, const Size(494, 1070));
    expect(find.byKey(const ValueKey('now-playing-landscape')), findsNothing);
    expect(find.byKey(const ValueKey('now-playing-title')), findsOneWidget);
  });
}
