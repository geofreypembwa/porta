import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_route_message.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/office/office_package.dart';

void main() {
  const file = FileDetails(name: 'sample.bin');
  test('router feedback distinguishes unsupported, empty, invalid and inaccessible files', () {
    const expected = {
      FileIssue.unsupported: 'Unsupported file type',
      FileIssue.empty: 'This file is empty',
      FileIssue.invalidImage: 'supported image signature',
      FileIssue.invalidMedia: 'supported media signature',
      FileIssue.invalidPdf: 'recognizable PDF header',
      FileIssue.inaccessible: 'could not be read',
    };
    for (final issue in FileIssue.values) {
      expect(
        fileRouteMessage(file, MetadataRoute(issue)),
        contains(expected[issue]!),
      );
    }
    expect(
      fileRouteMessage(file, const OfficeProblemRoute(OfficeIssue.corrupt)),
      contains('not a readable'),
    );
    expect(
      fileRouteMessage(file, const OfficeProblemRoute(OfficeIssue.tooLarge)),
      contains('preview limits'),
    );
  });
}
