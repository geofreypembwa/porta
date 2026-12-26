import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';

Future<VideoServices> _openVideos(WidgetTester tester, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final video = VideoServices.inMemory(createSession: FakeVideoSession.new);
  await tester.pumpWidget(PortaApp(pickFile: () async => null, video: video));
  await tester.ensureVisible(find.text('Videos').first);
  await tester.tap(find.text('Videos').first);
  await tester.pumpAndSettle();
  return video;
}

void main() {
  testWidgets('a wide computer window lists Videos sections at the side', (
    tester,
  ) async {
    await _openVideos(tester, const Size(1500, 900));
    expect(find.widgetWithText(ListTile, 'Playlists'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Playlists'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Playlists'));
    await tester.pumpAndSettle();
    expect(find.text('New playlist'), findsOneWidget);
  });

  testWidgets('a narrower window keeps the tabs', (tester) async {
    await _openVideos(tester, const Size(800, 900));
    expect(find.widgetWithText(Tab, 'Playlists'), findsOneWidget);
  });

  test('the equalizer is kept and its values are bounded', () async {
    final store = VideoStore();
    expect(store.settings.soundEffects.changesSound, isFalse);
    await store.updateSettings({
      'soundPreset': 'Custom',
      'soundGains': [99, -3],
      'soundNight': true,
    });
    expect(store.settings.soundGains.take(3), [12.0, -3.0, 0.0]);
    expect(store.settings.soundEffects.changesSound, isTrue);
    expect(
      VideoSettings.decode({'soundPreset': 'Nonsense'}).soundPreset,
      'Flat',
    );
  });

  testWidgets('dropped videos play, and other files are not taken', (
    tester,
  ) async {
    final video = await _openVideos(tester, const Size(1500, 900));
    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    expect(target.enable, isTrue);
    void drop(List<String> paths) => target.onDragDone!(
      DropDoneDetails(
        files: [for (final path in paths) DropItemFile(path)],
        localPosition: Offset.zero,
        globalPosition: Offset.zero,
      ),
    );

    drop(['/x/notes.txt']);
    await tester.pump();
    expect(find.text('Drop video files to play them.'), findsOneWidget);
    expect(video.playback.queue.entries, isEmpty);

    drop(['/x/a.mp4', '/x/notes.txt', '/x/b.mkv']);
    await tester.pump();
    expect(video.playback.queue.entries.map((e) => e.track.filename), [
      'a.mp4',
      'b.mkv',
    ]);
    // With the player in front, this page takes no drops.
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester
          .widget<DropTarget>(find.byType(DropTarget, skipOffstage: false))
          .enable,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
