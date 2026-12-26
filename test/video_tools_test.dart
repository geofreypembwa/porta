import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/haven/haven.dart';
import 'package:porta/features/haven/haven_lock.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/trim.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/cleanup.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/domain/watch_stats.dart';
import 'package:porta/features/video/video_services.dart';
import 'package:porta/features/video/presentation/video_tools.dart';

import 'support/fake_haven_files.dart';
import 'support/fake_haven_keys.dart';

VideoItem _video(String path, {int? bytes, int? seconds}) => VideoItem(
  reference: Uri.file(path),
  details: FileDetails(name: path.split('/').last, byteLength: bytes),
  info: VideoInfo(
    duration: seconds == null ? null : Duration(seconds: seconds),
  ),
  folder: path.substring(0, path.lastIndexOf('/')),
);

/// Stands in for Android's cut: writes a file in [folder].
class _Cutter extends VideoPlatform {
  _Cutter(this.folder) : super(android: false);

  final Directory folder;

  @override
  Future<String?> trim(Uri reference, Duration start, Duration end) async =>
      (await File('${folder.path}/cut.mp4').writeAsString('cut')).path;
}

void main() {
  test('watch time adds up by day, within the span asked for', () {
    final stats = WatchStats();
    final now = DateTime(2026, 12, 26);
    stats.add('A', const Duration(minutes: 5), now);
    stats.add('A', const Duration(minutes: 5), DateTime(2026, 12, 20));
    stats.add('B', const Duration(minutes: 30), DateTime(2026, 12, 19));
    expect(stats.totals(7, now), [('A', const Duration(minutes: 10))]);
    expect(stats.totals(30, now).first.$1, 'B');
    final again = WatchStats()..read(stats.toJson());
    expect(again.days, stats.days);
    for (var i = 0; i < 500; i++) {
      stats.add('C', const Duration(seconds: 1), DateTime(2027, 1, i));
    }
    expect(stats.days, hasLength(WatchStats.maxDays));
    expect(stats.days.containsKey('2026-12-19'), isFalse);
  });

  test('nothing is counted while watch history is off', () async {
    final store = VideoStore();
    await store.updateSettings({'recordHistory': false});
    store.addWatched('A', const Duration(minutes: 1));
    expect(store.watched.days, isEmpty);
  });

  test('clean up finds copies, broken and long unopened videos', () {
    final a = _video('/v/a.mp4', bytes: 10, seconds: 60);
    final b = _video('/w/b.mp4', bytes: 10, seconds: 60);
    final c = _video('/v/c.mp4', bytes: 10, seconds: 61);
    final empty = _video('/v/d.mp4', bytes: 0);
    final unknown = _video('/v/e.mp4');
    final all = [a, b, c, empty, unknown];
    expect(likelyDuplicates(all), [
      [a, b],
    ]);
    expect(brokenVideos(all), [empty]);
    final now = DateTime(2026, 12, 26);
    expect(
      watchedAndOld(
        [a, b, c],
        watched: (item) => item != c,
        lastWatched: (item) => item == a ? DateTime(2026, 1, 1) : now,
        now: now,
      ),
      [a],
    );
    expect(spaceByFolder(all), [('/v', 20), ('/w', 10)]);
  });

  test('a cut is saved beside the original under a free name', () async {
    final temp = await Directory.systemTemp.createTemp('porta-trim-');
    addTearDown(() => temp.delete(recursive: true));
    final cache = await Directory('${temp.path}/cache').create();
    final original = await File('${temp.path}/My clip.mov')
        .writeAsString('all');
    Future<Uri?> cut() => saveTrim(
      _Cutter(cache),
      original.uri,
      Duration.zero,
      const Duration(seconds: 2),
    );
    expect((await cut())!.pathSegments.last, 'My clip (trim).mp4');
    expect((await cut())!.pathSegments.last, 'My clip (trim 2).mp4');
    expect(await original.readAsString(), 'all');
    expect(await cache.list().isEmpty, isTrue);
  });

  test('Kids view holds only chosen videos and folders', () async {
    final video = VideoServices.inMemory();
    final items = [
      _video('/kids/a.mp4'),
      _video('/kids-not/b.mp4'),
      _video('/other/c.mp4'),
    ];
    expect(kidsItems(video, items), isEmpty);
    await video.store.setKidsFolder('/kids', true);
    await video.store.setKidsVideo('${items[2].reference}', true);
    expect(kidsItems(video, items), [items[0], items[2]]);
  });

  testWidgets('only the Haven PIN leaves Kids view', (tester) async {
    final lock = HavenLock(keys: FakeHavenKeys());
    await lock.begin('493817');
    await lock.confirmCode('EE01');
    lock.lock();
    final video = VideoServices.inMemory()..library(library: LocalLibrary());
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => KidsScreen(
                    haven: Haven(lock: lock, files: FakeHavenFiles()),
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    Future<void> leaveWith(String pin) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), pin);
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
    }

    await leaveWith('000111');
    expect(find.byType(KidsScreen), findsOneWidget);
    await leaveWith('493817');
    expect(find.byType(KidsScreen), findsNothing);
  });

  testWidgets('Kids view says when there is no Haven to leave with', (
    tester,
  ) async {
    final video = VideoServices.inMemory()..library(library: LocalLibrary());
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: const MaterialApp(home: KidsSetupScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('only on Android'), findsOneWidget);
    expect(find.textContaining('Set up Haven first'), findsNothing);
  });
}
