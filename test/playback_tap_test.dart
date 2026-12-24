import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/playback_tap.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/media/android_media_session.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/video/presentation/video_player_screen.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_audio.dart';
import 'support/fake_video.dart';
import 'support/test_file_access.dart';

SelectedFile _file(Uri reference, String name) => SelectedFile(
  details: FileDetails(name: name),
  access: TestFileAccess(Uint8List(0)),
  reference: reference,
);

AudioTrack _track(String name, {String scheme = 'file'}) => AudioTrack(
  reference: Uri(scheme: scheme, path: '/music/$name'),
  details: FileDetails(name: name),
);

class _Rig {
  _Rig() {
    final store = AudioStore();
    final controller = AudioController(
      store: store,
      open: (track) async => _file(track.reference, track.details.name),
      createPlayer: FakePlayer.new,
      coordinator: coordinator,
    );
    video = VideoServices.inMemory(
      coordinator: coordinator,
      createSession: FakeVideoSession.new,
    );
    session = PortaMediaSession(
      controller,
      video: video.playback,
      coordinator: coordinator,
      notificationClicks: clicks.stream,
    );
    audio = AudioServices(
      store: store,
      controller: controller,
      mediaSession: session,
    );
    opener = PlaybackTapOpener(audio, video);
    addTearDown(() {
      opener.dispose();
      session.detach();
      controller.dispose();
      video.dispose();
      store.dispose();
      unawaited(clicks.close());
    });
  }

  final coordinator = MediaCoordinator();
  final clicks = StreamController<bool>.broadcast();
  late final AudioServices audio;
  late final VideoServices video;
  late final PortaMediaSession session;
  late final PlaybackTapOpener opener;

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: VideoScope(
          services: video,
          child: MaterialApp(
            navigatorObservers: [opener],
            home: const Scaffold(body: Text('Home')),
          ),
        ),
      ),
    );
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push<void>(
            MaterialPageRoute(
              builder: (_) => const Scaffold(body: Text('A PDF')),
            ),
          ),
    );
    await settle(tester);
  }

  Future<void> play(WidgetTester tester, AudioTrack track) async {
    unawaited(audio.controller.playTracks([track]));
    await settle(tester);
    expect(audio.controller.playing, isTrue);
  }

  Future<void> tap(WidgetTester tester, {bool tapped = true}) async {
    clicks.add(tapped);
    await settle(tester);
  }

  static Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

void main() {
  final player = find.byType(NowPlayingScreen, skipOffstage: false);
  final videoPlayer = find.byType(VideoPlayerScreen, skipOffstage: false);

  void phone(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('a tap opens Now Playing over the document, Back returns to it', (
    tester,
  ) async {
    phone(tester);
    final rig = _Rig();
    await rig.pump(tester);
    await rig.play(tester, _track('a.mp3'));
    await _Rig.settle(tester);
    expect(player, findsNothing);

    // Coming back to PORTA any other way leaves the document in front.
    await rig.tap(tester, tapped: false);
    expect(player, findsNothing);

    await rig.tap(tester);
    expect(player, findsOneWidget);
    expect(find.text('A PDF'), findsNothing);

    await rig.tap(tester);
    expect(player, findsOneWidget, reason: 'not stacked twice');

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await _Rig.settle(tester);
    expect(player, findsNothing);
    expect(find.text('A PDF'), findsOneWidget);

    await rig.tap(tester);
    expect(player, findsOneWidget, reason: 'opens again after Back');
  });

  testWidgets('a tap with a sheet open on Now Playing adds nothing', (
    tester,
  ) async {
    phone(tester);
    final rig = _Rig();
    await rig.pump(tester);
    await rig.play(tester, _track('a.mp3'));
    await rig.tap(tester);
    unawaited(
      showDialog<void>(
        context: tester.element(player),
        builder: (_) => const Text('A dialog'),
      ),
    );
    await _Rig.settle(tester);
    await rig.tap(tester);
    expect(player, findsOneWidget);
    expect(find.text('A dialog'), findsOneWidget);
  });

  testWidgets('nothing opens with nothing playing or a Haven file', (
    tester,
  ) async {
    phone(tester);
    final rig = _Rig();
    await rig.pump(tester);
    await rig.tap(tester);
    expect(player, findsNothing);

    await rig.play(tester, _track('p.mp3', scheme: SelectedFile.privateScheme));
    expect(rig.audio.controller.private, isTrue);
    await rig.tap(tester);
    expect(player, findsNothing);
    expect(find.text('A PDF'), findsOneWidget);
  });

  testWidgets('for a video the tap opens the video player, once', (
    tester,
  ) async {
    phone(tester);
    final rig = _Rig();
    await rig.pump(tester);
    final reference = Uri.file('/videos/film.mp4');
    unawaited(rig.video.playback.playSelection(_file(reference, 'film.mp4')));
    await _Rig.settle(tester);
    expect(rig.session.activeKind, MediaKind.video);
    await rig.tap(tester);
    expect(videoPlayer, findsOneWidget);
    expect(player, findsNothing);
    await rig.tap(tester);
    expect(videoPlayer, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _Rig.settle(tester);
  });
}
