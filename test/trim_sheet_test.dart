import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/trim_sheet.dart';
import 'package:porta/features/video/video_services.dart';

/// Stands in for a video with a key frame at 0:00 only.
class _OneKeyFrame extends VideoPlatform {
  _OneKeyFrame() : super(android: false);

  @override
  Future<Duration?> cutStart(Uri reference, Duration start) async =>
      Duration.zero;

  @override
  Future<Uint8List?> previewFrame(
    Uri reference,
    Duration at, {
    int width = 240,
  }) async => null;

  @override
  Future<void> releasePreview() async {}
}

void main() {
  testWidgets('says where the new video will really start', (tester) async {
    final video = VideoServices.inMemory(platform: _OneKeyFrame());
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showTrimSheet(
                  context,
                  VideoItem(
                    reference: Uri.file('/v/a.mp4'),
                    details: FileDetails(name: 'a.mp4'),
                    info: const VideoInfo(duration: Duration(seconds: 20)),
                  ),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.textContaining('will start at'), findsNothing);
    final slider = tester.getRect(find.byType(RangeSlider));
    await tester.dragFrom(
      Offset(slider.left + 24, slider.center.dy),
      Offset(slider.width / 2, 0),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('will start at 0:00'), findsOneWidget);
  });
}
