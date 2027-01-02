import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/data/video_library.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/clips_view.dart';
import 'package:porta/features/video/presentation/video_settings_screen.dart';
import 'package:porta/features/video/presentation/video_tools.dart';
import 'package:porta/features/video/video_services.dart';
import 'package:porta/shared/file_labels.dart';

// Windows writes paths with `\`. A `\` is also a legal character in a Linux
// file name, so these check the same code here and on Windows itself.

void main() {
  test('what lies inside a folder, with either separator', () {
    expect(isInFolder(r'C:\Videos\Private\a.mp4', r'C:\Videos\Private'), true);
    expect(isInFolder(r'C:\Videos\Private', r'C:\Videos\Private'), true);
    expect(isInFolder(r'C:\a.mp4', r'C:\'), true);
    expect(isInFolder('/v/private/a.mp4', '/v/private'), true);
    expect(isInFolder('/v/a.mp4', '/'), true);
    expect(
      isInFolder(r'C:\Videos\Private 2\a.mp4', r'C:\Videos\Private'),
      false,
    );
    expect(isInFolder('/v/private 2/a.mp4', '/v/private'), false);
    expect(isInFolder(r'C:\Videos', r'C:\Videos\Private'), false);
  });

  test('a hidden folder is left out of Videos', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final root = Directory.systemTemp.createTempSync('porta-paths-');
    addTearDown(() => root.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    // On Windows the `\` makes a folder; on Linux it is part of the name.
    for (final name in ['a.mp4', r'Private\b.mp4']) {
      File('${root.path}$sep$name').createSync(recursive: true);
    }
    final store = VideoStore();
    await store.addVideoFolder(root.path);
    final library = VideoLibrary(
      store: store,
      library: LocalLibrary(),
      platform: VideoPlatform(android: false),
      readDesktopInfo: (_) async => null,
    );
    addTearDown(library.dispose);
    await library.reload();
    expect(library.items, hasLength(2));
    await store.setFolderHidden('${root.path}${sep}Private', true);
    await library.reload();
    expect([for (final item in library.items) item.filename], ['a.mp4']);
  });

  test('Kids view holds the videos of a chosen folder', () async {
    final sep = Platform.pathSeparator;
    final folder = '${sep}v${sep}Kids';
    final video = VideoServices.inMemory();
    await video.store.setKidsFolder(folder, true);
    final inside = _video('$folder\\a.mp4');
    expect(kidsItems(video, [inside, _video('${folder}2${sep}b.mp4')]), [
      inside,
    ]);
  });

  Future<VideoServices> show(
    WidgetTester tester,
    Widget page, {
    Future<void> Function(VideoServices video)? prepare,
  }) async {
    final video = VideoServices.inMemory()..library(library: LocalLibrary());
    await prepare?.call(video);
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();
    return video;
  }

  testWidgets('Videos settings names a hidden Windows folder', (tester) async {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(
      tester,
      const VideoSettingsScreen(),
      prepare: (video) =>
          video.store.setFolderHidden(r'C:\Users\me\Videos\Private', true),
    );
    expect(find.text('Hidden folder: Private'), findsOneWidget);
  });

  testWidgets('Kids view names a chosen Windows folder', (tester) async {
    await show(
      tester,
      const KidsSetupScreen(),
      prepare: (video) =>
          video.store.setKidsFolder(r'C:\Users\me\Videos\Cartoons', true),
    );
    expect(find.text('Cartoons'), findsOneWidget);
  });

  /// Real files, each in a folder Videos looks through. On Linux a `\` in
  /// [names] is part of the folder's name; on Windows it makes two folders.
  Future<VideoServices> withFiles(
    WidgetTester tester,
    List<String> folders,
  ) async {
    final root = Directory.systemTemp.createTempSync('porta-paths-');
    final sep = Platform.pathSeparator;
    final video = VideoServices.inMemory();
    addTearDown(() {
      video.dispose();
      root.deleteSync(recursive: true);
    });
    final videos = video.library(library: LocalLibrary());
    await tester.runAsync(() async {
      for (final name in folders) {
        final file = File('${root.path}$sep$name${sep}one.mp4')
          ..createSync(recursive: true);
        await video.store.addVideoFolder(file.parent.path);
      }
      await videos.reload();
      while (videos.readingDetails) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    });
    expect(videos.items, hasLength(folders.length));
    return video;
  }

  testWidgets('Clips names folders, not whole Windows paths', (tester) async {
    final video = await withFiles(tester, [r'a\Trips', r'a\Cats']);
    for (final item in video.loadedLibrary!.items) {
      video.store.setClip(item.reference, true);
    }
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: const MaterialApp(home: Scaffold(body: ClipsView())),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('All folders'));
    await tester.pumpAndSettle();
    expect(find.text('Trips'), findsOneWidget);
    expect(find.text('Cats'), findsOneWidget);
  });

  testWidgets('Clean up videos names a folder, not a whole Windows path', (
    tester,
  ) async {
    final video = await withFiles(tester, [r'a\Holidays']);
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: const MaterialApp(home: VideoCleanupScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Holidays'), findsOneWidget);
  });
}

VideoItem _video(String path) => VideoItem(
  reference: Uri.file(path),
  details: const FileDetails(name: 'a.mp4'),
);
