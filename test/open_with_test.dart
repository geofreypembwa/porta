import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/files/launch_file.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';
import 'support/test_file_access.dart';

Future<void> step(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 350));
  }
}

void main() {
  testWidgets('a file sent while one is open opens on top of it', (
    tester,
  ) async {
    final waiting = ['first.txt', 'second.txt'];
    await tester.pumpWidget(
      PortaApp(
        takeExternalFile: () async => waiting.isEmpty
            ? null
            : memorySelection(waiting.removeAt(0), 'Words'.codeUnits),
      ),
    );
    await step(tester);
    expect(find.text('first.txt'), findsOneWidget);

    // What a second "Open with" does: the app is told there is a file.
    launchFiles.add(['pubspec.yaml']);
    await step(tester);
    expect(find.text('second.txt'), findsOneWidget);

    // Back returns to the first, and again to PORTA's own screen.
    await tester.binding.handlePopRoute();
    await step(tester);
    expect(find.text('first.txt'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await step(tester);
    expect(find.byType(DocumentScreen), findsNothing);
    await tester.runAsync(launchFiles.take);
  }, skip: !Platform.isLinux);

  testWidgets('a video left underneath stops playing', (tester) async {
    final video = VideoServices.inMemory(createSession: FakeVideoSession.new);
    final waiting = [
      memorySelection('clip.mp4', [
        0,
        0,
        0,
        24,
        ...'ftypisom'.codeUnits,
        ...List<int>.filled(12, 0),
      ]),
      memorySelection('notes.txt', 'Words'.codeUnits),
    ];
    await tester.pumpWidget(
      PortaApp(
        video: video,
        takeExternalFile: () async =>
            waiting.isEmpty ? null : waiting.removeAt(0),
      ),
    );
    await step(tester);
    expect(video.playback.playing, isTrue);

    launchFiles.add(['pubspec.yaml']);
    await step(tester);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(video.playback.playing, isFalse);
    await tester.runAsync(launchFiles.take);
    await tester.pumpWidget(const SizedBox());
    video.dispose();
    await step(tester);
  }, skip: !Platform.isLinux);

  // Kotlin has no tests here; these hold what was built for Android.
  test('Android keeps one PORTA window and tells it about each file', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('android:launchMode="singleTask"'));
    final activity = File(
      'android/app/src/main/kotlin/com/brisk/porta/MainActivity.kt',
    ).readAsStringSync();
    expect(
      'invokeMethod("sharedFileAvailable"'.allMatches(activity),
      hasLength(2),
      reason: 'for a running window and for a new one',
    );
  });
}
