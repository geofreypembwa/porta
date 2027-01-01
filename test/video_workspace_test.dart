import 'dart:async';
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/presentation/video_mini_player.dart';
import 'package:porta/features/video/presentation/video_player_chrome.dart';
import 'package:porta/features/video/presentation/video_player_screen.dart';
import 'package:porta/features/video/video_services.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/playback/video_playback.dart';

import 'package:porta/features/video/presentation/video_common.dart';
import 'package:porta/shared/brisk_library.dart';

import 'support/fake_audio.dart';
import 'support/fake_video.dart';
import 'support/test_file_access.dart';

VideoServices fakeVideo({
  MediaCoordinator? coordinator,
  List<FakeVideoSession>? sessions,
}) => VideoServices.inMemory(
  coordinator: coordinator,
  createSession: (file, decoder) {
    final session = FakeVideoSession(file, decoder);
    sessions?.add(session);
    return session;
  },
);

AudioServices fakeAudio(MediaCoordinator coordinator) {
  final store = AudioStore();
  return AudioServices(
    store: store,
    controller: AudioController(
      store: store,
      coordinator: coordinator,
      open: (track) async => SelectedFile(
        details: track.details,
        access: TestFileAccess(Uint8List(0)),
        reference: track.reference,
      ),
      createPlayer: FakePlayer.new,
    ),
  );
}

/// Each step of opening a fake session needs a turn of the event loop.
Future<void> pumpPlayback(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  await tester.pumpAndSettle();
}

Future<void> openVideos(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Videos').first);
  await tester.tap(find.text('Videos').first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the library bar fits a narrow phone with large text', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            appBar: briskLibraryBar(
              context,
              title: 'Documents',
              exploring: false,
              onSearch: () {},
              onSwitch: () {},
              onSettings: () {},
              actions: [
                IconButton(onPressed: () {}, icon: const Icon(Icons.more_vert)),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a started video says how much of it was watched', (
    tester,
  ) async {
    final item = VideoItem(
      reference: Uri.file('/v/a.mp4'),
      details: const FileDetails(name: 'a.mp4', byteLength: 1),
    );
    Future<void> show(double? progress) => tester.pumpWidget(
      MaterialApp(
        home: VideoThumbnail(item: item, progress: progress),
      ),
    );
    await show(0.434);
    expect(find.text('43%'), findsOneWidget);
    await show(0.999);
    expect(find.text('99%'), findsOneWidget);
    await show(null);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('Videos opens on Player and remembers Explore in a session', (
    tester,
  ) async {
    final video = fakeVideo();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    await openVideos(tester);
    for (final tab in ['Videos', 'Playlists', 'Collections']) {
      expect(find.widgetWithText(Tab, tab), findsOneWidget);
    }
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(find.text('All video files'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await openVideos(tester);
    expect(find.text('All video files'), findsOneWidget);
    expect(video.workspace, VideoWorkspace.explore);

    // A new application session starts on Player again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, video: fakeVideo()),
    );
    await tester.pumpAndSettle();
    await openVideos(tester);
    expect(find.text('All video files'), findsNothing);
    expect(find.widgetWithText(Tab, 'Collections'), findsOneWidget);
  });

  testWidgets('the floating player opens the same session and closes it', (
    tester,
  ) async {
    final sessions = <FakeVideoSession>[];
    final video = fakeVideo(sessions: sessions);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    final lecture = SelectedFile(
      details: const FileDetails(name: 'Lecture.mp4'),
      access: TestFileAccess(Uint8List(0)),
      // Not a file: path, so nothing is looked for on the real disk.
      reference: Uri.parse('content://test/Lecture.mp4'),
    );
    unawaited(video.playback.playSelection(lecture));
    await pumpPlayback(tester);
    expect(find.byType(VideoMiniPlayer), findsOneWidget);
    expect(find.text('Lecture'), findsOneWidget);

    await tester.tap(find.text('Lecture'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(
      sessions,
      hasLength(1),
      reason: 'opening the player reuses the session',
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(video.playback.playing, isTrue);

    // Opening a finished video plays it again, not a black picture.
    sessions.single.finish();
    await pumpPlayback(tester);
    expect(video.playback.ended, isTrue);
    await tester.tap(find.text('Lecture'));
    await pumpPlayback(tester);
    expect(video.playback.playing, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // So does opening the same file again from Browse or Recent.
    sessions.single.finish();
    await pumpPlayback(tester);
    unawaited(video.playback.playSelection(lecture));
    await pumpPlayback(tester);
    expect(video.playback.playing, isTrue);
    expect(sessions, hasLength(1));

    await tester.tap(find.byTooltip('Close video'));
    await tester.pumpAndSettle();
    expect(video.playback.active, isFalse);
    expect(sessions.single.disposed, isTrue);
    expect(find.text('Lecture'), findsNothing);
  });

  testWidgets('a screen reader finds the bar and can open the player', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final video = fakeVideo();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Lecture.mp4', const [])),
    );
    await pumpPlayback(tester);

    final bar = tester.getSemantics(
      find.bySemanticsLabel('Video: Lecture. Open player.'),
    );
    // Only the bar, not the screen it lies on, and it can be activated.
    expect(bar.rect.height, lessThan(100));
    expect(bar.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    for (final name in ['Pause video', 'Close video']) {
      expect(
        tester.getSemantics(find.byTooltip(name)).rect.size,
        const Size(48, 48),
        reason: name,
      );
    }
    await video.playback.stop();
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  testWidgets('the note about software decoding goes by itself', (
    tester,
  ) async {
    final video = VideoServices.inMemory(
      createSession: (file, decoder) => FakeVideoSession(
        file,
        decoder,
        failToDecode: decoder != DecoderMode.software,
      ),
    );
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Old.avi', const [])),
    );
    await pumpPlayback(tester);
    expect(video.playback.message, contains('software decoding'));

    await tester.pump(VideoPlayback.noticeShownFor);
    await tester.pumpAndSettle();
    expect(video.playback.message, isNull);
    await video.playback.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('the full player counts down to the next video', (tester) async {
    final sessions = <FakeVideoSession>[];
    final store = VideoStore();
    final platform = VideoPlatform(android: false);
    // Two videos that open from memory.
    final video = VideoServices(
      store: store,
      platform: platform,
      playback: VideoPlayback(
        store: store,
        platform: platform,
        open: (item) async => SelectedFile(
          details: item.details,
          access: TestFileAccess(Uint8List(0)),
          reference: item.reference,
        ),
        listSiblings: (_) async => const [],
        createSession: (file, decoder) {
          final session = FakeVideoSession(file, decoder);
          sessions.add(session);
          return session;
        },
      ),
    );
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playItems([
        for (final name in ['One.mp4', 'Two.mp4'])
          VideoItem(
            reference: Uri.file('/videos/$name'),
            details: FileDetails(name: name),
          ),
      ], continuous: true),
    );
    await pumpPlayback(tester);
    expect(video.playback.countdownViewers, 0);
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(video.playback.countdownViewers, 1);

    // Let the controls hide, as they do while watching.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    final replay = find.byWidgetPredicate(
      (widget) => widget is Icon && widget.semanticLabel == 'Replay',
    );
    sessions.last.finish();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 300));
    expect(replay.hitTestable(), findsNothing);
    expect(find.text('Next in 5 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Next in 4 s'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Next in'), findsNothing);
    expect(replay.hitTestable(), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(video.playback.countdownViewers, 0);
  });

  testWidgets('the floating window can be moved, opened and closed', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(412, 892)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final video = fakeVideo();
    await video.store.updateSettings({'miniFloating': true});
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Clip.mp4', const [])),
    );
    await pumpPlayback(tester);
    expect(find.byType(FloatingVideo), findsOneWidget);
    expect(video.playback.active, isTrue);
    final window = find.byIcon(Icons.close);
    expect(window, findsOneWidget);
    expect(find.text('Clip'), findsNothing, reason: 'no bar as well');

    final before = tester.getCenter(window);
    // A finger moves in many small steps.
    final finger = await tester.startGesture(
      tester.getCenter(window) + const Offset(-90, 40),
    );
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(window).dy, lessThan(before.dy - 200));
    expect(video.store.settings.miniY, lessThan(0.7));

    // A tap on the picture opens the full player, and the window steps aside.
    await tester.tapAt(tester.getCenter(window) + const Offset(-90, 40));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(window, findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(window);
    await tester.pumpAndSettle();
    expect(video.playback.active, isFalse);
  });

  testWidgets('screen lock hides controls and Back shows how to unlock', (
    tester,
  ) async {
    final video = fakeVideo();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Clip.mp4', const [])),
    );
    await pumpPlayback(tester);
    await tester.tap(find.text('Clip'));
    await tester.pumpAndSettle();
    await video.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Lock controls'));
    await tester.pump();
    expect(find.byTooltip('Subtitles'), findsNothing);

    // System Back while locked does not leave the player.
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(find.text('Unlock controls'), findsOneWidget);

    await tester.tap(find.text('Unlock controls'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Subtitles'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a video opened from the picker pauses music', (tester) async {
    final coordinator = MediaCoordinator();
    final audio = fakeAudio(coordinator);
    final video = fakeVideo(coordinator: coordinator);
    final mp4 = File('test/fixtures/media/video.mp4').readAsBytesSync();
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async => memorySelection('trip.mp4', mp4),
        audio: audio,
        video: video,
      ),
    );
    unawaited(
      audio.controller.playTracks([
        AudioTrack(
          reference: Uri.file('/music/song.mp3'),
          details: const FileDetails(name: 'song.mp3'),
        ),
      ]),
    );
    await pumpPlayback(tester);
    expect(audio.controller.playing, isTrue);

    await tester.tap(find.text('Open a file'));
    await pumpPlayback(tester);
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    expect(video.playback.playing, isTrue);
    expect(audio.controller.playing, isFalse, reason: 'one audible session');
    expect(coordinator.pausedBy(MediaKind.audio, MediaKind.video), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'stacked video and audio mini-players leave no dock gap between them',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final coordinator = MediaCoordinator();
      final audio = fakeAudio(coordinator);
      final video = fakeVideo(coordinator: coordinator);
      await tester.pumpWidget(
        PortaApp(pickFile: () async => null, audio: audio, video: video),
      );
      await tester.pumpAndSettle();

      unawaited(
        audio.controller.playTracks([
          AudioTrack(
            reference: Uri.file('/music/song.mp3'),
            details: const FileDetails(name: 'song.mp3'),
          ),
        ]),
      );
      await pumpPlayback(tester);
      unawaited(
        video.playback.playSelection(memorySelection('Clip.mp4', const [])),
      );
      await pumpPlayback(tester);

      final videoRect = tester.getRect(find.byType(VideoMiniPlayer));
      final audioRect = tester.getRect(find.byType(MiniPlayer));
      expect(
        (audioRect.top - videoRect.bottom).abs(),
        lessThan(2.0),
        reason: 'VideoMiniPlayer sits flush directly above MiniPlayer.',
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  test('VideoPlatform supports thumbnails on desktop when not iOS', () {
    final desktop = VideoPlatform(android: false);
    addTearDown(desktop.dispose);
    expect(desktop.thumbnailsSupported, !Platform.isIOS);
  });

  Future<VideoServices> openPlayer(WidgetTester tester) async {
    final video = fakeVideo();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Clip.mp4', const [])),
    );
    await pumpPlayback(tester);
    await tester.tap(find.text('Clip'));
    await tester.pumpAndSettle();
    return video;
  }

  Finder panelScroll() => find
      .descendant(
        of: find.byType(PlayerPanel),
        matching: find.byType(Scrollable),
      )
      .first;

  Future<void> closePlayer(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('swipes: left side sets volume, sideways previews a seek', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.playback.pause();
    await tester.pumpAndSettle();
    final player = tester.getRect(find.byType(VideoPlayerScreen));

    // Left half, downwards: volume falls and the level is shown.
    final left = await tester.startGesture(
      Offset(player.left + player.width * 0.2, player.center.dy - 150),
    );
    for (var i = 0; i < 6; i++) {
      await left.moveBy(const Offset(0, 40));
      await tester.pump();
    }
    expect(find.textContaining('Volume : '), findsOneWidget);
    expect(video.playback.volume, lessThan(100));
    await left.up();
    await tester.pumpAndSettle();

    // Right half, up and down, is brightness: it never changes the volume.
    final before = video.playback.volume;
    await tester.dragFrom(
      Offset(player.left + player.width * 0.8, player.center.dy),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(video.playback.volume, before);

    // Sideways to the right moves forward, previewing time and change.
    final start = video.playback.state.position;
    final seek = await tester.startGesture(
      Offset(player.left + player.width * 0.3, player.center.dy),
    );
    for (var i = 0; i < 5; i++) {
      await seek.moveBy(const Offset(40, 0));
      await tester.pump();
    }
    expect(find.textContaining('[+'), findsOneWidget);
    await seek.up();
    await tester.pumpAndSettle();
    expect(video.playback.state.position, greaterThan(start));
    await closePlayer(tester);
  });

  testWidgets('swiped sides can be swapped, and reach can be changed', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.store.updateSettings({
      'swapGestureSides': true,
      'gestureSensitivity': 0.5,
    });
    await video.playback.pause();
    await tester.pumpAndSettle();
    final player = tester.getRect(find.byType(VideoPlayerScreen));
    Future<double> drag(double across) async {
      await video.playback.setVolume(100);
      await tester.dragFrom(
        Offset(player.left + player.width * across, player.center.dy - 150),
        const Offset(0, 240),
      );
      await tester.pumpAndSettle();
      return 100 - video.playback.volume;
    }

    expect(await drag(0.2), 0, reason: 'the left side is brightness now');
    final half = await drag(0.8);
    await video.store.updateSettings({'gestureSensitivity': 1});
    await tester.pumpAndSettle();
    expect(await drag(0.8), closeTo(half * 2, 4));
    await closePlayer(tester);
  });

  testWidgets('the bar opens the player when pulled up, not down', (
    tester,
  ) async {
    final video = fakeVideo();
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Clip.mp4', const [])),
    );
    await pumpPlayback(tester);
    await tester.drag(find.text('Clip'), const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerScreen), findsNothing);
    await tester.drag(find.text('Clip'), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    await closePlayer(tester);
  });

  testWidgets('the tool tray stays until a tap beside it', (tester) async {
    final video = await openPlayer(tester);
    await video.playback.play();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('More quick actions'));
    await tester.pump(const Duration(seconds: 1));
    // Far longer than the controls stay by themselves.
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Night mode'), findsOneWidget);
    expect(find.byTooltip('Lock controls'), findsOneWidget);

    final player = tester.getRect(find.byType(VideoPlayerScreen));
    final beside = Offset(player.center.dx, player.top + player.height * 0.55);
    await tester.tapAt(beside);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Night mode'), findsNothing);
    expect(find.byTooltip('Lock controls'), findsOneWidget);
    await closePlayer(tester);
  });

  testWidgets('an upright phone shows fewer buttons at first', (tester) async {
    tester.view
      ..physicalSize = const Size(412, 892)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openPlayer(tester);
    expect(find.byTooltip('Mute'), findsNothing);
    expect(find.byTooltip('Background play off'), findsNothing);
    await tester.tap(find.byTooltip('More quick actions'));
    await tester.pumpAndSettle();
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Background play'), findsOneWidget);
    await closePlayer(tester);
  });

  testWidgets('subtitles can be dragged into place, or left alone', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.playback.pause();
    await tester.pumpAndSettle();
    Future<void> place(String end) async {
      // The controls may have hidden.
      if (find.byTooltip('Subtitles').hitTestable().evaluate().isEmpty) {
        await tester.tapAt(tester.getCenter(find.byType(VideoPlayerScreen)));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Subtitles'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Move and resize by touch'),
        100,
        scrollable: panelScroll(),
      );
      await tester.tap(find.text('Move and resize by touch'));
      await tester.pumpAndSettle();
      final sample = find.text('Drag up or down. Pinch to resize.');
      // Drawn at the scale subtitles have on an 800 by 600 screen.
      expect(
        tester.widget<Text>(sample).textScaler!.scale(100),
        closeTo(48.1, 0.1),
      );
      final finger = await tester.startGesture(tester.getCenter(sample));
      for (var i = 0; i < 8; i++) {
        await finger.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text(end));
      await tester.pumpAndSettle();
      expect(sample, findsNothing);
    }

    final before = video.store.settings.subtitleStyle;
    await place('Cancel');
    expect(video.store.settings.subtitleStyle, before);
    await place('Done');
    expect(
      video.store.settings.subtitleStyle.bottom,
      greaterThan(before.bottom + 80),
    );
    await closePlayer(tester);
  });

  testWidgets('holding the picture plays faster until the finger lifts', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    expect(video.playback.playing, isTrue);
    final player = tester.getRect(find.byType(VideoPlayerScreen));
    final hold = await tester.startGesture(player.center);
    await tester.pump(const Duration(milliseconds: 700));
    expect(video.playback.rate, 2);
    await hold.up();
    await tester.pump();
    expect(video.playback.rate, 1);
    await closePlayer(tester);
  });

  testWidgets('speed and ratio panels change the player and go back', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.text('1X'));
    await tester.pumpAndSettle();
    expect(find.text('1.00x'), findsOneWidget);
    await tester.tap(find.text('4x'));
    await tester.pumpAndSettle();
    expect(video.playback.rate, 4);

    // Advanced settings is a page of the panel; its arrow returns.
    await tester.tap(find.text('Advanced settings'));
    await tester.pumpAndSettle();
    expect(find.text('Remember speed'), findsOneWidget);
    await tester.tap(find.text('Long-press speed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4x'));
    await tester.pumpAndSettle();
    expect(video.store.settings.longPressSpeed, 4);
    await tester.tap(find.byTooltip('Back to Advanced settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to Speed'));
    await tester.pumpAndSettle();
    expect(find.text('4.00x'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('4.00x'), findsNothing);

    // Closing a panel leaves the controls hidden; a tap brings them back.
    await tester.tapAt(tester.getCenter(find.byType(VideoPlayerScreen)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // One choice of screen or ratio at a time, confirmed at the bottom.
    await tester.tap(find.byTooltip('Ratio'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Remember ratio'),
      200,
      scrollable: panelScroll(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remember ratio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.35:1'));
    await tester.pumpAndSettle();
    expect(video.store.settings.rememberPicture, isTrue);
    expect(video.store.settings.pictureAspect, 2.35);
    expect(find.text('Switched to 2.35:1 aspect ratio.'), findsOneWidget);

    // System Back closes the panel before it leaves the player.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Remember ratio'), findsNothing);
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    await closePlayer(tester);
  });

  testWidgets('quick actions, the More panel and the Subtitle panel', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Mute'));
    await tester.pumpAndSettle();
    expect(video.playback.muted, isTrue);
    expect(find.byTooltip('Unmute'), findsOneWidget);

    // The arrow turns the row into a labelled toolbar.
    await tester.tap(find.byTooltip('More quick actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Night mode'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Night mode')),
      isSemantics(isToggled: true),
    );

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Repeat one'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(PlayerPanel),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Repeat one'));
    await tester.pumpAndSettle();
    expect(video.playback.queue.repeat.name, 'one');

    // Subtitle opens a page of the same panel.
    await tester.scrollUntilVisible(
      find.text('Subtitle'),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(PlayerPanel),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Subtitle'));
    await tester.pumpAndSettle();
    expect(find.text('Current subtitle'), findsOneWidget);
    expect(find.text('Open file'), findsOneWidget);
    await closePlayer(tester);
  });

  testWidgets('toolbar labels break between words, never inside one', (
    tester,
  ) async {
    late double background;
    late double mute;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            background = panelLabelWidth(context, 'Background play');
            mute = panelLabelWidth(context, 'Mute');
            return Center(
              child: SizedBox(
                width: background,
                child: const Text(
                  'Background play',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, height: 1.2),
                ),
              ),
            );
          },
        ),
      ),
    );
    // Short labels keep the usual width.
    expect(mute, 72);
    // "Background" fits on one line, so the label takes two lines
    // ("Background" / "play"), not three ("Backgro" / "und" / "play").
    expect(background, greaterThan(72));
    expect(tester.getSize(find.text('Background play')).height, lessThan(36));
  });

  testWidgets('leaving VideoPlayerScreen restores edgeToEdge UI mode', (
    tester,
  ) async {
    final modes = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
            modes.add(call.arguments.toString());
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await openPlayer(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await closePlayer(tester);

    expect(
      modes.where((call) => call.contains('SystemUiMode.manual')),
      isEmpty,
    );
    if (modes.isNotEmpty) {
      expect(modes.last, contains('SystemUiMode.edgeToEdge'));
    }
  });
}
