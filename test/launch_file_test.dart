import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/launch_file.dart';

void main() {
  late Directory folder;
  late File file;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta-launch');
    file = File('${folder.path}/my notes.txt')..writeAsStringSync('hello');
  });
  tearDown(() => folder.delete(recursive: true));

  test('a path is handed over once, with its name and size', () async {
    final files = LaunchFiles()..add([file.path]);
    final selected = (await files.take())!;
    expect(selected.details.name, 'my notes.txt');
    expect(selected.details.byteLength, 5);
    expect(selected.reference, file.absolute.uri);
    expect(await files.take(), isNull);
  });

  test('a file address works as a path does', () async {
    final files = LaunchFiles()..add([file.absolute.uri.toString()]);
    expect((await files.take())!.details.name, 'my notes.txt');
  });

  test('what is not a file there is passed over', () async {
    for (final arguments in [
      <String>[],
      [folder.path],
      ['${folder.path}/gone.txt'],
      ['', 'file://%'],
    ]) {
      final files = LaunchFiles()..add(arguments);
      expect(await files.take(), isNull, reason: '$arguments');
    }
    final files = LaunchFiles()..add(['--flag', file.path]);
    expect((await files.take())!.details.name, 'my notes.txt');
  });

  testWidgets('a later launch hands its file to the running copy', (
    tester,
  ) async {
    final files = LaunchFiles();
    var told = 0;
    files.listen(() => told++);
    addTearDown(() => files.listen(null));
    await tester.runAsync(() async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        LaunchFiles.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('open', [file.path]),
        ),
        null,
      );
      expect((await files.take())!.details.name, 'my notes.txt');
    });
    expect(told, 1);
  });
}
