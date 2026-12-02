import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_details.dart';

void main() {
  test('uses the last extension and compares it case-insensitively', () {
    const file = FileDetails(name: 'slides.final.PPTX');
    expect(file.extension, 'pptx');
    expect(file.category, FileCategory.office);
  });

  test('handles hidden, extensionless, and unknown names', () {
    for (final name in ['README', '.profile', 'untitled.']) {
      expect(FileDetails(name: name).extension, isNull);
    }
    expect(const FileDetails(name: 'data.unknown').category, isNull);
    expect(const FileDetails(name: 'index.HTML').category, FileCategory.web);
  });

  test('formats bytes and IEC units and preserves unknown size', () {
    String size(int? length) =>
        FileDetails(name: 'test', byteLength: length).sizeLabel;
    expect(size(null), 'Unavailable');
    expect(size(0), '0 bytes');
    expect(size(1), '1 byte');
    expect(size(1024), '1.0 KiB');
    expect(size(1536), '1.5 KiB');
    expect(size(1048576), '1.0 MiB');
  });
}
