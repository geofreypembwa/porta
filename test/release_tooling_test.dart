import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/release_notes.dart';

void main() {
  test('release notes come from the CHANGELOG section for the version', () {
    const changelog = '''
# Changelog

## [0.0.3] — 2026-12-28

### Updates
- A small line.

## [0.0.2] — 2026-12-27
- Older.
''';
    expect(releaseNotes(changelog, '0.0.3'), '### Updates\n- A small line.\n');
    expect(releaseNotes(changelog, '0.0.2'), '- Older.\n');
    expect(releaseNotes(changelog, '9.9.9'), isEmpty);
    expect(releaseNotes(changelog, '0.0'), isEmpty);
    expect(releaseNotes(changelog, '0.0.3\n'), isEmpty);
  });

  test('the release workflow reads notes from the CHANGELOG', () {
    final workflow = File('.github/workflows/release.yml').readAsStringSync();
    expect(workflow, contains('tool/release_notes.dart'));
    expect(workflow, contains('--notes-file release-notes.md'));
    expect(workflow, isNot(contains('--generate-notes')));
    expect(workflow, contains('CHANGELOG.md has no section'));
  });

  test('the release helper exists and documents its use', () {
    final script = File('tool/release.sh');
    expect(script.existsSync(), isTrue);
    final contents = script.readAsStringSync();
    expect(contents, contains('tool/release.sh <version>'));
    expect(contents, contains('git commit -S'));
    expect(contents, contains('git tag -s'));
    expect(contents, contains('git verify-tag'));
  });
}
