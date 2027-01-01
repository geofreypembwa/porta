// Opt in on a Linux host with libmpv: PORTA_NATIVE_MEDIA_TEST=1 flutter test
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:porta/features/media/local_player.dart';
import 'package:porta/features/online/stream_player.dart';

/// What the real engine does with links found in files, and with files named
/// by something that came over the network.
void main() {
  final enabled =
      Platform.isLinux &&
      Platform.environment['PORTA_NATIVE_MEDIA_TEST'] == '1';

  late HttpServer server;
  late Directory folder;
  late List<String> asked;
  final served = <String, List<int>>{};
  final tone = File('test/fixtures/media/tone.wav');

  setUp(() async {
    asked = [];
    served.clear();
    folder = await Directory.systemTemp.createTemp('porta-stream-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      asked.add(request.uri.path);
      final body = served[request.uri.path];
      if (body == null) {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        request.response.add(body);
      }
      request.response.close().ignore();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await folder.delete(recursive: true);
  });

  String web(String path) => 'http://127.0.0.1:${server.port}$path';

  // Long enough for the engine to open what it was given, or give up.
  Future<bool> plays(Player player) async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (player.state.duration > Duration.zero) return true;
    }
    return false;
  }

  final playlists = {
    'a playlist': ('list.m3u8', (String url) => '#EXTM3U\n#EXTINF:1,\n$url\n'),
    'a stream list named as a video': (
      'film.mp4',
      (String url) =>
          '#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:2,\n$url\n#EXT-X-ENDLIST\n',
    ),
    'a playlist of the other kind': (
      'list.pls',
      (String url) => '[playlist]\nFile1=$url\nNumberOfEntries=1\n',
    ),
  };

  for (final MapEntry(key: what, value: (name, write)) in playlists.entries) {
    test('$what on the device fetches nothing', () async {
      served['/tone.wav'] = tone.readAsBytesSync();
      final file = File('${folder.path}/$name')
        ..writeAsStringSync(write(web('/tone.wav')));
      final player = newLocalPlayer();
      addTearDown(player.dispose);
      await keepToLocalFiles(player);
      await openLocalFile(player, file.uri);
      expect(await plays(player), isFalse);
      expect(asked, isEmpty);
    }, skip: !enabled);
  }

  test('a typed address is fetched and played', () async {
    served['/tone.wav'] = tone.readAsBytesSync();
    final player = await newStreamPlayer();
    addTearDown(player.dispose);
    await openStream(player, Uri.parse(web('/tone.wav')));
    expect(await plays(player), isTrue);
    expect(asked, contains('/tone.wav'));
  }, skip: !enabled);

  for (final MapEntry(key: what, value: (name, write)) in playlists.entries) {
    test('$what from the network cannot play a file on the device', () async {
      served['/$name'] = write(tone.absolute.uri.toString()).codeUnits;
      final player = await newStreamPlayer();
      addTearDown(player.dispose);
      await openStream(player, Uri.parse(web('/$name')));
      expect(await plays(player), isFalse);
      expect(asked, contains('/$name'));
    }, skip: !enabled);
  }
}
