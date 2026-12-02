import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/media/media_format.dart';

void main() {
  test('playbackTime formats minutes and hours', () {
    expect(playbackTime(Duration.zero), '0:00');
    expect(playbackTime(const Duration(seconds: 7)), '0:07');
    expect(playbackTime(const Duration(minutes: 3, seconds: 42)), '3:42');
    expect(
      playbackTime(const Duration(hours: 2, minutes: 5, seconds: 9)),
      '2:05:09',
    );
  });
}
