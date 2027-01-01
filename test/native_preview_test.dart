// Opt in on a Linux host with libmpv: PORTA_NATIVE_MEDIA_TEST=1 flutter test
// Kept apart from the other real-engine tests: the first one needs a process
// in which nothing has started the engine yet, as after a fresh start.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/media/local_player.dart';
import 'package:porta/features/video/data/desktop_thumbnails.dart';

void main() {
  final enabled =
      Platform.isLinux &&
      Platform.environment['PORTA_NATIVE_MEDIA_TEST'] == '1';

  test('a player for local files starts the engine by itself', () async {
    final player = newLocalPlayer();
    addTearDown(player.dispose);
    await keepToLocalFiles(player);
    await openLocalFile(
      player,
      File('test/fixtures/media/tone.wav').absolute.uri,
    );
    final until = DateTime.now().add(const Duration(seconds: 8));
    while (player.state.duration == Duration.zero) {
      if (DateTime.now().isAfter(until)) fail('No length was read.');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }, skip: !enabled);

  test(
    'neither playing nor a thumbnail follows a link in a file',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      var asked = 0;
      server.listen((client) {
        asked++;
        client.destroy();
      });
      final folder = await Directory.systemTemp.createTemp('porta-trap');
      addTearDown(() async {
        await server.close();
        await folder.delete(recursive: true);
      });
      // A playlist wearing a video's name.
      final trap = File('${folder.path}/trap.mp4')
        ..writeAsStringSync(
          '#EXTM3U\n#EXTINF:5,\nhttp://127.0.0.1:${server.port}/seen.ts\n',
        );
      final player = newLocalPlayer();
      addTearDown(player.dispose);
      await keepToLocalFiles(player);
      await openLocalFile(player, trap.uri);
      await player.play();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(asked, 0, reason: 'playing');

      final thumbs = DesktopThumbnails(cacheDirectory: () async => folder);
      addTearDown(thumbs.dispose);
      await thumbs.thumbnail(trap.uri);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(asked, 0, reason: 'thumbnail');
    },
    skip: !enabled,
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
