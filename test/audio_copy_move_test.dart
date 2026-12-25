import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/presentation/track_file_actions.dart';
import 'package:porta/features/files/file_actions.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_operations.dart';

import 'audio_controller_test.dart' show Harness;

void main() {
  late Directory root;
  late Directory from;
  late Directory to;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('porta-move-');
    from = await Directory('${root.path}/Music').create();
    to = await Directory('${root.path}/Gospel').create();
  });
  tearDown(() => root.delete(recursive: true));

  Future<AudioTrack> makeTrack(String name, [List<int>? bytes]) async {
    final file = File('${from.path}/$name');
    await file.writeAsBytes(bytes ?? Uint8List.fromList([1, 2, 3, 4]));
    return AudioTrack(
      reference: file.uri,
      details: FileDetails(name: name, byteLength: 4),
      folder: from.path,
    );
  }

  AudioServices services(Harness h) =>
      AudioServices(store: h.store, controller: h.controller);

  Future<Uri> moveSong(Harness h, AudioTrack track) async {
    final (moved, _) = await moveFileTo(
      track.libraryFile,
      to.path,
      trackActionHost(services(h)),
    );
    return moved.reference;
  }

  test('copying keeps the original and never overwrites', () async {
    final track = await makeTrack('a.mp3');
    await File('${to.path}/a.mp3').writeAsBytes([9, 9]);
    final copy = await FileOperations.copy(track.reference, to.path);
    expect(File.fromUri(track.reference).existsSync(), isTrue);
    expect(File('${to.path}/a.mp3').readAsBytesSync(), [9, 9]);
    expect(copy.toFilePath(), isNot('${to.path}/a.mp3'));
    expect(File.fromUri(copy).readAsBytesSync(), [1, 2, 3, 4]);
  });

  test(
    'moving takes the file and carries playlists and favorites along',
    () async {
      final h = Harness();
      final track = await makeTrack('a.mp3');
      final id = await h.store.createPlaylist(
        'Road trip',
        files: [track.libraryFile],
      );
      final moved = await moveSong(h, track);
      expect(File.fromUri(track.reference).existsSync(), isFalse);
      expect(File('${to.path}/a.mp3').readAsBytesSync(), [1, 2, 3, 4]);
      expect(moved, File('${to.path}/a.mp3').uri);
      expect(h.store.playlist(id)!.entries.single.reference, moved);
    },
  );

  test('moving onto an existing file fails and changes nothing', () async {
    final h = Harness();
    final track = await makeTrack('a.mp3');
    await File('${to.path}/a.mp3').writeAsBytes([9, 9]);
    await expectLater(
      moveSong(h, track),
      throwsA(
        isA<FileOperationException>().having(
          (e) => e.failure,
          'failure',
          FileOperationFailure.exists,
        ),
      ),
    );
    expect(File.fromUri(track.reference).readAsBytesSync(), [1, 2, 3, 4]);
    expect(File('${to.path}/a.mp3').readAsBytesSync(), [9, 9]);
  });

  test('destination folders are those of the files, sorted', () {
    AudioTrack at(String folder) => AudioTrack(
      reference: Uri.file('$folder/x.mp3'),
      details: const FileDetails(name: 'x.mp3', byteLength: 1),
      folder: folder,
    );
    final tracks = [
      at('/m/Zulu'),
      at('/m/alpha'),
      at('/m/alpha'),
      at('/m/Mine'),
      AudioTrack(
        reference: Uri.parse('content://x/1'),
        details: const FileDetails(name: 'y.mp3', byteLength: 1),
        folder: '/m/Cloud',
      ),
    ];
    expect(foldersOf([for (final track in tracks) track.libraryFile]), [
      '/m/alpha',
      '/m/Mine',
      '/m/Zulu',
    ]);
  });

  testWidgets(
    'with no other folder known, Move to offers only the system chooser',
    (tester) async {
      final h = Harness();
      final track = AudioTrack(
        reference: Uri.file('/music/a.mp3'),
        details: const FileDetails(name: 'a.mp3', byteLength: 1),
        folder: '/music',
      );
      final audio = AudioServices(store: h.store, controller: h.controller);
      addTearDown(() {
        h.controller.dispose();
        h.store.dispose();
      });
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          builder: (c, child) => AudioScope(services: audio, child: child!),
          home: Scaffold(
            body: Builder(
              builder: (c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      // Without a loaded library the song's own folder is the only one known.
      unawaited(
        transferFiles(
          context,
          [track.libraryFile],
          trackActionHost(audio),
          move: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Move to'), findsOneWidget);
      expect(find.text('Another folder…'), findsOneWidget);
      expect(find.byIcon(Icons.folder_outlined), findsNothing);
    },
  );
}
