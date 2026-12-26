import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/video_library.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/presentation/movies_view.dart';
import 'package:porta/features/video/presentation/series_view.dart';
import 'package:porta/features/video/video_services.dart';

void main() {
  test(
    'videos in Audio’s music folders are music videos, unless corrected',
    () async {
      final root = await Directory.systemTemp.createTemp('porta_mv_');
      addTearDown(() => root.delete(recursive: true));
      File('${root.path}/v/Band S01E01.mp4')
        ..createSync(recursive: true)
        ..writeAsStringSync('video');
      File('${root.path}/m/Band S01E02.mp4')
        ..createSync(recursive: true)
        ..writeAsStringSync('video');
      final services = VideoServices.inMemory()
        ..musicRoots = () => ['${root.path}/m'];
      addTearDown(services.dispose);
      await services.store.addVideoFolder('${root.path}/v');
      final library = services.library(library: LocalLibrary());
      await library.reload();

      final other = library.items.single;
      final song = library.musicOnly.single;
      expect(
        (library.keptAsMusic(other), library.keptAsMusic(song)),
        (false, true),
      );
      expect(isMusicVideoIn(services, song), isTrue);
      expect(isMovieIn(services, song), isFalse);

      services.store.setMusic(song.reference, false);
      services.store.setMusic(other.reference, true);
      expect(isMusicVideoIn(services, song), isFalse);
      expect(isMusicVideoIn(services, other), isTrue);
      expect(
        showsIn(services, library),
        isEmpty,
        reason: 'music is no episode',
      );
      services.store.setMusic(other.reference, false);
      expect(showsIn(services, library).single.episodes, hasLength(1));
    },
  );

  test('on a phone, a video in a folder with songs is a music video', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/music-videos');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexStatus') {
        return {'access': 'granted', 'running': false, 'last': 1};
      }
      if (call.method != 'deviceIndexPage') return null;
      final audio = (call.arguments as Map)['kind'] == 'audio';
      return {
        'items': [
          for (final (name, parent) in [
            if (audio) ('song.mp3', '/s/Songs'),
            if (!audio) ('clip.mp4', '/s/Songs'),
            if (!audio) ('trip.mp4', '/s/Movies'),
          ])
            {
              'uri': '${Uri.file('$parent/$name')}',
              'name': name,
              'bytes': 1,
              'parent': parent,
              'modified': 1,
            },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceLibrary(android: true, channel: channel);
    addTearDown(device.dispose);
    await device.sync();
    final library = VideoLibrary(
      store: VideoStore(),
      library: LocalLibrary(),
      platform: VideoPlatform(android: false),
      device: device,
    );
    addTearDown(library.dispose);
    await library.reload();
    expect(
      {
        for (final item in library.items)
          item.filename: library.keptAsMusic(item),
      },
      {'clip.mp4': true, 'trip.mp4': false},
    );
  });

  test('the correction is kept', () {
    final record = VideoRecord(seen: DateTime(2026), music: false);
    expect(VideoRecord.decode(record.toJson())!.music, isFalse);
    expect(
      VideoRecord.decode(VideoRecord(seen: DateTime(2026)).toJson())!.music,
      isNull,
    );
  });
}
