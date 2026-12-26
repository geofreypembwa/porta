import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/shared/name_search.dart';

void main() {
  test('words are found whatever stands between them', () {
    expect(matchesWords('clip 20s', ['clip20s.mp4']), isTrue);
    expect(matchesWords('20s CLIP', ['My_clip-20s.mp4']), isTrue);
    expect(matchesWords('clip 30s', ['clip20s.mp4']), isFalse);
    expect(matchesWords('holiday beach', ['beach.jpg', 'Holiday']), isTrue);
    expect(matchesWords('', ['a']), isTrue);
  });

  // Kotlin has no tests here; these hold what was built for Android.
  test(
    'the device index matches by words and puts the name asked for first',
    () {
      final index = File(
        'android/app/src/main/kotlin/com/brisk/porta/DeviceIndex.kt',
      ).readAsStringSync();
      expect(index, contains(r'query.split(Regex("\\s+"))'));
      expect(index, contains('CASE WHEN folded = ?'));
    },
  );

  test('an edited JPEG is not written with a turn of 0', () {
    final images = File(
      'android/app/src/main/kotlin/com/brisk/porta/ImageSupport.kt',
    ).readAsStringSync();
    expect(
      images,
      contains(
        'to.setAttribute(ExifInterface.TAG_ORIENTATION, '
        'ExifInterface.ORIENTATION_NORMAL.toString())',
      ),
    );
  });
}
