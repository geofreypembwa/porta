import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/office/office_package.dart';

import 'support/test_file_access.dart';

void main() {
  test('compound container under an OOXML extension is distinguished from a broken ZIP', () async {
    final route = await routeFile(
      memorySelection('protected.xlsx', [
        0xd0,
        0xcf,
        0x11,
        0xe0,
        0xa1,
        0xb1,
        0x1a,
        0xe1,
        0,
        0,
      ]),
    );
    expect(
      route,
      isA<OfficeProblemRoute>().having(
        (item) => item.issue,
        'issue',
        OfficeIssue.encrypted,
      ),
    );
    final corrupt = await routeFile(
      memorySelection('broken.docx', [0x50, 0x4b, 3, 4]),
    );
    expect(
      corrupt,
      isA<OfficeProblemRoute>().having(
        (item) => item.issue,
        'issue',
        OfficeIssue.corrupt,
      ),
    );
    // Workbooks go to PORTA's spreadsheet reader, which reports the damage.
    expect(
      await routeFile(memorySelection('broken.xlsx', [0x50, 0x4b, 3, 4])),
      isA<SpreadsheetRoute>(),
    );
  });
}
