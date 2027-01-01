import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/haven/haven_files.dart';
import 'package:porta/features/haven/haven_list.dart';
import 'package:porta/features/media/android_media_session.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_audio.dart';
import 'support/fake_video.dart';

class FakePhoneStorage implements HavenPhoneStorage {
  int? free;
  int thumbnailsForgotten = 0;
  final changed = <String>[];

  @override
  Future<String?> downloads() async => '/storage/emulated/0/Download';
  @override
  Future<int?> freeBytes() async => free;
  @override
  Future<void> forgetThumbnails() async => thumbnailsForgotten++;
  @override
  Future<void> mediaChanged(List<String> paths) async => changed.addAll(paths);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory home;
  late Directory shared;
  late FakePhoneStorage phone;
  late Bin bin;
  late HavenFiles files;

  HavenFiles build() =>
      HavenFiles(bin: bin, folder: () async => home, phone: phone);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('porta-haven');
    home = Directory('${root.path}/haven');
    shared = await Directory('${root.path}/Pictures').create();
    phone = FakePhoneStorage();
    bin = Bin();
    files = build();
  });
  tearDown(() async {
    await Process.run('chmod', ['-R', 'u+w', root.path]);
    await root.delete(recursive: true);
  });

  // More than two of the pieces a copy is made in.
  final big = Uint8List.fromList([
    for (var i = 0; i < (5 << 19); i++) i * 7 & 255,
  ]);
  Future<File> make(String name, [List<int>? bytes]) =>
      File('${shared.path}/$name').writeAsBytes(bytes ?? utf8.encode(name));
  List<String> names(Directory folder) => [
    if (folder.existsSync())
      for (final entry in folder.listSync()) entry.uri.pathSegments.last,
  ]..sort();

  /// Nothing of a failed move stays, and the original is whole.
  Future<void> expectUntouched(File file, List<int> bytes) async {
    expect(await file.readAsBytes(), bytes);
    expect(names(home), isEmpty);
    expect(files.items, isEmpty);
    expect(bin.isAway(file.uri), isFalse);
  }

  test('a file goes in under a random name and comes back the same', () async {
    final heard = <String>[];
    bin.follow(
      BinFollower(
        onLeft: (_) async => heard.add('left'),
        onRestored: (from, to) async => heard.add('back ${from == to}'),
        onForgotten: (_) async => heard.add('forgotten'),
      ),
    );
    final file = await make('trip.jpg', big);
    final modified = DateTime(2024, 5, 6, 7, 8, 9);
    await file.setLastModified(modified);
    final item = await files.moveIn(file.uri);
    expect(file.existsSync(), isFalse);
    expect(names(home), ['${item.id}.data', '${item.id}.json']);
    expect(names(home).join(), isNot(contains('trip')));
    expect(bin.isAway(file.uri), isTrue);
    expect(phone.changed, [file.path]);
    expect(phone.thumbnailsForgotten, 1);

    final again = build();
    await again.load();
    expect(again.items.single.name, 'trip.jpg');
    expect(bin.isAway(file.uri), isTrue);
    expect(await again.moveOut(again.items.single), file.uri);
    expect(await file.readAsBytes(), big);
    expect(await file.lastModified(), modified);
    expect(names(shared), ['trip.jpg']);
    expect(names(home), isEmpty);
    expect(bin.isAway(file.uri), isFalse);
    expect(heard, ['left', 'back true']);
  });

  test('moving out never writes over a file', () async {
    final file = await make('note.txt', [1]);
    final item = await files.moveIn(file.uri);
    await make('note.txt', [2]);
    await make('note (restored).txt', [3]);
    final landed = await files.moveOut(item);
    expect(landed.pathSegments.last, 'note (restored 2).txt');
    expect(await File.fromUri(landed).readAsBytes(), [1]);
    expect(await file.readAsBytes(), [2]);
  });

  test('a cancelled move in leaves the original alone', () async {
    final file = await make('film.mp4', big);
    final cancel = HavenCancel();
    await expectLater(
      files.moveIn(
        file.uri,
        cancel: cancel,
        onProgress: (_) => cancel.cancel(),
      ),
      throwsA(isA<HavenCancelled>()),
    );
    await expectUntouched(file, big);
  });

  test('a copy that differs is thrown away', () async {
    final file = await make('film.mp4', big);
    var spoiled = false;
    await expectLater(
      files.moveIn(
        file.uri,
        onProgress: (done) {
          if (done < .5 || spoiled) return;
          spoiled = true;
          final part = home.listSync().whereType<File>().single;
          final bytes = part.readAsBytesSync()..last ^= 1;
          part.writeAsBytesSync(bytes);
        },
      ),
      throwsA(isA<HavenMoveFailure>()),
    );
    expect(spoiled, isTrue);
    await expectUntouched(file, big);
  });

  test('a file that changes during the move stays', () async {
    final file = await make('log.txt', big);
    await expectLater(
      files.moveIn(
        file.uri,
        onProgress: (done) {
          if (done == 1) file.setLastModifiedSync(DateTime(2020));
        },
      ),
      throwsA(isA<HavenMoveFailure>()),
    );
    await expectUntouched(file, big);
  });

  test('an original that cannot be deleted stays, without a copy', () async {
    final file = await make('fixed.pdf');
    await Process.run('chmod', ['555', shared.path]);
    await expectLater(
      files.moveIn(file.uri),
      throwsA(
        isA<HavenMoveFailure>().having(
          (error) => error.message,
          'message',
          contains('remove the original'),
        ),
      ),
    );
    await expectUntouched(file, utf8.encode('fixed.pdf'));
  });

  test('too little space, or no path, moves nothing', () async {
    final file = await make('film.mp4', big);
    phone.free = big.length + HavenFiles.spareBytes - 1;
    await expectLater(files.moveIn(file.uri), throwsA(isA<HavenMoveFailure>()));
    await expectUntouched(file, big);
    await expectLater(
      files.moveIn(Uri.parse('content://provider/1')),
      throwsA(isA<HavenMoveFailure>()),
    );
  });

  test('a cancelled move out keeps the file in Haven', () async {
    final file = await make('film.mp4', big);
    final item = await files.moveIn(file.uri);
    final cancel = HavenCancel()..cancel();
    await expectLater(
      files.moveOut(item, cancel: cancel),
      throwsA(isA<HavenCancelled>()),
    );
    expect(names(shared), isEmpty);
    expect(files.items, [item]);
    expect(await files.moveOut(item), file.uri);
  });

  test('a folder that cannot be used says so, and another works', () async {
    final file = await make('a.txt');
    final item = await files.moveIn(file.uri);
    await shared.delete();
    await File(shared.path).writeAsString('in the way');
    await expectLater(
      files.moveOut(item),
      throwsA(
        isA<HavenMoveFailure>().having(
          (error) => error.folderGone,
          'folderGone',
          isTrue,
        ),
      ),
    );
    expect(files.items, [item]);
    final landed = await files.moveOut(item, folder: '${root.path}/Download');
    expect(await File.fromUri(landed).readAsString(), 'a.txt');
  });

  test('starting again tidies what was cut short', () async {
    final file = await make('a.txt');
    final item = await files.moveIn(file.uri);
    final other = 'f' * 32;
    await File('${home.path}/$other.part').writeAsString('half');
    await File('${home.path}/$other.json').writeAsString('{}');
    await File('${home.path}/lock-v1.json').writeAsString('the lock');
    final leftover = File('${shared.path}/.${item.id}.porta-part');
    await leftover.writeAsString('half');
    final again = build();
    await again.load();
    expect(names(home), [
      ...['${item.id}.data', '${item.id}.json', 'lock-v1.json']..sort(),
    ]);
    expect(leftover.existsSync(), isFalse);
    expect(again.items.single.name, 'a.txt');
  });

  test('a file whose record is damaged is still listed', () async {
    final item = await files.moveIn((await make('a.txt')).uri);
    for (final text in ['not json', '{"format":9,"name":"a.txt","at":1}']) {
      await File('${home.path}/${item.id}.json').writeAsString(text);
      final again = build();
      await again.load();
      expect(again.items.single.name, startsWith('Recovered file'));
      expect(again.items.single.original, isNull);
    }
  });

  test('a rename is kept, and used on the way out', () async {
    final item = await files.moveIn((await make('a.txt')).uri);
    await expectLater(
      files.rename(item, 'b/c.txt'),
      throwsA(isA<HavenMoveFailure>()),
    );
    await files.rename(item, 'b.txt');
    final again = build();
    await again.load();
    final landed = await again.moveOut(again.items.single);
    expect(landed.pathSegments.last, 'b.txt');
  });

  test('delete for good forgets, unless a new file took the place', () async {
    final forgotten = <Uri>[];
    bin.follow(
      BinFollower(onForgotten: (original) async => forgotten.add(original)),
    );
    final a = await make('a.txt');
    final b = await make('b.txt');
    final first = await files.moveIn(a.uri);
    final second = await files.moveIn(b.uri);
    await make('b.txt');
    await files.deleteForGood(first);
    await files.deleteForGood(second);
    expect(forgotten, [a.uri]);
    expect(names(home), isEmpty);
  });

  group('private playback', () {
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    test('leaves no name, history or place, and stops', () async {
      final song = await files.moveIn((await make('secret.mp3')).uri);
      final film = await files.moveIn((await make('hidden.mp4')).uri);
      final players = <FakePlayer>[];
      final sessions = <FakeVideoSession>[];
      final coordinator = MediaCoordinator();
      final store = AudioStore();
      final audio = AudioServices(
        store: store,
        controller: AudioController(
          store: store,
          open: (_) async => null,
          createPlayer: (file) {
            players.add(FakePlayer(file, duration: const Duration(hours: 1)));
            return players.last;
          },
          coordinator: coordinator,
        ),
      );
      const channel = MethodChannel('porta/test_haven_video');
      final pip = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'updatePip') {
          pip.add((call.arguments as Map)['autoEnter']);
        }
        return call.method == 'enterPip' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final platform = VideoPlatform(channel: channel, android: true);
      final video = VideoServices.inMemory(
        coordinator: coordinator,
        platform: platform,
        createSession: (file, decoder) {
          sessions.add(FakeVideoSession(file, decoder));
          return sessions.last;
        },
      );
      var covers = 0;
      final media = PortaMediaSession(
        audio.controller,
        video: video.playback,
        onVideoArtwork: (_) async {
          covers++;
          return null;
        },
        coordinator: coordinator,
      );
      addTearDown(media.detach);

      await audio.controller.playSelection(await files.open(song));
      await settle();
      expect(audio.controller.private, isTrue);
      expect(media.mediaItem.value?.title, 'Private playback');
      expect(media.mediaItem.value?.artist, isNull);
      expect(media.queue.value, isEmpty);
      for (var i = 0; i < 40; i++) {
        players.last.advance(const Duration(seconds: 2));
      }
      await settle();
      expect(audio.store.history, isEmpty);

      await video.store.updateSettings({
        'autoPip': true,
        'backgroundPlay': true,
      });
      await video.playback.playSelection(await files.open(film));
      await settle();
      expect(media.mediaItem.value?.title, 'Private playback');
      expect(media.queue.value, isEmpty);
      expect(covers, 0);
      expect(await video.playback.enterPip(), isFalse);
      expect(pip, isNotEmpty);
      expect(pip, everyElement(isFalse));
      for (var i = 0; i < 40; i++) {
        sessions.last.advance(const Duration(seconds: 2));
      }
      await settle();
      expect(video.store.history, isEmpty);
      expect(video.store.positions, isEmpty);

      expect(video.playback.playing, isTrue);
      video.playback.handleLifecycle(AppLifecycleState.paused);
      await settle();
      expect(video.playback.playing, isFalse, reason: 'PORTA left the screen');

      await stopPrivatePlayback(audio, video);
      expect(audio.controller.active, isFalse);
      expect(video.playback.active, isFalse);
    });
  });
}
