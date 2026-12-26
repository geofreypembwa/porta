import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/video_services.dart';

Future<VideoServices> _openVideos(WidgetTester tester, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final video = VideoServices.inMemory();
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
}
