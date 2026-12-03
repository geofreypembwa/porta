import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/video/presentation/video_mini_player.dart';
import 'package:porta/features/video/presentation/video_player_chrome.dart';
import 'package:porta/features/video/presentation/video_player_screen.dart';
import 'package:porta/features/video/presentation/video_workspace.dart';
import 'package:porta/features/video/video_services.dart';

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
  testWidgets('Videos opens on Library, and Back from Explore returns there', (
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

    // Back at the top of Explore goes to Library, not Home.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(VideoWorkspaceScreen), findsOneWidget);
    expect(video.workspace, VideoWorkspace.player);

    // Back in Library leaves Videos; the hidden Explore does not catch it.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(VideoWorkspaceScreen), findsNothing);

    // Home always opens Videos on Library.
    video.workspace = VideoWorkspace.explore;
    await openVideos(tester);
    expect(video.workspace, VideoWorkspace.player);
    expect(find.text('All video files'), findsNothing);
    expect(find.widgetWithText(Tab, 'Collections'), findsOneWidget);
  });

  testWidgets('the floating player opens the same session and closes it', (
    tester,
  ) async {
    final sessions = <FakeVideoSession>[];
    final video = fakeVideo(sessions: sessions);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    unawaited(
      video.playback.playSelection(memorySelection('Lecture.mp4', const [])),
    );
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
    await tester.tap(find.byTooltip('Close video'));
    await tester.pumpAndSettle();
    expect(video.playback.active, isFalse);
    expect(sessions.single.disposed, isTrue);
    expect(find.text('Lecture'), findsNothing);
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

  testWidgets('speed and picture panels slide in and change the player', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.text('1.0×'));
    await tester.pumpAndSettle();
    expect(find.text('Playback speed'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '4.0×'));
    await tester.pumpAndSettle();
    expect(video.playback.rate, 4);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Playback speed'), findsNothing);

    await tester.tap(find.byTooltip('Picture size'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remember picture size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remember picture size'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '2.35:1'));
    await tester.pumpAndSettle();
    expect(video.store.settings.rememberPicture, isTrue);
    expect(video.store.settings.pictureAspect, 2.35);

    // System Back closes the panel before it leaves the player.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Remember picture size'), findsNothing);
    expect(find.byType(VideoPlayerScreen), findsOneWidget);
    await closePlayer(tester);
  });

  testWidgets('More panel and quick actions toggle night mode and mute', (
    tester,
  ) async {
    final video = await openPlayer(tester);
    await video.playback.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Mute'));
    await tester.pumpAndSettle();
    expect(video.playback.muted, isTrue);
    expect(find.byTooltip('Unmute'), findsOneWidget);

    await tester.tap(find.byTooltip('More quick actions'));
    await tester.pumpAndSettle();
    expect(find.text('Night mode'), findsOneWidget);
    await tester.tap(find.byTooltip('Fewer quick actions'));
    await tester.pumpAndSettle();
    expect(find.text('Night mode'), findsNothing);

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Night mode'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Night mode')),
      isSemantics(isToggled: true),
    );
    await tester.scrollUntilVisible(
      find.text('One'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(PlayerPanel),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    expect(video.playback.queue.repeat.name, 'one');
    await closePlayer(tester);
  });
}
