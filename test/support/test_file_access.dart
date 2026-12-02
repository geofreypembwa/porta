import 'dart:typed_data';

import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';

SelectedFile memorySelection(String name, List<int> bytes, {int? byteLength}) {
  return SelectedFile(
    details: FileDetails(name: name, byteLength: byteLength),
    access: TestFileAccess(Uint8List.fromList(bytes)),
  );
}

class TestFileAccess implements FileAccess {
  const TestFileAccess(this.bytes);
  final Uint8List bytes;

  @override
  Future<Uint8List> readPrefix(int length) async =>
      Uint8List.sublistView(bytes, 0, length.clamp(0, bytes.length));

  @override
  Future<Uint8List> readAll({required int maxBytes}) async {
    if (bytes.length > maxBytes) {
      throw const FileReadException(FileReadFailure.tooLarge);
    }
    return bytes;
  }
}
