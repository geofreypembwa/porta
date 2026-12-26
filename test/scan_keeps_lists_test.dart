import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/documents/data/document_library.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/busy_line.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/scan-keeps-lists');
  late Directory root;
  late List<String> reached;
  var partial = false;

  setUp(() {
    root = Directory.systemTemp.createTempSync('porta-scan');
    reached = [];
    partial = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'deviceIndexPage') return null;
          if ((call.arguments as Map)['kind'] == 'videos') {
            return {'items': <Object>[], 'partial': partial};
          }
          return {
            'items': [
              for (final path in reached)
                {
                  'uri': '${Uri.file(path)}',
                  'name': path.split('/').last,
                  'bytes': 1,
                  'parent': root.path,
                  'modified': 1,
                },
            ],
            'partial': partial,
          };
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    root.deleteSync(recursive: true);
  });

  DeviceLibrary device() {
    final device = DeviceLibrary(android: true, channel: channel)
      ..access = DeviceAccess.granted;
    addTearDown(device.dispose);
    return device;
  }

  /// Three files listed; then a scan that has reached the first only, after
  /// the last was deleted; then the finished scan.
  Future<void> scan(String type, Future<Set<String>> Function() listed) async {
    final paths = [
      for (final name in ['a', 'b', 'c'])
        (File('${root.path}/$name.$type')..createSync()).path,
    ];
    reached = paths;
    expect(await listed(), {'a.$type', 'b.$type', 'c.$type'});
    File(paths[2]).deleteSync();
    reached = [paths[0]];
    partial = true;
    expect(await listed(), {'a.$type', 'b.$type'});
    partial = false;
    expect(await listed(), {'a.$type'});
  }

  test('a scan in progress does not empty Audio', () async {
    final library = AudioLibrary(
      store: AudioStore(),
      library: LocalLibrary(),
      device: device(),
      source: AudioLibrarySource.deviceIndex,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
    );
    addTearDown(library.dispose);
    await scan('mp3', () async {
      await library.reload();
      return {for (final track in library.tracks) track.filename};
    });
  });

  test('a scan in progress does not empty Documents', () async {
    final library = DocumentLibrary(
      store: DocumentStore(),
      library: LocalLibrary(),
      device: device(),
    );
    addTearDown(library.dispose);
    await scan('pdf', () async {
      await library.reload();
      return {for (final item in library.items) item.name};
    });
  });

  testWidgets('the busy line takes the same room busy or not', (tester) async {
    for (final busy in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              BusyLine(busy: busy),
              const Text('first row'),
            ],
          ),
        ),
      );
      expect(tester.getTopLeft(find.text('first row')).dy, 2);
    }
  });
}
