import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/audio/presentation/track_list_view.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

/// Repeats the navigation paths from the physical-device report while
/// playback updates arrive, so any framework assertion fails the test.
void main() {
  late List<FakePlayer> players;
  late AudioServices audio;
  late LocalLibrary library;

  Future<void> setUpApp(WidgetTester tester) async {
    // A phone-sized window: 360 × 800 logical pixels.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    players = [];
    final store = AudioStore();
    audio = AudioServices(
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
    library = LocalLibrary();
    for (final name in ['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo']) {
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
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
  }

  /// Lyrics looks for an .lrc file with real file access. Each check needs
  /// real time to complete and a pump to deliver its result.
  Future<void> finishFileChecks(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await settle(tester);
  }

  /// Simulates the engine's position stream while the UI changes.
  void tick() {
    if (players.isNotEmpty && !players.last.disposed) {
      players.last.advance(const Duration(milliseconds: 500));
    }
  }

  Future<void> openAudio(WidgetTester tester) async {
    final entry = find.text('Audio').first;
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await settle(tester);
    await audio.loadedLibrary!.reload();
    await settle(tester);
  }

  testWidgets('workspaces, Now Playing and Lyrics survive repeated use', (
    tester,
  ) async {
    await setUpApp(tester);
    await openAudio(tester);
    expect(find.text('Alpha'), findsWidgets);

    await tester.tap(find.text('Alpha').first);
    await settle(tester);
    expect(audio.controller.playing, isTrue);

    for (var round = 0; round < 4; round++) {
      await tester.tap(find.text('Explore'));
      tick();
      await settle(tester);
      await tester.tap(find.text('Library'));
      tick();
      await settle(tester);

      await tester.tap(find.byTooltip('Pause').first);
      await settle(tester);
      await tester.tap(find.byTooltip('Play').first);
      await settle(tester);

      // Open Now Playing from the mini-player and collapse it.
      await tester.tap(find.textContaining(audio.controller.title).last);
      await settle(tester);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      tick();

      // Lyrics pull-up sheet and full-screen Lyrics, with track changes while open.
      await tester.tap(find.text('Lyrics'));
      await finishFileChecks(tester);
      await tester.tap(find.byTooltip('Full screen lyrics'));
      await finishFileChecks(tester);
      unawaited(audio.controller.next());
      tick();
      await finishFileChecks(tester);
      unawaited(audio.controller.previous());
      await finishFileChecks(tester);
      await tester.pageBack();
      await settle(tester);

      // Sheets in succession.
      await tester.tap(find.byTooltip('Equalizer'));
      await settle(tester);
      await tester.tap(find.byTooltip('Sleep timer'));
      await settle(tester);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      await tester.tap(find.byTooltip('More options').last);
      await settle(tester);
      await tester.tap(find.text('File information'));
      await settle(tester);
      await tester.tapAt(const Offset(10, 10));
      await settle(tester);

      await tester.tap(find.byTooltip('Collapse'));
      await settle(tester);
    }
    expect(audio.controller.active, isTrue);
  });

  testWidgets('menus, playlists, queue and settings survive rapid use', (
    tester,
  ) async {
    await setUpApp(tester);
    await openAudio(tester);
    await tester.tap(find.text('Bravo').first);
    await settle(tester);

    for (var round = 0; round < 3; round++) {
      // Track overflow, then Add to playlist and a cancelled dialog.
      await tester.tap(find.byTooltip('More options for Charlie').first);
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('Add to playlist'),
        100,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('Add to playlist'));
      await settle(tester);
      await tester.tap(find.text('New playlist').last);
      await settle(tester);
      if (round == 0) {
        await tester.enterText(find.byType(TextField).last, 'Mix');
        await tester.tap(find.text('Create'));
      } else {
        await tester.tap(find.text('Cancel'));
      }
      tick();
      await settle(tester);

      // Queue pull-up sheet: open, drag to reorder, remove, close.
      await tester.tap(find.textContaining(audio.controller.title).last);
      await settle(tester);
      await tester.tap(find.byTooltip('Queue'));
      await settle(tester);
      final handles = find.byIcon(Icons.drag_handle);
      if (handles.evaluate().length >= 2) {
        await tester.drag(handles.at(1), const Offset(0, 140));
        tick();
        await settle(tester);
      }
      await tester.drag(find.byType(Dismissible).last, const Offset(-400, 0));
      await settle(tester);
      await tester.tap(find.byTooltip('Close queue'));
      await settle(tester);
      await tester.tap(find.byTooltip('Collapse'));
      await settle(tester);

      // Albums and settings.
      await tester.tap(find.widgetWithText(Tab, 'Albums'));
      await settle(tester);
      final playlists = find.widgetWithText(Tab, 'Playlists');
      await tester.ensureVisible(playlists);
      await settle(tester);
      await tester.tap(playlists);
      await settle(tester);
      final playlist = find.widgetWithText(ListTile, 'Mix');
      // Scrolling hides the header controls, which changes the list's
      // height, so scroll once to let that settle and again to reach the row.
      for (var attempt = 0; attempt < 2; attempt++) {
        final list = find
            .descendant(
              of: find.byType(TabBarView),
              matching: find.byType(CustomScrollView),
            )
            .hitTestable()
            .first;
        await tester.scrollUntilVisible(
          playlist,
          100,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        if (attempt == 0) await settle(tester);
      }
      await Scrollable.ensureVisible(tester.element(playlist), alignment: 0.5);
      await settle(tester);
      await tester.tap(playlist);
      await settle(tester);
      expect(find.byTooltip('Playlist options'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      // The playlist list was scrolled, which took the tabs away with it; the
      // way to bring them back is to scroll the other way.
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(0, 800));
        await settle(tester);
      }
      // Playlists is the fourth tab: swipe back to Tracks.
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(TabBarView), const Offset(700, 0));
        await settle(tester);
      }
      await tester.tap(find.byTooltip('Audio settings'));
      await settle(tester);
      await tester.pageBack();
      await settle(tester);

      // Library refresh and a theme change while playing.
      unawaited(audio.loadedLibrary!.reload());
      tick();
      await settle(tester);
      await library.changeTheme(
        round.isEven ? ThemeMode.dark : ThemeMode.light,
      );
      await settle(tester);
    }
  });

  testWidgets('rotation and leaving Audio while playing', (tester) async {
    await setUpApp(tester);
    for (var round = 0; round < 3; round++) {
      await openAudio(tester);
      final workspace = find.byType(AudioWorkspaceScreen);
      final state = tester.state(workspace);
      final trackList = find.byType(TrackListView).hitTestable();
      final track = find.descendant(
        of: trackList,
        matching: find.text('Delta'),
      );
      await tester.scrollUntilVisible(
        track,
        120,
        scrollable: find.descendant(
          of: trackList,
          matching: find.byType(Scrollable),
        ),
      );
      await Scrollable.ensureVisible(tester.element(track), alignment: 0.5);
      await settle(tester);
      await tester.tap(track.hitTestable());
      await settle(tester);
      expect(audio.controller.title, 'Delta');
      expect(audio.controller.playing, isTrue);
      final player = players.last;

      // Cross the sidebar breakpoint as well as changing orientation.
      tester.view.physicalSize = const Size(2700, 1080);
      tick();
      await settle(tester);
      expect(tester.state(workspace), same(state));
      expect(find.byTooltip('Back').hitTestable(), findsOneWidget);
      tester.view.physicalSize = const Size(1080, 2400);
      await settle(tester);
      expect(tester.state(workspace), same(state));
      expect(players.last, same(player));
      await tester.tap(find.byTooltip('Back').hitTestable());
      await settle(tester);
      expect(workspace, findsNothing);
      expect(
        audio.controller.playing,
        isTrue,
        reason: 'leaving Audio keeps playing',
      );
    }
    await audio.controller.stop();
    await settle(tester);
  });
}
