import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/continue/continue_card.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack _song(int i) => AudioTrack(
  reference: Uri.file('/music/Song ${i.toString().padLeft(3, '0')}.mp3'),
  details: FileDetails(name: 'Song ${i.toString().padLeft(3, '0')}.mp3'),
  folder: '/music',
  duration: const Duration(minutes: 3),
  tags: AudioTags(
    title: 'Song ${i.toString().padLeft(3, '0')}',
    artist: 'Band',
  ),
);

Future<void> _open(
  WidgetTester tester,
  int count,
  Size size, {
  Uri? stopped,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final store = AudioStore();
  await store.addMusicFolder('/music');
  if (stopped != null) {
    await store.savePosition(stopped, const Duration(minutes: 1));
  }
  final audio = AudioServices(
    store: store,
    controller: AudioController(
      store: store,
      open: (track) async => SelectedFile(
        details: track.details,
        access: TestFileAccess(Uint8List(0)),
        reference: track.reference,
      ),
      createPlayer: FakePlayer.new,
    ),
  );
  final library = AudioLibrary(
    store: store,
    library: LocalLibrary(),
    source: AudioLibrarySource.musicFolders,
    readTags: (path, {artwork = false}) async => ParsedAudio.empty,
    folderExists: (folder) async => true,
    listFolder: (folder) =>
        Stream.fromIterable([for (var i = 0; i < count; i++) _song(i)]),
  );
  audio.useLibrary(library);
  await library.reload();
  await tester.pumpWidget(
    AudioScope(
      services: audio,
      child: MaterialApp(
        theme: portaTheme(Brightness.light),
        home: const AudioWorkspaceScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// The tab bar's top, or negative infinity while it is out of sight: it is
/// always built, and slides up behind the app bar when it is hidden.
double _tabsTop(WidgetTester tester) {
  final tabs = find.byType(TabBar);
  if (tabs.evaluate().isEmpty) return double.negativeInfinity;
  final rect = tester.getRect(tabs);
  final visibleFrom = tester.getBottomLeft(find.byType(AppBar)).dy;
  return rect.bottom <= visibleFrom ? double.negativeInfinity : rect.top;
}

/// Whether [finder] is on screen below the app bar. Used for the filter
/// chips, whose row ignores touches while its scroll hint plays.
bool _inView(WidgetTester tester, Finder finder) {
  if (finder.evaluate().isEmpty) return false;
  final centre = tester.getCenter(finder).dy;
  return centre > tester.getBottomLeft(find.byType(AppBar)).dy &&
      centre < tester.view.physicalSize.height;
}

/// Moves a finger by [dy] in [steps] equal moves and returns the tab bar's
/// top after each one.
Future<List<double>> _move(
  WidgetTester tester,
  TestGesture gesture,
  double dy,
  int steps,
) async {
  final tops = <double>[];
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(0, dy / steps));
    await tester.pump(const Duration(milliseconds: 16));
    tops.add(_tabsTop(tester));
  }
  return tops;
}

void main() {
  testWidgets('Continue listening sits between the controls and the list', (
    tester,
  ) async {
    await _open(tester, 8, const Size(412, 915), stopped: _song(5).reference);
    final heading = tester.getRect(find.text('Continue listening'));
    final card = tester.getRect(find.byType(ContinueCard));
    final first = tester.getRect(find.text('Song 000').last);
    final controls = tester.getRect(find.byTooltip('Shuffle all').first);
    expect(heading.top, greaterThanOrEqualTo(controls.bottom - 1));
    expect(first.top, greaterThan(card.bottom));
    expect(first.top - card.bottom, lessThan(48));
  });

  testWidgets(
    'the tabs follow the finger exactly and stay where it leaves them',
    (tester) async {
      await _open(tester, 60, const Size(412, 915));
      final start = _tabsTop(tester);
      final gesture = await tester.startGesture(const Offset(200, 600));
      // Past the touch slop first, so every later move counts in full.
      await _move(tester, gesture, -30, 3);
      final tops = await _move(tester, gesture, -40, 5);
      for (var i = 1; i < tops.length; i++) {
        expect(tops[i - 1] - tops[i], closeTo(8, 0.01), reason: 'one for one');
      }
      expect(tops.last, lessThan(start), reason: 'it left with the list');
      // Lifted: it does not finish moving, nor come back, by itself.
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 50));
      final resting = _tabsTop(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(_tabsTop(tester), resting, reason: 'stays as left');
    },
  );

  testWidgets('scrolling back brings the tabs back as far as the finger goes, '
      'and they stay', (tester) async {
    await _open(tester, 60, const Size(412, 915));
    final gesture = await tester.startGesture(const Offset(200, 700));
    await _move(tester, gesture, -700, 35);
    expect(_tabsTop(tester), double.negativeInfinity, reason: 'hidden');
    await _move(tester, gesture, 20, 2);
    // The chips are the lower part of what slides back, so a little more of a
    // pull shows part of the tab bar above them.
    final first = await _move(tester, gesture, 60, 6);
    final shown = first.where((t) => t.isFinite).toList();
    expect(shown, isNotEmpty, reason: 'part of the tabs is back');
    for (var i = 1; i < shown.length; i++) {
      expect(shown[i] - shown[i - 1], closeTo(10, 0.01), reason: 'one for one');
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    final resting = _tabsTop(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(_tabsTop(tester), resting, reason: 'partly shown, and it stays');
    expect(resting.isFinite, isTrue);
  });

  testWidgets(
    'the banner stays at the start, the tabs come back first and the buttons '
    'after them',
    (tester) async {
      await _open(tester, 80, const Size(412, 915));
      final banner = find.textContaining('on this device');
      expect(banner.hitTestable(), findsOneWidget);
      expect(find.text('Play all').hitTestable(), findsOneWidget);

      // A scroll view ignores touches while a finger is dragging it, so each
      // step lifts the finger, after a pause so that it does not fling.
      Future<void> pull(double dy, int steps) async {
        final gesture = await tester.startGesture(const Offset(200, 700));
        await _move(tester, gesture, dy, steps);
        await tester.pump(const Duration(milliseconds: 200));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 400));
      }

      await pull(-900, 45);
      expect(banner.hitTestable(), findsNothing);
      expect(_inView(tester, find.text('Favorites')), isFalse);
      expect(find.text('Play all').hitTestable(), findsNothing);

      // A little way back: the tabs and filters, and only them.
      await pull(100, 5);
      expect(_inView(tester, find.text('Favorites')), isTrue);
      expect(
        find.text('Play all').hitTestable(),
        findsNothing,
        reason: 'the buttons come out from under the tabs afterwards',
      );

      // Further back, the buttons come out; the banner waits for the top.
      await pull(150, 8);
      expect(find.text('Play all').hitTestable(), findsOneWidget);
      expect(_inView(tester, find.text('Favorites')), isTrue);
      expect(banner.hitTestable(), findsNothing);

      // And a selection can start from there.
      await tester.tap(find.byTooltip('Select tracks'));
      await tester.pump(); // the list hands its bar up after a frame
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Cancel selection').hitTestable(), findsOneWidget);
      expect(
        _inView(tester, find.text('Favorites')),
        isFalse,
        reason: 'while selecting, only the bar stays and the tabs go',
      );
      await tester.tap(find.byTooltip('Cancel selection'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // All the way back to the top: the banner returns.
      for (var i = 0; i < 4; i++) {
        await pull(600, 30);
      }
      expect(banner.hitTestable(), findsOneWidget);
    },
  );

  testWidgets('every tab starts below the floating tabs and chips', (
    tester,
  ) async {
    await _open(tester, 30, const Size(412, 915));
    for (final tab in ['Artists', 'Genres', 'Playlists', 'Folders', 'Tracks']) {
      // The tab bar scrolls sideways: bring far tabs into reach.
      final bar = find.byType(TabBar);
      if (tab != 'Artists') {
        await tester.drag(bar, Offset(tab == 'Tracks' ? 400 : -400, 0));
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.tap(find.widgetWithText(Tab, tab));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      // The page hands its row up after its first frame.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      final chipsBottom = tester
          .getBottomLeft(
            find.descendant(
              of: find.byType(ActionChip),
              matching: find.text('Favorites'),
            ),
          )
          .dy;
      final first = switch (tab) {
        'Artists' => find.text('1 artist'),
        'Genres' => find.text('1 genre'),
        'Playlists' => find.text('Listening collections'),
        'Folders' => find.text('music'),
        _ => find.text('Song 000'),
      };
      expect(first, findsWidgets, reason: '$tab shows its first item');
      expect(
        tester.getTopLeft(first.first).dy,
        greaterThanOrEqualTo(chipsBottom),
        reason: '$tab is not covered by the floating header',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('pulling all the way back restores the screen as it began', (
    tester,
  ) async {
    await _open(tester, 60, const Size(412, 915));
    final start = _tabsTop(tester);
    final gesture = await tester.startGesture(const Offset(200, 700));
    await _move(tester, gesture, -700, 35);
    await _move(tester, gesture, 900, 45);
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(_tabsTop(tester), start);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [
    Size(1070, 494),
    Size(892, 412),
    Size(740, 360),
    Size(360, 640),
  ]) {
    testWidgets(
      'the same at ${size.width.round()}x${size.height.round()}, with no overflow',
      (tester) async {
        await _open(tester, 60, size);
        final start = _tabsTop(tester);
        final gesture = await tester.startGesture(
          Offset(size.width / 2, size.height * 0.7),
        );
        await _move(tester, gesture, -size.height * 0.6, 20);
        await _move(tester, gesture, -size.height * 0.6, 20);
        expect(_tabsTop(tester), double.negativeInfinity);
        await _move(tester, gesture, size.height * 1.4, 40);
        await gesture.up();
        await tester.pump(const Duration(seconds: 1));
        expect(_tabsTop(tester), start);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
