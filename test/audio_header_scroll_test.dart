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

/// Whether the tabs and chips are showing: the header fades as it hides, so
/// its opacity says where it is.
bool _tabsShown(WidgetTester tester) {
  // Once fully hidden the header is taken out of the tree's visible part.
  if (find.byType(TabBar).evaluate().isEmpty) return false;
  final opacity = tester
      .widgetList<Opacity>(
        find.ancestor(of: find.byType(TabBar), matching: find.byType(Opacity)),
      )
      .first
      .opacity;
  return opacity > 0.5;
}

/// Drags the list up by [distance] in small steps, as a finger would, and
/// reports every change of the tab bar seen on the way and afterwards.
Future<List<bool>> _scrollAndWatch(WidgetTester tester, double distance) async {
  final seen = <bool>[_tabsShown(tester)];
  final gesture = await tester.startGesture(const Offset(200, 600));
  var moved = 0.0;
  while (moved < distance) {
    await gesture.moveBy(const Offset(0, -8));
    moved += 8;
    await tester.pump(const Duration(milliseconds: 16));
    if (_tabsShown(tester) != seen.last) seen.add(!seen.last);
  }
  await gesture.up();
  // Let everything settle, sampling the whole time.
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (_tabsShown(tester) != seen.last) seen.add(!seen.last);
  }
  return seen;
}

void main() {
  // A list that only just overflows is where the header used to flicker: it
  // hid, the list grew, the overflow fell below the minimum and it came back.
  for (final count in [10, 11, 12, 13, 14, 16]) {
    testWidgets('with $count songs the header does not flicker', (
      tester,
    ) async {
      await _open(tester, count, const Size(412, 915));
      final seen = await _scrollAndWatch(tester, 120);
      // It may hide once, or stay; it must not switch back and forth.
      expect(
        seen.length,
        lessThanOrEqualTo(2),
        reason: 'tab bar visibility over time: $seen',
      );
    });
  }

  // The same, on the shorter screens where the header is a larger share.
  for (final size in const [
    Size(1070, 494),
    Size(892, 412),
    Size(740, 360),
    Size(360, 640),
  ]) {
    for (var count = 3; count <= 16; count++) {
      testWidgets(
        'with $count songs at ${size.width.round()}x${size.height.round()} the header does not flicker',
        (tester) async {
          await _open(tester, count, size);
          final seen = await _scrollAndWatch(tester, 160);
          expect(
            seen.length,
            lessThanOrEqualTo(2),
            reason: 'tab bar visibility over time: $seen',
          );
        },
      );
    }
  }

  testWidgets('a long list hides the header on the way down and shows it again '
      'on the first pull back', (tester) async {
    await _open(tester, 60, const Size(412, 915));
    expect(_tabsShown(tester), isTrue);
    await _scrollAndWatch(tester, 200);
    expect(_tabsShown(tester), isFalse, reason: 'hidden while reading down');
    final gesture = await tester.startGesture(const Offset(200, 400));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 8));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_tabsShown(tester), isTrue, reason: 'back on a short pull up');
  });

  testWidgets('a short list never hides the header', (tester) async {
    await _open(tester, 4, const Size(412, 915));
    final seen = await _scrollAndWatch(tester, 120);
    expect(seen, [true]);
  });
}
