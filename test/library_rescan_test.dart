import 'dart:async';

import 'package:flutter/services.dart';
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
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/presentation/documents_workspace.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/video_library.dart';
import 'package:porta/features/video/presentation/video_settings_screen.dart';
import 'package:porta/features/video/presentation/video_workspace.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

/// A fake Android index that counts the scans it is asked for.
class _Index {
  _Index({this.access = 'granted', this.running = false}) {
    last = DateTime.now().subtract(const Duration(hours: 1));
  }

  String access;
  bool running;
  late DateTime last;
  int scans = 0;

  void install(TestWidgetsFlutterBinding binding) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'deviceIndexStart') {
        scans++;
        last = DateTime.now();
        return null;
      }
      return call.method == 'deviceIndexStatus'
          ? {
              'access': access,
              'running': running,
              'last': last.millisecondsSinceEpoch,
            }
          : null;
    });
  }

  static const channel = MethodChannel('test/library-rescan');

  DeviceLibrary device() => DeviceLibrary(android: true, channel: channel);

  /// Pretends the last scan finished [age] ago.
  Future<void> scannedAgo(DeviceLibrary device, Duration age) async {
    last = DateTime.now().subtract(age);
    await device.sync();
  }
}

void resume(WidgetTester tester) {
  tester.binding
    ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
    ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

AudioTrack song(int i) => AudioTrack(
  reference: Uri.file('/music/Song $i.mp3'),
  details: FileDetails(name: 'Song $i.mp3'),
  folder: '/music',
  tags: AudioTags(title: 'Song $i', artist: 'Band'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeviceLibrary.rescan', () {
    late _Index index;
    setUp(() => index = _Index());
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_Index.channel, null),
    );

    test('scans when PORTA may read the device', () async {
      index.install(TestWidgetsFlutterBinding.instance);
      final device = index.device();
      addTearDown(device.dispose);
      await device.sync();
      expect(await device.rescan(), isTrue);
      expect(index.scans, 1);
    });

    test('says no, and scans nothing, without access', () async {
      index = _Index(access: 'denied');
      index.install(TestWidgetsFlutterBinding.instance);
      final device = index.device();
      addTearDown(device.dispose);
      await device.sync();
      expect(await device.rescan(), isFalse);
      expect(index.scans, 0);
    });

    test('leaves a scan that is already running alone', () async {
      index = _Index(running: true);
      index.install(TestWidgetsFlutterBinding.instance);
      final device = index.device();
      addTearDown(device.dispose);
      await device.sync();
      expect(await device.rescan(), isTrue, reason: 'it will find the files');
      expect(index.scans, 0, reason: 'no second scan on top of it');
    });
  });

  group('Documents', () {
    late _Index index;
    late DeviceLibrary device;
    late DocumentServices services;

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      index = _Index();
      index.install(tester.binding);
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _Index.channel,
          null,
        ),
      );
      device = index.device();
      addTearDown(device.dispose);
      await device.sync();
      services = DocumentServices.inMemory();
      services.library(library: LocalLibrary(), device: device);
      await tester.pumpWidget(
        DocumentScope(
          services: services,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: const DocumentsWorkspaceScreen(onOpen: _ignore),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('looks for new documents when opened and when resumed', (
      tester,
    ) async {
      await open(tester);
      expect(index.scans, 1, reason: 'the last scan was an hour ago');

      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 1, reason: 'the last scan was just now');

      await index.scannedAgo(device, const Duration(minutes: 5));
      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 2);

      await index.scannedAgo(device, const Duration(minutes: 5));
      device.paused = true;
      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 2, reason: 'a paused scan stays paused');
    });

    testWidgets('Refresh library in the menu scans the device', (tester) async {
      await open(tester);
      final before = index.scans;
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refresh library'));
      await tester.pumpAndSettle();
      expect(index.scans, before + 1);
    });

    testWidgets('pulling the list down scans the device', (tester) async {
      await open(tester);
      final before = index.scans;
      await tester.fling(
        find.byType(CustomScrollView).first,
        const Offset(0, 500),
        1000,
      );
      await tester.pumpAndSettle();
      expect(index.scans, before + 1);
    });

    testWidgets('Refresh library re-reads the index when it cannot scan', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final index = _Index(access: 'denied')..install(tester.binding);
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _Index.channel,
          null,
        ),
      );
      final device = index.device();
      addTearDown(device.dispose);
      await device.sync();
      final services = DocumentServices.inMemory();
      final library = services.library(library: LocalLibrary(), device: device);
      await tester.pumpWidget(
        DocumentScope(
          services: services,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: const DocumentsWorkspaceScreen(onOpen: _ignore),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var reloads = 0;
      library.addListener(() => reloads++);
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refresh library'));
      await tester.pumpAndSettle();
      expect(index.scans, 0, reason: 'no access, no scan');
      expect(reloads, greaterThan(0), reason: 'the library was re-read');
    });
  });

  group('Audio', () {
    late _Index index;
    late DeviceLibrary device;

    Future<AudioLibrary> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      index = _Index();
      index.install(tester.binding);
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _Index.channel,
          null,
        ),
      );
      device = index.device();
      addTearDown(device.dispose);
      await device.sync();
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
      final library = AudioLibrary(
        store: store,
        library: LocalLibrary(),
        device: device,
        source: AudioLibrarySource.musicFolders,
        readTags: (path, {artwork = false}) async => ParsedAudio.empty,
        folderExists: (folder) async => true,
        listFolder: (folder) =>
            Stream.fromIterable([for (var i = 0; i < 60; i++) song(i)]),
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
      return library;
    }

    testWidgets('looks for new music when opened and when resumed', (
      tester,
    ) async {
      await open(tester);
      expect(index.scans, 1, reason: 'the last scan was an hour ago');

      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 1, reason: 'the last scan was just now');

      await index.scannedAgo(device, const Duration(minutes: 5));
      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 2);
    });

    testWidgets('pulling the track list down scans the device', (tester) async {
      await open(tester);
      final before = index.scans;
      await tester.drag(find.text('Song 0').first, const Offset(0, 500));
      await tester.pump();
      expect(find.byType(RefreshProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();
      expect(index.scans, before + 1);
    });

    testWidgets('Refresh library in Audio settings scans the device', (
      tester,
    ) async {
      await open(tester);
      final before = index.scans;
      await tester.tap(find.byTooltip('Audio settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Refresh library'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Refresh library'));
      await tester.pumpAndSettle();
      expect(index.scans, before + 1);
    });
  });

  group('Videos', () {
    late _Index index;
    late DeviceLibrary device;

    Future<VideoLibrary> open(
      WidgetTester tester, {
      String access = 'granted',
      Widget home = const VideoWorkspaceScreen(),
      Size size = const Size(1080, 2400),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      index = _Index(access: access)..install(tester.binding);
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          _Index.channel,
          null,
        ),
      );
      device = index.device();
      addTearDown(device.dispose);
      await device.sync();
      final services = VideoServices.inMemory();
      final library = services.library(library: LocalLibrary(), device: device);
      await tester.pumpWidget(
        VideoScope(
          services: services,
          child: MaterialApp(theme: portaTheme(Brightness.light), home: home),
        ),
      );
      await tester.pumpAndSettle();
      return library;
    }

    testWidgets('looks for new videos when opened and when resumed', (
      tester,
    ) async {
      await open(tester);
      expect(index.scans, 1, reason: 'the last scan was an hour ago');

      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 1, reason: 'the last scan was just now');

      await index.scannedAgo(device, const Duration(minutes: 5));
      resume(tester);
      await tester.pumpAndSettle();
      expect(index.scans, 2);
    });

    testWidgets('pulling a list down scans the device, however short', (
      tester,
    ) async {
      await open(tester);
      final before = index.scans;
      await tester.fling(
        find.text('No videos found yet.'),
        const Offset(0, 500),
        1000,
      );
      await tester.pumpAndSettle();
      expect(index.scans, before + 1);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Explore'));
      await tester.pumpAndSettle();
      await tester.fling(
        find.text('All video files'),
        const Offset(0, 500),
        1000,
      );
      await tester.pumpAndSettle();
      expect(index.scans, before + 2, reason: 'Explore too');
    });

    testWidgets('Refresh library in Video settings scans the device', (
      tester,
    ) async {
      await open(
        tester,
        home: const VideoSettingsScreen(),
        size: const Size(2400, 2400),
      );
      await tester.scrollUntilVisible(
        find.text('Refresh library'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Refresh library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refresh library'));
      await tester.pumpAndSettle();
      expect(index.scans, 1);
    });

    testWidgets('refreshing re-reads the index when it cannot scan', (
      tester,
    ) async {
      final library = await open(tester, access: 'denied');
      var reloads = 0;
      library.addListener(() => reloads++);
      await library.refresh();
      expect(index.scans, 0, reason: 'no access, no scan');
      expect(reloads, greaterThan(0), reason: 'the library was re-read');
    });
  });
}

void _ignore(LibraryFile file) {}
