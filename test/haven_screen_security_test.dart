import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // Kotlin has no tests here; this holds what was built for Android 14.
  test('a secured Haven screen is kept from other accessibility services', () {
    final keys = File(
      'android/app/src/main/kotlin/com/brisk/porta/HavenKeys.kt',
    ).readAsStringSync();
    expect(keys, contains('View.ACCESSIBILITY_DATA_SENSITIVE_YES'));
  });
}
