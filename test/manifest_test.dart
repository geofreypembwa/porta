import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The permissions a release build asks for are a promise to the people who
/// install it. Changing the list should be a decision, so it fails here first.
void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml')
      .readAsStringSync();
  final declared = RegExp(
    r'<uses-permission\s+android:name="android\.permission\.([A-Z_]+)"',
  ).allMatches(manifest).map((m) => m[1]!).toList();

  test('the release manifest asks for exactly the permissions PORTA uses', () {
    expect(declared..sort(), [
      'ACCESS_NETWORK_STATE',
      'FOREGROUND_SERVICE',
      'FOREGROUND_SERVICE_MEDIA_PLAYBACK',
      'INTERNET',
      'MANAGE_EXTERNAL_STORAGE',
      'POST_NOTIFICATIONS',
      'REQUEST_INSTALL_PACKAGES',
      'SET_WALLPAPER',
      'USE_BIOMETRIC',
      'WAKE_LOCK',
    ]);
  });

  test('the name under the launcher icon is "Porta", not all capitals', () {
    expect(manifest, contains('android:label="Porta"'));
  });

  test('All files access is in the release build, so it can be requested', () {
    // The app only offers its storage prompts when the manifest declares it;
    // without it a release build reports storage as unavailable.
    expect(declared.where((p) => p == 'MANAGE_EXTERNAL_STORAGE'), hasLength(1));
    final debug = File('android/app/src/debug/AndroidManifest.xml')
        .readAsStringSync();
    expect(
      debug,
      isNot(contains('MANAGE_EXTERNAL_STORAGE')),
      reason: 'declared once, in the main manifest',
    );
  });

  test(
    'nothing reads contacts, messages, location, camera or the microphone',
    () {
      for (final risky in [
        'READ_CONTACTS',
        'READ_SMS',
        'READ_CALL_LOG',
        'ACCESS_FINE_LOCATION',
        'CAMERA',
        'RECORD_AUDIO',
      ]) {
        expect(manifest, isNot(contains(risky)));
      }
    },
  );
}
