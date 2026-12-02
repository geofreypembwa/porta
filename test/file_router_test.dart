import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

void main() {
  const samples = {
    'sample.jpg': ImageFormat.jpeg,
    'sample.png': ImageFormat.png,
    'sample.gif': ImageFormat.gif,
    'sample.webp': ImageFormat.webp,
  };
  for (final sample in samples.entries) {
    test('routes the real ${sample.key} fixture by signature', () async {
      final route = await routeFile(
        SelectedFile(
          details: const FileDetails(
            name: 'misleading.pdf',
            mimeType: 'application/pdf',
          ),
          access: LocalFileAccess('test/fixtures/images/${sample.key}'),
        ),
      );
      expect(
        route,
        isA<ImageRoute>().having((r) => r.format, 'format', sample.value),
      );
    });
  }

  test('keeps misleading and damaged images out of the viewer', () async {
    final fake = await routeFile(
      memorySelection('cover.jpg', 'not an image'.codeUnits),
    );
    expect(
      fake,
      isA<MetadataRoute>().having(
        (r) => r.issue,
        'issue',
        FileIssue.invalidImage,
      ),
    );

    final hint = await routeFile(
      SelectedFile(
        details: const FileDetails(
          name: 'cover.bin',
          mimeType: 'IMAGE/WEBP; x=test',
        ),
        access: TestFileAccess(
          await File('test/fixtures/images/truncated.png').readAsBytes(),
        ),
      ),
    );
    expect(
      hint,
      isA<MetadataRoute>().having(
        (r) => r.issue,
        'issue',
        FileIssue.invalidImage,
      ),
    );
  });

  test('keeps unsupported, empty, and inaccessible files distinct', () async {
    final unsupported = await routeFile(memorySelection('file.bin', [1, 2, 3]));
    final empty = await routeFile(memorySelection('file.png', []));
    final inaccessible = await routeFile(
      const SelectedFile(
        details: FileDetails(name: 'missing.png'),
        access: LocalFileAccess('test/fixtures/images/does-not-exist.png'),
      ),
    );
    expect((unsupported as MetadataRoute).issue, FileIssue.unsupported);
    expect((empty as MetadataRoute).issue, FileIssue.empty);
    expect((inaccessible as MetadataRoute).issue, FileIssue.inaccessible);
  });
}
