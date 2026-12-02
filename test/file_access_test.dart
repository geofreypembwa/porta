import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_access.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('porta_access_test_');
    file = File('${directory.path}/original');
  });

  tearDown(() async => directory.delete(recursive: true));

  test('reads only the requested prefix and preserves the original', () async {
    await file.writeAsBytes([1, 2, 3, 4]);
    final access = LocalFileAccess(file.path);
    expect(await access.readPrefix(2), [1, 2]);
    expect(await access.readAll(maxBytes: 4), [1, 2, 3, 4]);
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
  });

  test('caps reads and closes the handle on success and failure', () async {
    await file.writeAsBytes([1, 2, 3, 4]);
    final access = LocalFileAccess(file.path);
    await expectLater(
      access.readAll(maxBytes: 3),
      throwsA(
        isA<FileReadException>().having(
          (error) => error.failure,
          'failure',
          FileReadFailure.tooLarge,
        ),
      ),
    );
    expect(await access.readAll(maxBytes: 4), hasLength(4));
    await file.delete();
    await expectLater(
      access.readPrefix(1),
      throwsA(
        isA<FileReadException>().having(
          (error) => error.failure,
          'failure',
          FileReadFailure.inaccessible,
        ),
      ),
    );
  });

  test('short-circuits desktop pipe and directory selections', () async {
    final invalid = <String>[directory.path];
    if (Platform.isLinux) {
      final pipe = '${directory.path}/pipe';
      final result = await Process.run('mkfifo', [pipe]);
      expect(result.exitCode, 0);
      invalid.add(pipe);
    }
    for (final path in invalid) {
      final access = LocalFileAccess(path);
      final inaccessible = isA<FileReadException>().having(
        (error) => error.failure,
        'failure',
        FileReadFailure.inaccessible,
      );
      await expectLater(access.readPrefix(8), throwsA(inaccessible));
      await expectLater(access.readAll(maxBytes: 8), throwsA(inaccessible));
      await expectLater(access.openDocumentPath(), throwsA(inaccessible));
      await expectLater(access.openMedia(), throwsA(inaccessible));
    }
  });

  test('bounded reads return unchanged multi-megabyte input', () async {
    const length = 2 * 1024 * 1024 + 17;
    final original = Uint8List(length);
    original.first = 0x31;
    original.last = 0x32;
    await file.writeAsBytes(original);
    final access = LocalFileAccess(file.path);
    final result = await access.readAll(maxBytes: length);
    expect(result, original);
    expect(await file.readAsBytes(), original);
    await expectLater(
      access.readAll(maxBytes: length - 1),
      throwsA(isA<FileReadException>()),
    );
  });

  test('allows the router to distinguish an empty readable file', () async {
    await file.create();
    final access = LocalFileAccess(file.path);
    expect(await access.readPrefix(8), isEmpty);
    expect(await access.readAll(maxBytes: 8), isEmpty);
  });
}
