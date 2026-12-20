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

Future<void> _open(WidgetTester tester, int count, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final store = AudioStore();
  await store.addMusicFolder('/music');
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

double _tabsTop(WidgetTester tester) {
  final tabs = find.byType(TabBar);
  return tabs.evaluate().isEmpty
      ? double.negativeInfinity
      : tester.getTopLeft(tabs).dy;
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
    // The first little pull already shows part of it.
    final first = await _move(tester, gesture, 40, 5);
    final shown = first.where((t) => t.isFinite).toList();
    expect(shown, isNotEmpty, reason: 'part of the tabs is back');
    for (var i = 1; i < shown.length; i++) {
      expect(shown[i] - shown[i - 1], closeTo(8, 0.01), reason: 'one for one');
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    final resting = _tabsTop(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(_tabsTop(tester), resting, reason: 'partly shown, and it stays');
    expect(resting.isFinite, isTrue);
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
