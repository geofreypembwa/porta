import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/app/licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the licences page lists the fonts and native libraries', () async {
    registerBundledNotices();
    final text = <String, String>{};
    await for (final entry in LicenseRegistry.licenses) {
      text[entry.packages.join(', ')] = entry.paragraphs
          .map((paragraph) => paragraph.text)
          .join('\n');
    }
    for (final (name, _) in bundledNotices) {
      expect(text[name], isNotNull, reason: name);
    }
    final mpv = text['libmpv, FFmpeg and what is built into them']!;
    expect(mpv, contains('GNU LESSER GENERAL PUBLIC LICENSE'));
    expect(mpv, contains('libmpv-android-video-build/releases/tag/v1.1.7'));
    expect(mpv, contains('libmpv-win32-video-build/releases/tag/2023-09-24'));
    final angle = text['ANGLE and what comes with it (Windows)']!;
    expect(angle, contains('The ANGLE Project Authors'));
    expect(angle, contains('Jean-loup Gailly'));
    expect(angle, contains('Apache License'));
    expect(text['PDFium and what is built into it'], contains('PDFium'));
    expect(
      text['Office fonts (Liberation, Carlito, Caladea)'],
      contains('Red Hat'),
    );
  });
}
