import 'dart:async';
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
import 'package:porta/features/audio/presentation/lyrics_screen.dart';
import 'package:porta/features/audio/presentation/queue_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack song(int i) => AudioTrack(
  reference: Uri.file('/music/Album ${i % 4}/Song $i.mp3'),
  details: FileDetails(name: 'Song $i.mp3'),
  folder: '/music/Album ${i % 4}',
  tags: AudioTags(
    title: 'Song $i',
    artist: 'Artist ${i % 3}',
    album: 'Album ${i % 4}',
    genre: 'Genre ${i % 2}',
  ),
);

Future<AudioServices> services() async {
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
        Stream.fromIterable([for (var i = 0; i < 24; i++) song(i)]),
  );
  audio.useLibrary(library);
  await library.reload();
  return audio;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    group('Audio screens at ${size.width.round()}x${size.height.round()}', () {
      Future<AudioServices> open(WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final audio = await services();
        await tester.pumpWidget(
          AudioScope(
            services: audio,
            child: MaterialApp(
              theme: portaTheme(Brightness.light),
              home: const AudioWorkspaceScreen(),
            ),
          ),
        );
        await settle(tester);
        return audio;
      }

      testWidgets('every tab fits and the list is visible', (tester) async {
        await open(tester);
        for (final tab in [
          'Tracks',
          'Albums',
          'Artists',
          'Playlists',
          'Genres',
          'Folders',
        ]) {
          final finder = find.widgetWithText(Tab, tab);
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await settle(tester);
          expect(tester.takeException(), isNull, reason: tab);
        }
        // Back on Tracks, a few rows show beneath the compact header.
        await tester.tap(find.widgetWithText(Tab, 'Tracks'));
        await settle(tester);
        final rowTop = tester.getTopLeft(find.text('Song 0')).dy;
        expect(
          rowTop,
          lessThan(size.height * 0.7),
          reason: 'the list starts high',
        );
        expect(find.text('Song 0'), findsOneWidget);
      });

      testWidgets('search, settings and a detail page fit', (tester) async {
        final audio = await open(tester);
        // Wide bars show a labelled button, narrow ones an icon with a tooltip.
        final wide = size.width >= 700;
        await tester.tap(
          wide
              ? find.textContaining('Search audio')
              : find.byTooltip('Search audio'),
        );
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'search');
        await tester.enterText(find.byType(TextField).first, 'Song');
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'search results');
        await tester.pageBack();
        await settle(tester);

        await tester.tap(find.byTooltip('Audio settings'));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'settings');
        for (var i = 0; i < 6; i++) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -300),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull, reason: 'settings scrolled');
        await tester.pageBack();
        await settle(tester);

        // The queue and lyrics full screens.
        unawaited(
          audio.controller.playTracks([for (var i = 0; i < 6; i++) song(i)]),
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
        final navigator = tester.state<NavigatorState>(
          find.byType(Navigator).first,
        );
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(builder: (_) => const QueueScreen()),
          ),
        );
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'queue');
        navigator.pop();
        await settle(tester);
        unawaited(
          navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => LyricsScreen(track: song(0)),
            ),
          ),
        );
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'lyrics');
      });
    });
  }
}
