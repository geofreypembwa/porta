import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/playback/video_playback.dart';
import 'package:porta/features/video/presentation/video_player_screen.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';
import 'support/test_file_access.dart';

void main() {
  testWidgets('Cast screen asks Android for its own casting panel', (
    tester,
  ) async {
    const channel = MethodChannel('porta/video-cast-test');
    final calls = <String>[];
    var hasPanel = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return call.method == 'castSettings' ? hasPanel : null;
    });
    final store = VideoStore();
    final platform = VideoPlatform(channel: channel, android: true);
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
        createSession: FakeVideoSession.new,
      ),
    );
    await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
    await tester.runAsync(
      () => video.playback.playItems([
        VideoItem(
          reference: Uri.file('/videos/one.mp4'),
          details: const FileDetails(name: 'one.mp4'),
        ),
      ]),
    );
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.push(videoPlayerRoute());
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await settle();

    await tester.tap(find.byTooltip('More options'));
    await settle();
    await tester.tap(find.text('Cast screen'));
    await settle();
    expect(calls, contains('castSettings'));
    expect(find.textContaining('no screen casting settings'), findsNothing);

    // A phone without the panel says so instead of doing nothing.
    hasPanel = false;
    await tester.tap(find.text('Cast screen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('no screen casting settings'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    video.dispose();
    await tester.pump(const Duration(seconds: 10));
  }, skip: !Platform.isLinux);

  // Kotlin has no tests here; this holds what was built for Android.
  test('Android opens its own casting panel and says when there is none', () {
    final source = File(
      'android/app/src/main/kotlin/com/brisk/porta/VideoSupport.kt',
    ).readAsStringSync();
    expect(source, contains('Settings.ACTION_CAST_SETTINGS'));
    expect(source, contains('ActivityNotFoundException'));
  });
}
