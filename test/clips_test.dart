import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/clips.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/playback/video_playback.dart';
import 'package:porta/features/video/presentation/clip_feed.dart';
import 'package:porta/features/video/presentation/clips_view.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';
import 'support/test_file_access.dart';

VideoItem _video(
  String name, {
  int width = 720,
  int height = 1280,
  int? rotation,
  Duration? length = const Duration(seconds: 20),
  String folder = '/s/Download',
  DateTime? modified,
}) => VideoItem(
  reference: Uri.file('$folder/$name'),
  details: FileDetails(name: name, byteLength: 10),
  folder: folder,
  modified: modified,
  info: VideoInfo(
    width: width,
    height: height,
    rotation: rotation,
    duration: length,
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  await tester.pumpAndSettle();
}

void main() {
  group('what is a clip', () {
    test('upright and at most three minutes', () {
      expect(looksLikeClip(_video('a.mp4')), isTrue);
      expect(looksLikeClip(_video('a.mp4', length: maxClipLength)), isTrue);
      expect(
        looksLikeClip(
          _video('a.mp4', length: maxClipLength + const Duration(seconds: 1)),
        ),
        isFalse,
      );
      expect(
        looksLikeClip(_video('a.mp4', width: 1280, height: 720)),
        isFalse,
        reason: 'wide',
      );
      expect(
        looksLikeClip(_video('a.mp4', width: 1280, height: 720, rotation: 90)),
        isTrue,
        reason: 'phones store upright video turned',
      );
      expect(looksLikeClip(_video('a.mp4', width: 720, height: 720)), isFalse);
      expect(looksLikeClip(_video('a.mp4', length: null)), isFalse);
      expect(
        looksLikeClip(
          VideoItem(
            reference: Uri.file('/a.mp4'),
            details: const FileDetails(name: 'a.mp4'),
          ),
        ),
        isFalse,
      );
    });

    test('a choice wins, camera videos join on request, newest first', () {
      final items = [
        _video('old.mp4', modified: DateTime(2025)),
        _video('new.mp4', modified: DateTime(2026)),
        _video('film.mp4', width: 1920, height: 1080),
        _video('mine.mp4', folder: '/s/DCIM/Camera', modified: DateTime(2024)),
      ];
      List<String> names({
        Map<String, bool> chosen = const {},
        bool camera = false,
      }) => [
        for (final item in clipsAmong(
          items,
          chosen: (reference) => chosen[reference.pathSegments.last],
          camera: camera,
        ))
          item.filename,
      ];
      expect(names(), ['new.mp4', 'old.mp4']);
      expect(names(camera: true), ['new.mp4', 'old.mp4', 'mine.mp4']);
      expect(names(chosen: {'new.mp4': false, 'film.mp4': true}), [
        'old.mp4',
        'film.mp4',
      ]);
      expect(names(chosen: {'mine.mp4': true}), contains('mine.mp4'));
    });

    test('the choice and the camera switch are kept', () {
      final record = VideoRecord(seen: DateTime(2026), clip: false);
      expect(VideoRecord.decode(record.toJson())!.clip, isFalse);
      expect(
        VideoRecord.decode(VideoRecord(seen: DateTime(2026)).toJson())!.clip,
        isNull,
      );
      expect(
        VideoSettings.decode(const <String, dynamic>{}).cameraClips,
        isFalse,
      );
      expect(
        const VideoSettings().merge({'cameraClips': true}).cameraClips,
        isTrue,
      );
    });
  });

  group('feed', () {
    late VideoServices video;
    late LocalLibrary library;
    late List<FakeVideoSession> sessions;
    final clips = [
      for (final n in ['a', 'b', 'c']) _video('$n.mp4'),
    ];

    Future<void> open(
      WidgetTester tester, {
      int index = 0,
      Size size = const Size(412, 892),
      Map<String, Object?> settings = const {},
    }) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      sessions = [];
      library = LocalLibrary();
      final store = VideoStore();
      if (settings.isNotEmpty) await store.updateSettings(settings);
      final platform = VideoPlatform(android: false);
      video = VideoServices(
        store: store,
        platform: platform,
        playback: VideoPlayback(
          store: store,
          platform: platform,
          open: (item) async => SelectedFile(
            details: item.details,
            access: TestFileAccess(Uint8List(0)),
            reference: item.reference,
          ),
          listSiblings: (_) async => const [],
          createSession: (file, decoder) {
            final session = FakeVideoSession(
              file,
              decoder,
              duration: const Duration(seconds: 60),
            );
            sessions.add(session);
            return session;
          },
        ),
      )..library(library: library);
      await tester.pumpWidget(
        VideoScope(
          services: video,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => openClips(context, clips, index),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pump();
      await _settle(tester);
    }

    /// The player on screen; the next clip has its own, opened ahead.
    FakeVideoSession current() => sessions.firstWhere(
      (session) =>
          !session.disposed &&
          session.file.reference == video.playback.item?.reference,
    );

    String? playing() =>
        video.playback.playing ? video.playback.item?.filename : null;

    testWidgets('swiping sideways plays the next clip and repeats it', (
      tester,
    ) async {
      await open(tester);
      expect(playing(), 'a.mp4');
      expect(current().properties['loop-file'], 'inf');

      // The next one is already open, and silent.
      expect(sessions, hasLength(2));
      final ahead = sessions.last;
      expect(ahead.state.playing, isFalse);

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 2000);
      await _settle(tester);
      expect(playing(), 'b.mp4');
      expect(current(), same(ahead), reason: 'it was not opened again');
      expect(sessions.first.disposed, isTrue);
      // The engine repeats by itself; if it ever ends, it starts again.
      current().finish();
      await _settle(tester);
      expect(playing(), 'b.mp4');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await _settle(tester);
      expect(playing(), 'a.mp4');

      await tester.tap(find.byType(BackButton));
      await _settle(tester);
      expect(find.byType(ClipFeedScreen), findsNothing);
      expect(video.playback.active, isFalse);
      expect(sessions.where((session) => !session.disposed), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaves nothing in Continue watching or history', (
      tester,
    ) async {
      await open(tester);
      Future<void> watch() async {
        for (var i = 0; i < 40; i++) {
          current().advance(const Duration(seconds: 1));
        }
        await _settle(tester);
      }

      await watch();
      await video.playback.pause();
      expect(video.store.history, isEmpty);
      expect(video.store.positions, isEmpty);
      expect(video.store.record(clips.first.reference)?.views ?? 0, 0);

      // Opened in the player, it counts like any other video.
      await video.playback.play();
      await video.playback.watchFully();
      expect(current().properties['loop-file'], 'no');
      current().state = current().state.copyWith(position: Duration.zero);
      await watch();
      await video.playback.pause();
      expect(video.store.history, hasLength(1));
      expect(video.store.positions, hasLength(1));
      current().finish();
      await _settle(tester);
      expect(video.playback.ended, isTrue, reason: 'no longer repeats');
    });

    testWidgets('the old clip plays until the new page is at rest', (
      tester,
    ) async {
      await open(tester);
      final finger = await tester.startGesture(const Offset(390, 400));
      for (var i = 0; i < 6; i++) {
        await finger.moveBy(const Offset(-60, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(playing(), 'a.mp4');
      expect(sessions, hasLength(2), reason: 'a, and b waiting behind it');
      await finger.up();
      await _settle(tester);
      expect(playing(), 'b.mp4');
      expect(sessions, hasLength(3), reason: 'only c is new');
    });

    testWidgets('going back opens the one before that ahead', (tester) async {
      await open(tester);
      Future<void> swipe(double dx) async {
        await tester.fling(find.byType(PageView), Offset(dx, 0), 2000);
        await _settle(tester);
      }

      await swipe(-400);
      await swipe(-400);
      await swipe(400);
      expect(playing(), 'b.mp4');
      expect(
        sessions
            .where((session) => !session.disposed && session != current())
            .map((session) => session.file.reference?.pathSegments.last),
        ['a.mp4'],
      );
    });

    testWidgets('the clip opened ahead starts before the glide ends', (
      tester,
    ) async {
      await open(tester);
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      await tester.fling(find.byType(PageView), const Offset(-400, 0), 2000);
      var early = false;
      for (var i = 0; i < 200 && tester.binding.hasScheduledFrame; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        early |= playing() == 'b.mp4' && pages.page! < 1;
      }
      expect(early, isTrue);
      await _settle(tester);
    });

    testWidgets('a tap pauses and holding plays faster', (tester) async {
      await open(tester);
      current().advance(const Duration(seconds: 1));
      await tester.tapAt(const Offset(200, 300));
      await _settle(tester);
      expect(playing(), isNull);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      await tester.tapAt(const Offset(200, 300));
      await _settle(tester);
      expect(playing(), 'a.mp4');

      final finger = await tester.startGesture(const Offset(200, 300));
      await tester.pump(const Duration(milliseconds: 700));
      expect(video.playback.rate, 2);
      expect(find.text('2.0×'), findsOneWidget);
      await finger.up();
      await _settle(tester);
      expect(video.playback.rate, 1);
      expect(find.text('2.0×'), findsNothing);
      expect(playing(), 'a.mp4');
    });

    testWidgets('“Not a clip” takes it out and plays the next one', (
      tester,
    ) async {
      await open(tester, index: 2);
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not a clip'));
      await _settle(tester);
      expect(video.store.record(clips[2].reference)?.clip, isFalse);
      expect(playing(), 'b.mp4', reason: 'it was the last one');
      await tester.tap(find.byTooltip('Add to Favorites'));
      await _settle(tester);
      expect(library.isFavorite(clips[1].libraryFile), isTrue);
    });

    testWidgets('a clip renamed while it plays, plays on under its new name', (
      tester,
    ) async {
      final folder = Directory.systemTemp.createTempSync('porta-clip-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/mine.mp4')..writeAsBytesSync([1]);
      final before = clips[0];
      clips[0] = VideoItem(
        reference: file.uri,
        details: const FileDetails(name: 'mine.mp4', byteLength: 1),
      );
      addTearDown(() => clips[0] = before);
      await open(tester);
      expect(playing(), 'mine.mp4');
      final opened = sessions.length;
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      for (final beside in ['Add to Favorites', 'Share', 'Delete…']) {
        expect(find.widgetWithText(ListTile, beside), findsNothing);
      }
      await tester.scrollUntilVisible(
        find.text('Rename file'),
        100,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Rename file'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'beach');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      for (var i = 0; playing() != 'beach.mp4' && i < 120; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await _settle(tester);
      expect(playing(), 'beach.mp4');
      expect(sessions, hasLength(opened), reason: 'it was not started again');
      // The screen still knows this clip as the one playing.
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mute'));
      await _settle(tester);
      await tester.pageBack();
      await _settle(tester);
      expect(playing(), isNull, reason: 'leaving stops the clip');
    });

    testWidgets('the tab opens the clip tapped, and the camera joins', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byType(BackButton));
      await _settle(tester);
      // Real files: one that is gone from the device is not listed.
      final folder = Directory.systemTemp.createTempSync('porta-clips-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final items = [
        for (final n in ['a', 'b', 'c']) _video('$n.mp4', folder: folder.path),
        _video('mine.mp4', folder: '${folder.path}/DCIM/Camera'),
      ];
      for (final item in items) {
        File.fromUri(item.reference).createSync(recursive: true);
      }
      for (final item in items) {
        await library.record(item.libraryFile);
        video.store.saveInfo(
          item.reference,
          signature: '10:null',
          info: item.info,
        );
      }
      await tester.runAsync(video.loadedLibrary!.reload);
      await tester.pumpWidget(
        VideoScope(
          services: video,
          child: const MaterialApp(home: Scaffold(body: ClipsView())),
        ),
      );
      await tester.pump();
      expect(find.text('3 clips'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(RegExp('^b')));
      await tester.pump();
      await _settle(tester);
      expect(playing(), 'b.mp4');
      await tester.tap(find.byType(BackButton));
      await _settle(tester);
      await tester.tap(find.text('Camera videos'));
      await tester.pumpAndSettle();
      expect(video.store.settings.cameraClips, isTrue);
      expect(find.text('4 clips'), findsOneWidget);
      // One folder at a time, and all of them again.
      await tester.tap(find.widgetWithText(ActionChip, 'All folders'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Camera'));
      await tester.pumpAndSettle();
      expect(find.text('1 clip'), findsOneWidget);
      await tester.tap(find.widgetWithText(ActionChip, 'Camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'All folders'));
      await tester.pumpAndSettle();
      expect(find.text('4 clips'), findsOneWidget);
    });

    testWidgets('can be swiped up and down instead', (tester) async {
      await open(tester, settings: {'clipsUp': true});
      await tester.fling(find.byType(PageView), const Offset(0, -400), 2000);
      await _settle(tester);
      expect(playing(), 'b.mp4');
    });

    testWidgets('can move on by itself when a clip ends', (tester) async {
      await open(tester, settings: {'clipAutoNext': true});
      expect(current().properties['loop-file'], isNot('inf'));
      current().finish();
      await _settle(tester);
      expect(playing(), 'b.mp4');
      current().finish();
      await _settle(tester);
      expect(playing(), 'c.mp4');
      // The last clip has nowhere to go and stays where it ended.
      current().finish();
      await _settle(tester);
      expect(playing(), isNull);
      expect(video.playback.item?.filename, 'c.mp4');
    });

    testWidgets('keeps its own sound and speed, and gives the player back', (
      tester,
    ) async {
      await open(tester, settings: {'clipMuted': true, 'clipSpeed': 1.5});
      expect(video.playback.muted, isTrue);
      expect(video.playback.rate, 1.5);
      await tester.tap(find.byType(BackButton));
      await _settle(tester);
      expect(video.playback.muted, isFalse);
      expect(video.playback.rate, 1);
    });

    testWidgets('fits a phone on its side', (tester) async {
      await open(tester, size: const Size(740, 360));
      expect(find.byTooltip('More options').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
