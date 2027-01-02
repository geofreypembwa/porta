import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_operations.dart';

void main() {
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta-ops-test');
  });
  tearDown(() => folder.delete(recursive: true));

  File make(String name, [String text = 'hello']) =>
      File('${folder.path}${Platform.pathSeparator}$name')
        ..writeAsStringSync(text);

  Matcher fails(FileOperationFailure failure) => throwsA(
    isA<FileOperationException>().having((e) => e.failure, 'failure', failure),
  );

  test('only plain file references can be changed', () {
    expect(FileOperations.canModify(Uri.file('/a/b.txt')), isTrue);
    expect(FileOperations.canModify(Uri.parse('content://x/y')), isFalse);
    expect(
      FileOperations.delete(Uri.parse('content://x/y')),
      fails(FileOperationFailure.unsupported),
    );
  });

  test('validates names', () {
    for (final bad in [
      '',
      '  ',
      '.',
      '..',
      'a/b',
      r'a\b',
      'a:b',
      'a*b',
      'x' * 256,
    ]) {
      expect(
        FileOperations.checkName(bad),
        FileOperationFailure.invalidName,
        reason: bad,
      );
    }
    expect(FileOperations.checkName('Holiday photo (1).jpg'), isNull);
  });

  test('refuses the names Windows cannot keep, on Windows only', () {
    for (final bad in ['CON', 'nul.txt', 'Com1.tar.gz', 'LPT9 .jpg', 'a.']) {
      expect(
        FileOperations.checkName(bad, windows: true),
        FileOperationFailure.reservedName,
        reason: bad,
      );
      expect(FileOperations.checkName(bad, windows: false), isNull);
    }
    for (final good in ['console.txt', 'Conan.mp4', 'com10', '.nomedia']) {
      expect(
        FileOperations.checkName(good, windows: true),
        isNull,
        reason: good,
      );
    }
  });

  test('a rename that only changes capital letters works', () async {
    final original = make('photo.txt');
    // On Windows and memory cards both names are one file already. A second
    // name for the same file stands for that here.
    if (!Platform.isWindows) {
      await Process.run('ln', [original.path, '${folder.path}/Photo.txt']);
    }

    final renamed = await FileOperations.rename(original.uri, 'Photo.txt');

    expect(renamed.pathSegments.last, 'Photo.txt');
    expect(File.fromUri(renamed).readAsStringSync(), 'hello');
  });

  test('renames in place and never overwrites', () async {
    final original = make('a.txt');
    make('taken.txt', 'other');
    final renamed = await FileOperations.rename(original.uri, 'b.txt');
    expect(File.fromUri(renamed).readAsStringSync(), 'hello');
    expect(original.existsSync(), isFalse);
    await expectLater(
      FileOperations.rename(renamed, 'taken.txt'),
      fails(FileOperationFailure.exists),
    );
    expect(
      File('${folder.path}${Platform.pathSeparator}taken.txt')
          .readAsStringSync(),
      'other',
    );
    await expectLater(
      FileOperations.rename(renamed, 'bad/name'),
      fails(FileOperationFailure.invalidName),
    );
    await expectLater(
      FileOperations.rename(Uri.file('${folder.path}/missing.txt'), 'x.txt'),
      fails(FileOperationFailure.missing),
    );
  });

  test('copies under a free name and keeps the original', () async {
    final original = make('song.mp3', 'data');
    final target = await Directory('${folder.path}${Platform.pathSeparator}out')
        .create();
    final first = await FileOperations.copy(original.uri, target.path);
    final second = await FileOperations.copy(original.uri, target.path);
    final third = await FileOperations.copy(original.uri, target.path);
    expect(File.fromUri(first).uri.pathSegments.last, 'song.mp3');
    expect(File.fromUri(second).uri.pathSegments.last, 'song (copy).mp3');
    expect(File.fromUri(third).uri.pathSegments.last, 'song (copy 2).mp3');
    expect(original.existsSync(), isTrue);
    expect(File.fromUri(second).readAsStringSync(), 'data');
  });

  test('simultaneous copies reserve different names', () async {
    final original = make('same.txt');
    final copies = await Future.wait([
      for (var i = 0; i < 5; i++)
        FileOperations.copy(original.uri, folder.path),
    ]);
    expect(copies.toSet(), hasLength(5));
    expect(copies, isNot(contains(original.uri)));
    for (final copy in copies) {
      expect(File.fromUri(copy).readAsStringSync(), 'hello');
    }
  });

  test('moves, refuses to replace, and deletes', () async {
    final original = make('doc.txt', 'body');
    final target = await Directory(
      '${folder.path}${Platform.pathSeparator}moved',
    ).create();
    final moved = await FileOperations.move(original.uri, target.path);
    expect(original.existsSync(), isFalse);
    expect(File.fromUri(moved).readAsStringSync(), 'body');

    final again = make('doc.txt', 'new');
    await expectLater(
      FileOperations.move(again.uri, target.path),
      fails(FileOperationFailure.exists),
    );
    expect(again.existsSync(), isTrue);

    await FileOperations.delete(moved);
    expect(File.fromUri(moved).existsSync(), isFalse);
    await expectLater(
      FileOperations.delete(moved),
      fails(FileOperationFailure.missing),
    );
  });
}
