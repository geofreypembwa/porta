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
import 'package:porta/features/audio/presentation/mini_player.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/presentation/video_mini_player.dart';
import 'package:porta/features/video/presentation/video_player_screen.dart';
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

  testWidgets('stacked video and audio mini-players leave no dock gap between them', (
    tester,
  ) async {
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
  });

  test('VideoPlatform supports thumbnails on desktop when not iOS', () {
    final desktop = VideoPlatform(android: false);
    addTearDown(desktop.dispose);
    expect(desktop.thumbnailsSupported, !Platform.isIOS);
  });
}
