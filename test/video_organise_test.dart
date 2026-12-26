import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/subtitle_search.dart';
import 'package:porta/features/video/data/video_library.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/details.dart';
import 'package:porta/features/video/domain/smart_list.dart';
import 'package:porta/features/video/domain/video_item.dart';

VideoItem _video(String path, {Duration? length}) => VideoItem(
  reference: Uri.file(path),
  details: FileDetails(name: path.split('/').last),
  info: VideoInfo(duration: length),
  folder: path.substring(0, path.lastIndexOf('/')),
);

void main() {
  test('a smart list takes only videos that meet every rule', () {
    final item = _video('/v/Sea Days.mp4', length: const Duration(minutes: 50));
    const list = SmartList(
      id: 'a',
      name: 'A',
      words: 'sea days',
      tag: 'Trip',
      minStars: 3,
      unwatched: true,
      minMinutes: 40,
      maxMinutes: 60,
    );
    const good = VideoDetails(stars: 4, tags: ['trip']);
    bool fits(VideoItem item, {VideoDetails d = good, bool watched = false}) =>
        list.matches(item, details: d, watched: watched);
    expect(fits(item), isTrue);
    expect(fits(item, watched: true), isFalse);
    expect(fits(item, d: const VideoDetails(stars: 4)), isFalse);
    expect(
      fits(item, d: const VideoDetails(stars: 2, tags: ['trip'])),
      isFalse,
    );
    expect(fits(_video('/v/Sea.mp4', length: item.duration)), isFalse);
    for (final minutes in [30, 70]) {
      expect(
        fits(_video('/v/Sea Days.mp4', length: Duration(minutes: minutes))),
        isFalse,
      );
    }
    expect(fits(_video('/v/Sea Days.mp4')), isFalse);
    expect(SmartList.decode(list.toJson())!.toJson(), list.toJson());
  });

  test('Watch later, pins, hidden folders and filters are kept', () async {
    final store = VideoStore();
    final file = _video('/v/a.mp4').libraryFile;
    await store.setWatchLater(file, true);
    await store.setWatchLater(file, true);
    expect(store.playlist(VideoStore.watchLaterId)!.entries, hasLength(1));
    await store.setWatchLater(file, false);
    expect(store.isWatchLater(file.reference), isFalse);
    await store.setFolderPinned('/v', true);
    await store.setFolderHidden('/w', true);
    expect(store.settings.pinnedFolders, ['/v']);
    expect(store.settings.hiddenFolders, ['/w']);
    await store.setFilter('x', {'hd': true});
    expect(store.filterFor('x'), {'hd': true});
    await store.setFilter('x', {});
    expect(store.filterFor('x'), isNull);
  });

  test('a chosen poster is a copy that follows the video', () async {
    final temp = await Directory.systemTemp.createTemp('porta-poster-');
    addTearDown(() => temp.delete(recursive: true));
    final store = VideoStore(posterFolder: () async => temp);
    final from = Uri.file('/v/a.mp4');
    final to = Uri.file('/v/b.mp4');
    final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, ...List.filled(20, 0)]);
    expect(await store.setPoster(from, Uint8List(30)), isFalse);
    expect(await store.setPoster(from, jpeg), isTrue);
    final first = store.poster(from)!;
    await store.replaceReference(from, to);
    expect(store.poster(from), isNull);
    expect(store.poster(to), first);
    await store.setPoster(to, null);
    expect(await File(first).exists(), isFalse);
  });

  test('finds lines in the subtitle files beside a video', () async {
    final temp = await Directory.systemTemp.createTemp('porta-lines-');
    addTearDown(() => temp.delete(recursive: true));
    await File('${temp.path}/a.srt').writeAsString(
      '1\n00:00:01,000 --> 00:00:02,000\n<i>Blue</i> whale\n\n'
      '2\n00:01:05,500 --> 00:01:07,000\nA red kite\n',
    );
    await File('${temp.path}/other.srt')
        .writeAsString('1\n00:00:03,000 --> 00:00:04,000\nred herring\n');
    final video = _video('${temp.path}/a.mp4');
    final hits = await searchSubtitles([video], 'RED');
    expect(hits.map((hit) => (hit.at, hit.line)), [
      (const Duration(minutes: 1, seconds: 5, milliseconds: 500), 'A red kite'),
    ]);
    expect(
      (await searchSubtitles([video], 'blue whale')).single.line,
      'Blue whale',
    );
    expect(await searchSubtitles([video], 'r'), isEmpty);
  });

  test('a hidden folder is left out, and search puts titles first', () async {
    final store = VideoStore();
    await store.addVideoFolder('/films');
    final library = VideoLibrary(
      store: store,
      library: LocalLibrary(),
      platform: VideoPlatform(android: false),
      listFolder: (_) => Stream.fromIterable([
        _video('/films/sea/night.mp4'),
        _video('/films/The sea.mp4'),
        _video('/films/Sea days.mp4'),
        _video('/films/private/sea.mp4'),
      ]),
    );
    addTearDown(library.dispose);
    await store.setFolderHidden('/films/private', true);
    await library.reload();
    expect(library.items, hasLength(3));
    expect(library.search('sea').map((item) => item.filename), [
      'Sea days.mp4',
      'The sea.mp4',
      'night.mp4',
    ]);
  });
}
