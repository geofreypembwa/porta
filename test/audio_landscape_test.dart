import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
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

      testWidgets('a destination opens in a side pane without overflow', (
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
          // The player is still fully there beside the pane.
          expect(find.bySemanticsLabel('Pause'), findsOneWidget);
          final pane = tester.getRect(
            find.byKey(const ValueKey('landscape-pane')),
          );
          final transport = tester.getRect(find.bySemanticsLabel('Pause'));
          expect(pane.overlaps(transport), isFalse, reason: label);
          // The record keeps its place beside the pane.
          expect(find.byKey(const ValueKey('vinyl-record')), findsOneWidget);
          // Back closes the pane, ready for the next one.
          await tester.binding.handlePopRoute();
          await settle(tester);
          expect(find.byKey(const ValueKey('landscape-pane')), findsNothing);
        }
      });
    });
  }

  testWidgets('the pane closes with Back and with Done', (tester) async {
    await openPlayer(tester, const Size(1070, 494));
    final pane = find.byKey(const ValueKey('landscape-pane'));
    expect(pane, findsNothing);

    await tester.tap(find.byKey(const ValueKey('landscape-Equalizer')));
    await settle(tester);
    expect(pane, findsOneWidget);
    expect(find.text('AUDIO ENGINE'), findsOneWidget);
    // The pane has its own switcher between destinations, so the three
    // buttons give way to it while it is open.
    expect(find.byKey(const ValueKey('landscape-Lyrics')), findsNothing);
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
    // Opening the Equalizer swaps the lyrics for the pane.
    await tester.tap(find.byKey(const ValueKey('landscape-Equalizer')));
    await settle(tester);
    expect(find.text('Hold on to the morning'), findsNothing);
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
