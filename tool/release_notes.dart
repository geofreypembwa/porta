/// Prints the CHANGELOG section for one version, for the release workflow.
///
/// `dart run tool/release_notes.dart 0.0.3`
library;

import 'dart:io';

/// The lines under `## [version]` up to the next `## [` heading, trimmed.
/// Empty when [changelog] has no section for [version].
String releaseNotes(String changelog, String version) {
  final lines = changelog.replaceAll('\r\n', '\n').split('\n');
  final start = lines.indexWhere((line) => line.startsWith('## [$version]'));
  if (start < 0) return '';
  final body = <String>[];
  for (var i = start + 1; i < lines.length; i++) {
    if (lines[i].startsWith('## [')) break;
    body.add(lines[i]);
  }
  final trimmed = body.join('\n').trim();
  return trimmed.isEmpty ? '' : '$trimmed\n';
}

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: release_notes.dart <version>');
    exit(64);
  }
  final notes = releaseNotes(
    File('CHANGELOG.md').readAsStringSync(),
    args.single,
  );
  if (notes.isEmpty) {
    stderr.writeln('CHANGELOG.md has no section for ${args.single}.');
    exit(1);
  }
  stdout.write(notes);
}
