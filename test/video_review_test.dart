import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/continue/continue_actions.dart';
import 'package:porta/features/continue/continue_entries.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/haven/haven.dart';
import 'package:porta/features/haven/haven_lock.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/video/data/trim.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/cleanup.dart';
import 'package:porta/features/video/domain/found_details.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/find_details.dart';
import 'package:porta/features/video/presentation/video_tools.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_haven_files.dart';
import 'support/fake_haven_keys.dart';
import 'support/fake_online.dart';
import 'support/fake_video.dart';

final _jpeg = Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  ...List.filled(9, 0),
]);

VideoItem _video(String path, {int? bytes}) => VideoItem(
  reference: Uri.file(path),
  details: FileDetails(name: path.split('/').last, byteLength: bytes),
  info: const VideoInfo(duration: Duration(seconds: 60)),
);

/// Every cut goes to the same place, as on Android.
class _SlowCutter extends VideoPlatform {
  _SlowCutter(this.folder) : super(android: false);

  final Directory folder;

  @override
  Future<String?> trim(Uri reference, Duration start, Duration end) async {
    final out = File('${folder.path}/cut.mp4');
    await out.writeAsString('${start.inSeconds}');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return out.path;
  }
}

Directory _temp() {
  final temp = Directory.systemTemp.createTempSync('porta-review-');
  addTearDown(() => temp.deleteSync(recursive: true));
  return temp;
}

void main() {
  testWidgets('a video still playing stops on the way into Kids view', (
    tester,
  ) async {
    final video = VideoServices.inMemory(createSession: FakeVideoSession.new)
      ..library(library: LocalLibrary());
    await tester.runAsync(() => video.playback.playItems([_video('/v/a.mp4')]));
    expect(video.playback.item, isNotNull);
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: MaterialApp(
          home: KidsScreen(
            haven: Haven(
              lock: HavenLock(keys: FakeHavenKeys()),
              files: FakeHavenFiles(),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(video.playback.item, isNull);
  });

  test(
    'the recap and playlists leave out what is in Haven or the bin',
    () async {
      final store = VideoStore();
      final secret = _video('/v/secret.mp4').libraryFile;
      final plain = _video('/v/plain.mp4').libraryFile;
      store
        ..addWatched('secret', const Duration(minutes: 2))
        ..addWatched('plain', const Duration(minutes: 1));
      await store.createPlaylist('P', files: [secret, plain]);
      await store.recordWatch(secret);
      store.isAway = (reference) => reference == secret.reference;
      expect(store.watchTotals(7, DateTime.now()).map((e) => e.$1), ['plain']);
      expect(
        store.shownEntries(store.playlists.single).map((e) => e.reference),
        [plain.reference],
      );
      expect(store.playlists.single.entries, hasLength(2));
    },
  );

  test('a save that fails keeps folders, grid and filters', () async {
    final temp = _temp();
    var broken = false;
    final store = VideoStore(
      data: JsonFile(() async {
        if (broken) throw const FileSystemException('full');
        return File('${temp.path}/v.json');
      }, maxBytes: 1 << 20),
    );
    await store.addVideoFolder('/videos');
    await store.setGrid('all', true);
    await store.setFilter('all', {'hd': true});
    broken = true;
    await expectLater(
      store.setFilter('other', {'hd': true}),
      throwsA(isA<VideoStoreFailure>()),
    );
    expect(store.videoFolders, ['/videos']);
    expect(store.gridFor('all'), isTrue);
    expect(store.filterFor('all'), {'hd': true});
    expect(store.filterFor('other'), isNull);
  });

  test('a full list of marked folders says so', () async {
    final store = VideoStore();
    for (var i = 0; i < VideoSettings.maxFolderMarks; i++) {
      await store.setKidsFolder('/kids/$i', true);
    }
    await expectLater(
      store.setKidsFolder('/one/more', true),
      throwsA(isA<VideoStoreLimit>()),
    );
    await store.setKidsFolder('/kids/0', false);
    await store.setKidsFolder('/one/more', true);
    expect(store.settings.kidsFolders.last, '/one/more');
  });

  test('a file that cannot be read is copied aside before any save', () async {
    final temp = _temp();
    final file = File('${temp.path}/v.json')..writeAsStringSync('{broken');
    final store = VideoStore(
      data: JsonFile(() async => file, maxBytes: 1 << 20),
    );
    await store.load();
    expect(store.storageFailed, isTrue);
    await store.addVideoFolder('/videos');
    expect(File('${file.path}.damaged').readAsStringSync(), '{broken');
  });

  test('a video removed for good takes its pictures with it', () async {
    final temp = _temp();
    final store = VideoStore(posterFolder: () async => temp);
    final reference = Uri.file('/v/film.mp4');
    await store.setPoster(reference, _jpeg);
    await store.setFound(
      '$reference',
      FoundDetails(id: 1, title: 'Film', at: DateTime.now()),
      picture: _jpeg,
    );
    final pictures = [
      File(store.poster(reference)!),
      File(store.found('$reference')!.poster!),
    ];
    await store.forgetReference(reference);
    expect([for (final file in pictures) file.existsSync()], [false, false]);
  });

  test('two cuts at once each keep their own file', () async {
    final temp = _temp();
    final cache = Directory('${temp.path}/cache')..createSync();
    final original = File('${temp.path}/clip.mp4')..writeAsStringSync('all');
    final cutter = _SlowCutter(cache);
    final saved = await Future.wait([
      for (final start in [1, 2])
        saveTrim(
          cutter,
          original.uri,
          Duration(seconds: start),
          const Duration(seconds: 9),
        ),
    ]);
    expect(
      [for (final uri in saved) File.fromUri(uri!).readAsStringSync()],
      ['1', '2'],
    );
  });

  test('clean-up never takes every copy', () {
    final a = _video('/v/a.mp4', bytes: 10);
    final b = _video('/w/b.mp4', bytes: 10);
    expect(likelyDuplicates([a, b]), hasLength(1));
    final groups = likelyDuplicates([a, b]);
    expect(takesEveryCopy(groups, {a.reference}), isFalse);
    expect(takesEveryCopy(groups, {a.reference, b.reference}), isTrue);
  });

  testWidgets('Continue reaches the video the mini player holds', (
    tester,
  ) async {
    final video = VideoServices.inMemory(createSession: FakeVideoSession.new)
      ..library(library: LocalLibrary());
    final item = _video('/v/a.mp4');
    Future<void> settle() => Future<void>.delayed(Duration.zero);
    await tester.runAsync(() async {
      await video.playback.playItems([item]);
      await video.playback.seek(const Duration(minutes: 5));
    });
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (built) {
            context = built;
            return const SizedBox();
          },
        ),
      ),
    );
    final actions = ContinueActions(
      source: ContinueSource(video: video),
      open: (_) async {},
    );
    final entry = ContinueEntry(
      kind: ContinueKind.watching,
      file: item.libraryFile,
      title: 'a',
      detail: '',
    );
    await tester.runAsync(() async {
      await actions.startOver(context, entry);
      await settle();
    });
    expect(video.playback.state.position, Duration.zero);
    await tester.runAsync(() async {
      await video.playback.letGo(item.reference);
      await settle();
    });
    expect(video.playback.item, isNull);
  });

  testWidgets('a very long name is shortened before it is offered', (
    tester,
  ) async {
    final online = OnlineServices.inMemory(transport: FakeTransport());
    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.filmDetails, true);
    await online.store.setTmdbKey('test-token-not-a-real-one');
    await tester.pumpWidget(
      OnlineScope(
        services: online,
        child: MaterialApp(
          home: Scaffold(
            body: FindDetailsButtons(
              store: VideoStore(),
              foundKey: 'a',
              title: 'x' * 300,
              series: false,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Find details'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, hasLength(120));
  });
}
