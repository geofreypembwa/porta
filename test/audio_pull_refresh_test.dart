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
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack song(int i) => AudioTrack(
  reference: Uri.file('/music/Song $i.mp3'),
  details: FileDetails(name: 'Song $i.mp3'),
  folder: '/music',
  tags: AudioTags(title: 'Song $i', artist: 'Band'),
);

void main() {
  testWidgets('pulling the track list down at the top refreshes the library', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final store = AudioStore();
    await store.addMusicFolder('/music');
    final services = AudioServices(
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
    var scans = 0;
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) {
        scans++;
        return Stream.fromIterable([for (var i = 0; i < 60; i++) song(i)]);
      },
    );
    services.useLibrary(library);
    await library.reload();
    final before = scans;

    await tester.pumpWidget(
      AudioScope(
        services: services,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: const AudioWorkspaceScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Song 0'), findsWidgets);

    // Swiping across to another tab is not a refresh.
    await tester.drag(find.text('Song 0').first, const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(scans, before, reason: 'a sideways swipe does not refresh');
    await tester.drag(find.byType(TabBarView), const Offset(600, 0));
    await tester.pumpAndSettle();

    // Nor is pushing against the first tab's edge.
    await tester.drag(find.byType(TabBarView), const Offset(500, 0));
    await tester.pump();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
    expect(scans, before, reason: 'the edge of the tabs does not refresh');

    // Pulling the list down at its top does.
    await tester.drag(find.text('Song 0').first, const Offset(0, 500));
    await tester.pump();
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
    expect(scans, greaterThan(before), reason: 'the library was reloaded');
  });

  testWidgets('the banner count follows the library as it loads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final store = AudioStore();
    await store.addMusicFolder('/music');
    final services = AudioServices(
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
    var tracks = 2;
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) =>
          Stream.fromIterable([for (var i = 0; i < tracks; i++) song(i)]),
    );
    services.useLibrary(library);
    await library.reload();

    await tester.pumpWidget(
      AudioScope(
        services: services,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: const AudioWorkspaceScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('2 tracks'), findsWidgets);

    // The library grows while the screen is open (a refresh, a scan finishing).
    tracks = 60;
    await library.reload();
    await tester.pumpAndSettle();
    expect(find.textContaining('60 tracks · 1 artist'), findsOneWidget);
    expect(find.textContaining('2 tracks · 1 artist'), findsNothing);
  });
}
