import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/audio_groups.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/audio/presentation/collection_screens.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/home/premium_dock.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioServices _fakeAudioWithPicker(AudioStore store) => AudioServices(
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

AudioTrack _track(
  String path, {
  String? volume,
  AudioTags tags = AudioTags.empty,
}) {
  final lastSlash = path.lastIndexOf('/');
  final parent = path.substring(0, lastSlash);
  final name = path.substring(lastSlash + 1);
  return AudioTrack(
    reference: Uri.file(path),
    details: FileDetails(name: name),
    folder: parent,
    volume: volume,
    tags: tags,
  );
}

void main() {
  test(
    'groupFoldersByStorage places Internal first and SD card when available',
    () {
      final volumes = [
        const DeviceVolume(
          id: '/storage/1234-5678',
          name: 'SanDisk SD card',
          removable: true,
          primary: false,
        ),
        const DeviceVolume(
          id: '/storage/emulated/0',
          name: 'Internal shared storage',
          removable: false,
          primary: true,
        ),
        const DeviceVolume(
          id: '/storage/ABCD-EF01',
          name: 'USB OTG Drive',
          removable: true,
          primary: false,
        ),
      ];

      final withSd = groupFoldersByStorage([
        _track('/storage/ABCD-EF01/Podcasts/ep1.mp3', volume: 'USB OTG Drive'),
        _track(
          '/storage/1234-5678/Music/Roadtrip/track1.mp3',
          volume: 'SanDisk SD card',
        ),
        _track(
          '/storage/emulated/0/Download/demo.mp3',
          volume: 'Internal shared storage',
        ),
        _track(
          '/storage/emulated/0/Music/Jazz/blue.mp3',
          volume: 'Internal shared storage',
        ),
      ], volumes: volumes);

      expect(withSd.map((s) => s.label).toList(), [
        'Internal storage',
        'SanDisk SD card',
        'USB OTG Drive',
      ]);
      expect(
        withSd.first.folders.map((f) => (f.name, f.relativePath)).toList(),
        [('Download', 'Download'), ('Jazz', 'Music/Jazz')],
      );
      expect(withSd[1].folders.map((f) => (f.name, f.relativePath)).toList(), [
        ('Roadtrip', 'Music/Roadtrip'),
      ]);

      final withoutSd = groupFoldersByStorage([
        _track(
          '/storage/emulated/0/Music/Pop/song.mp3',
          volume: 'Internal shared storage',
        ),
      ], volumes: volumes);
      expect(withoutSd.map((s) => s.label).toList(), ['Internal storage']);
    },
  );

  test('AudioStore persists added offline lyrics across reloads', () async {
    final temp = await Directory.systemTemp.createTemp('porta-added-lyrics-');
    addTearDown(() => temp.delete(recursive: true));
    final dataFile = JsonFile(
      () async => File('${temp.path}/data.json'),
      maxBytes: 4 << 20,
    );
    final catalogFile = JsonFile(
      () async => File('${temp.path}/catalog.json'),
      maxBytes: 4 << 20,
    );

    final trackUri = Uri.file('/storage/emulated/0/Music/ballad.mp3');
    final store = AudioStore(data: dataFile, catalog: catalogFile);
    await store.load();
    await store.setAddedLyrics(
      trackUri,
      '[00:01.00]Line one\n[00:04.00]Line two',
      sourceName: 'ballad.lrc',
    );
    await store.flush();

    final reloaded = AudioStore(data: dataFile, catalog: catalogFile);
    await reloaded.load();
    expect(reloaded.hasAddedLyrics(trackUri), isTrue);
    expect(reloaded.addedLyricsFor(trackUri)?.sourceName, 'ballad.lrc');
    expect(reloaded.addedLyricsFor(trackUri)?.text, contains('Line two'));

    await reloaded.clearAddedLyrics(trackUri);
    await reloaded.flush();

    final cleared = AudioStore(data: dataFile, catalog: catalogFile);
    await cleared.load();
    expect(cleared.hasAddedLyrics(trackUri), isFalse);
  });

  testWidgets('PremiumDock keeps a transparent backdrop blur without chrome', (
    tester,
  ) async {
    Future<void> pumpDock(ThemeMode mode) => tester.pumpWidget(
      MaterialApp(
        theme: portaTheme(Brightness.light),
        darkTheme: portaTheme(Brightness.dark),
        themeMode: mode,
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              const SizedBox.expand(),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: PremiumDock(
                  selectedIndex: 0,
                  visible: true,
                  onSelected: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    );

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      await pumpDock(mode);
      await tester.pumpAndSettle();

      final blur = tester.widget<BackdropFilter>(
        find.descendant(
          of: find.byType(PremiumDock),
          matching: find.byType(BackdropFilter),
        ),
      );
      expect(blur.filter, isA<ImageFilter>());
      final decorations = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(PremiumDock),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>();
      expect(
        decorations.every(
          (decoration) =>
              decoration.border == null &&
              decoration.boxShadow == null &&
              (decoration.color == null || decoration.color!.a <= 0.2),
        ),
        isTrue,
        reason: 'The dock floats over content without a solid fill, border or shadow.',
      );
    }
  });

  testWidgets('Explore Back steps up folders and returns to Library mode', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('porta/file_picker'), (
          call,
        ) async {
          if (call.method == 'deviceIndexStatus') {
            return {
              'access': 'granted',
              'running': false,
              'paused': false,
              'incomplete': false,
              'counts': {'audio': 2},
              'volumes': [
                {
                  'id': '/storage/emulated/0',
                  'name': 'Internal shared storage',
                  'primary': true,
                  'removable': false,
                  'readOnly': false,
                },
              ],
            };
          }
          if (call.method == 'deviceIndexPage') {
            final offset = (call.arguments as Map)['offset'] as int? ?? 0;
            if (offset > 0) return {'items': <Object>[], 'hasMore': false};
            return {
              'items': [
                {
                  'uri': Uri.file('/storage/emulated/0/Alarms/beep.mp3')
                      .toString(),
                  'name': 'beep.mp3',
                  'parent': '/storage/emulated/0/Alarms',
                  'volume': 'Internal shared storage',
                  'bytes': 123,
                  'modified': 1700000000000,
                },
                {
                  'uri': Uri.file(
                    '/storage/emulated/0/Music/Jazz/kind_of_blue.mp3',
                  ).toString(),
                  'name': 'kind_of_blue.mp3',
                  'parent': '/storage/emulated/0/Music/Jazz',
                  'volume': 'Internal shared storage',
                  'bytes': 456,
                  'modified': 1700000000000,
                },
              ],
              'hasMore': false,
            };
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('porta/file_picker'),
            null,
          ),
    );

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final store = AudioStore();
    final device = DeviceLibrary(android: true);
    await device.sync();
    final local = LocalLibrary();
    final audio = _fakeAudioWithPicker(store);
    final library = audio.library(library: local, device: device);

    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: const Scaffold(body: Center(child: Text('HomeMarker'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    unawaited(openAudioWorkspace(tester.element(find.text('HomeMarker'))));
    await tester.pumpAndSettle();
    await library.reload();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(audio.workspace, AudioWorkspace.explore);

    await tester.tap(find.text('Internal shared storage'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Music'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();
    expect(find.text('kind_of_blue.mp3'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(audio.exploreFolder, '/storage/emulated/0/Music');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(audio.exploreFolder, '/storage/emulated/0');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('All audio files'), findsOneWidget);
    expect(audio.exploreFolder, isNull);

    // Back from Explore root returns to Library mode instead of Home.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(audio.workspace, AudioWorkspace.player);
    expect(find.widgetWithText(Tab, 'Tracks'), findsOneWidget);

    // Back from Library mode exits Audio back to Home.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('HomeMarker'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Tracks'), findsNothing);
  });

  testWidgets(
    'Audio Library Folders groups by Internal & SD storage and opens in Library mode',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('porta/file_picker'), (
            call,
          ) async {
            if (call.method == 'deviceIndexStatus') {
              return {
                'access': 'granted',
                'running': false,
                'paused': false,
                'incomplete': false,
                'counts': {'audio': 2},
                'volumes': [
                  {
                    'id': '/storage/emulated/0',
                    'name': 'Internal shared storage',
                    'primary': true,
                    'removable': false,
                    'readOnly': false,
                  },
                  {
                    'id': '/storage/1234-5678',
                    'name': 'SD card',
                    'primary': false,
                    'removable': true,
                    'readOnly': false,
                  },
                ],
              };
            }
            if (call.method == 'deviceIndexPage') {
              final offset = (call.arguments as Map)['offset'] as int? ?? 0;
              if (offset > 0) {
                return {'items': <Object>[], 'hasMore': false};
              }
              return {
                'items': [
                  {
                    'uri': Uri.file('/storage/emulated/0/Music/LoFi/chill.mp3')
                        .toString(),
                    'name': 'chill.mp3',
                    'parent': '/storage/emulated/0/Music/LoFi',
                    'volume': 'Internal shared storage',
                    'bytes': 1234,
                    'modified': 1700000000000,
                  },
                  {
                    'uri': Uri.file('/storage/1234-5678/Audio/Road/drive.mp3')
                        .toString(),
                    'name': 'drive.mp3',
                    'parent': '/storage/1234-5678/Audio/Road',
                    'volume': 'SD card',
                    'bytes': 5678,
                    'modified': 1700000000000,
                  },
                ],
                'hasMore': false,
              };
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('porta/file_picker'),
              null,
            ),
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final store = AudioStore();
      final device = DeviceLibrary(android: true);
      await device.sync();
      final local = LocalLibrary();
      final audio = _fakeAudioWithPicker(store);
      final library = audio.library(library: local, device: device);

      await tester.pumpWidget(
        AudioScope(
          services: audio,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: const AudioWorkspaceScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await library.reload();
      await tester.pumpAndSettle();

      final foldersTab = find.widgetWithText(Tab, 'Folders');
      await tester.ensureVisible(foldersTab);
      await tester.pumpAndSettle();
      await tester.tap(foldersTab);
      await tester.pumpAndSettle();

      expect(find.text('Internal storage'), findsOneWidget);
      expect(find.text('SD card'), findsOneWidget);
      expect(find.text('LoFi'), findsOneWidget);
      expect(find.text('Road'), findsOneWidget);

      final internalTop = tester.getTopLeft(find.text('Internal storage')).dy;
      final lofiTop = tester.getTopLeft(find.text('LoFi')).dy;
      final sdTop = tester.getTopLeft(find.text('SD card')).dy;
      final roadTop = tester.getTopLeft(find.text('Road')).dy;
      expect(internalTop, lessThan(lofiTop));
      expect(lofiTop, lessThan(sdTop));
      expect(sdTop, lessThan(roadTop));

      // Selecting a folder opens its tracks inside Library mode, never Explore.
      await tester.tap(find.text('LoFi'));
      await tester.pumpAndSettle();
      expect(audio.workspace, AudioWorkspace.player);
      expect(find.byType(AudioFolderScreen), findsOneWidget);
      expect(find.text('Internal storage · Music/LoFi'), findsOneWidget);
      expect(find.text('chill'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AudioFolderScreen), findsNothing);
      expect(audio.workspace, AudioWorkspace.player);
      expect(find.text('Internal storage'), findsOneWidget);
    },
  );

  testWidgets(
    'Playlists Listening collections includes With Lyrics and tracks with added offline lyrics',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final songUri = Uri.file('/music/alpha.mp3');

      final store = AudioStore();
      final local = LocalLibrary();
      await local.toggleFavorite(
        LibraryFile(songUri, const FileDetails(name: 'alpha.mp3')),
      );
      final audio = _fakeAudioWithPicker(store);

      const lrcContent = '[00:01.00]Hello offline lyrics line\n';
      final selectedLyrics = SelectedFile(
        details: const FileDetails(name: 'alpha.lrc'),
        access: TestFileAccess(Uint8List.fromList(utf8.encode(lrcContent))),
        reference: Uri.file('/music/picked.lrc'),
      );

      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: local),
      );
      Future<void> settle([String label = '']) async {
        try {
          await tester.pumpAndSettle(
            const Duration(milliseconds: 100),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 3),
          );
        } on FlutterError catch (e) {
          fail('Timed out settling at "$label": $e');
        }
      }

      await settle('initial');

      await tester.ensureVisible(find.text('Audio').first);
      await tester.tap(find.text('Audio').first);
      await settle('open audio');
      await tester.runAsync(() => audio.loadedLibrary!.reload());
      await settle('after reload');

      Future<void> pumpLyricsIo() async {
        await tester.pump();
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await settle('lyrics io');
      }

      Future<void> openTab(String label) async {
        final tab = find.widgetWithText(Tab, label);
        await tester.ensureVisible(tab);
        await settle('ensure tab $label');
        await tester.tap(tab);
        await settle('open tab $label');
      }

      // Playlists -> Listening collections -> With Lyrics starts empty.
      await openTab('Playlists');
      expect(find.text('Listening collections'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'With Lyrics'), findsOneWidget);

      await tester.tap(find.widgetWithText(ListTile, 'With Lyrics'));
      await pumpLyricsIo();
      expect(find.byType(WithLyricsScreen), findsOneWidget);
      expect(find.text('alpha'), findsNothing);

      // Go back to Tracks, open Lyrics view, add offline lyrics, verify persistence.
      await tester.pageBack();
      await settle('back from empty withLyrics');
      await openTab('Tracks');

      await tester.tap(find.byTooltip('More options for alpha'));
      await settle('more options');
      await tester.tap(find.text('View lyrics'));
      await pumpLyricsIo();

      // Open LyricsScreen with mock picker by directly invoking saved picker:
      unawaited(
        Navigator.of(tester.element(find.byType(LyricsScreen)))
            .pushReplacement<void, void>(
              MaterialPageRoute(
                builder: (_) => LyricsScreen(
                  track: audio.loadedLibrary!.tracks.single,
                  pickFile: () async => selectedLyrics,
                ),
              ),
            ),
      );
      await pumpLyricsIo();
      await tester.tap(find.text('Add offline lyrics'));
      await pumpLyricsIo();
      expect(find.text('Hello offline lyrics line'), findsOneWidget);
      expect(store.hasAddedLyrics(songUri), isTrue);

      await tester.pageBack();
      await settle('back from lyrics');
      await openTab('Playlists');
      await tester.tap(find.widgetWithText(ListTile, 'With Lyrics'));
      await pumpLyricsIo();

      expect(find.text('alpha'), findsOneWidget);
    },
  );

  testWidgets(
    'Audio scroll hides/shows dock, detail, tabs and filters while hero stays hidden until top',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final store = AudioStore();
      final audio = _fakeAudioWithPicker(store);
      final library = LocalLibrary();
      for (var i = 0; i < 40; i++) {
        await library.toggleFavorite(
          LibraryFile(
            Uri.file('/music/s$i.mp3'),
            FileDetails(name: 'Song ${i.toString().padLeft(2, '0')}.mp3'),
          ),
        );
      }

      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: library),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Audio').first);
      await tester.tap(find.text('Audio').first);
      await tester.pumpAndSettle();
      await audio.loadedLibrary!.reload();
      await tester.pumpAndSettle();

      PremiumDock dock() => tester.widget(find.byType(PremiumDock));
      expect(dock().visible, isTrue);
      expect(find.text('40 tracks · 1 artist on this device'), findsOneWidget);

      await tester.drag(find.text('Song 03'), const Offset(0, -520));
      await tester.pumpAndSettle();
      expect(dock().visible, isFalse);
      expect(find.text('Play all'), findsNothing);
      expect(find.widgetWithText(Tab, 'Tracks').hitTestable(), findsNothing);

      // Scroll slightly back up mid-list: dock, top detail, tabs & filters return
      // smoothly, while the Audio hero image remains off-screen.
      final nsv = tester.state<NestedScrollViewState>(
        find.byType(NestedScrollView),
      );
      expect(
        nsv.outerController.position.pixels,
        greaterThan(0),
        reason:
            'outer pixels=${nsv.outerController.position.pixels} max=${nsv.outerController.position.maxScrollExtent}',
      );
      await tester.drag(
        find.textContaining('Song').at(3),
        const Offset(0, 140),
      );
      await tester.pumpAndSettle();
      expect(dock().visible, isTrue);
      expect(find.text('Play all'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Tracks').hitTestable(), findsOneWidget);
      expect(
        nsv.outerController.position.pixels,
        closeTo(nsv.outerController.position.maxScrollExtent, 1.0),
        reason:
            'after +140: outer pixels=${nsv.outerController.position.pixels} max=${nsv.outerController.position.maxScrollExtent} inner=${nsv.innerController.position.pixels}',
      );
      expect(
        find.text('40 tracks · 1 artist on this device').hitTestable(),
        findsOneWidget,
      );
      expect(tester.widgetList(find.byType(Tab)).isNotEmpty, isTrue);
      // Hero banner only comes back when returning all the way to offset 0.
      expect(
        find.text('Audio').hitTestable(),
        findsOneWidget, // Only the AppBar title, not the scrolled-off hero card.
      );

      await tester.drag(
        find.textContaining('Song').at(3),
        const Offset(0, 1200),
      );
      await tester.pumpAndSettle();
      expect(dock().visible, isTrue);
      expect(find.text('Audio').hitTestable(), findsNWidgets(2));
    },
  );

  testWidgets(
    'Audio detail hero stays hidden while scrolling up mid-list and returns at top',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final store = AudioStore();
      final audio = _fakeAudioWithPicker(store);
      final library = LocalLibrary();
      for (var i = 0; i < 40; i++) {
        await library.toggleFavorite(
          LibraryFile(
            Uri.file('/music/s$i.mp3'),
            FileDetails(name: 'Song ${i.toString().padLeft(2, '0')}.mp3'),
          ),
        );
      }

      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, library: library),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Audio').first);
      await tester.tap(find.text('Audio').first);
      await tester.pumpAndSettle();
      await audio.loadedLibrary!.reload();
      await tester.pumpAndSettle();

      final album = audio.loadedLibrary!.albums.reduce(
        (a, b) => a.tracks.length >= b.tracks.length ? a : b,
      );
      await tester.pumpWidget(
        AudioScope(
          services: audio,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: AlbumScreen(albumKey: album.key),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(album.title).hitTestable(), findsNWidgets(2));

      await tester.drag(find.text('Song 03'), const Offset(0, -520));
      await tester.pumpAndSettle();
      expect(find.text(album.title).hitTestable(), findsOneWidget);

      final nsv = tester.state<NestedScrollViewState>(
        find.byType(NestedScrollView),
      );
      expect(nsv.outerController.position.pixels, greaterThan(0));

      await tester.drag(
        find.textContaining('Song').at(3),
        const Offset(0, 140),
      );
      await tester.pumpAndSettle();
      expect(
        nsv.outerController.position.pixels,
        closeTo(nsv.outerController.position.maxScrollExtent, 1.0),
      );
      expect(
        find.text(album.title).hitTestable(),
        findsOneWidget,
        reason: 'Only the AppBar title; the hero stays off-screen mid-list.',
      );

      await tester.drag(
        find.textContaining('Song').at(3),
        const Offset(0, 1200),
      );
      await tester.pumpAndSettle();
      expect(find.text(album.title).hitTestable(), findsNWidgets(2));
    },
  );

  testWidgets(
    'PremiumDock stays anchored at bottom below MiniPlayer under extendBody',
    (tester) async {
      tester.view.physicalSize = const Size(1260, 2730);
      tester.view.devicePixelRatio = 3;
      tester.view.padding = const FakeViewPadding(bottom: 72);
      tester.view.viewPadding = const FakeViewPadding(bottom: 72);
      addTearDown(tester.view.reset);

      final store = AudioStore();
      final audio = _fakeAudioWithPicker(store);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio),
      );
      await tester.pumpAndSettle();

      final track = _track('/qa/song.mp3');
      unawaited(audio.controller.playTracks([track]));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pumpAndSettle();

      final dockRect = tester.getRect(find.byType(PremiumDock));
      final miniMaterial = tester.getRect(
        find
            .descendant(
              of: find.byType(MiniPlayer),
              matching: find.byType(Material),
            )
            .first,
      );

      expect(
        miniMaterial.bottom,
        lessThanOrEqualTo(dockRect.top + 0.5),
        reason:
            'MiniPlayer ($miniMaterial) must sit above PremiumDock ($dockRect), not be overtaken by extendBody padding.',
      );
      expect(dockRect.bottom, closeTo(910, 1.0));
    },
  );
}
