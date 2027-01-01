import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/presentation/video_common.dart';
import 'package:porta/features/video/presentation/video_workspace.dart';
import 'package:porta/features/video/video_services.dart';
import 'package:porta/shared/cover_card.dart';
import 'package:porta/shared/folder_card.dart';

Future<void> _card(WidgetTester tester, FolderCard card) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: card.grid
          ? SizedBox(width: 200, height: 260, child: card)
          : Column(children: [card]),
    ),
  ),
);

void main() {
  test('a size is shown only when every file has one', () {
    expect(folderDetail('2 files', [1024, 1024]), '2 files · 2.0 KB');
    expect(folderDetail('2 files', [1024, null]), '2 files');
    expect(folderDetail('2 files', [null, 1024]), '2 files');
  });

  test('only names that two folders have need saying where', () {
    expect(sharedFolderNames(['Trips', 'Cats', 'trips']), {'trips'});
    expect(sharedFolderNames(['Trips', 'Cats']), isEmpty);
  });

  testWidgets('a card has no arrow, and a pin when pinned', (tester) async {
    await _card(
      tester,
      FolderCard(
        name: 'Trips',
        detail: '2 videos',
        where: '/v/Trips',
        pinned: true,
        onTap: () {},
      ),
    );
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.text('/v/Trips'), findsOneWidget);
    expect(find.byIcon(Icons.folder_outlined), findsOneWidget);
    await _card(
      tester,
      FolderCard(name: 'Trips', detail: '2 videos', onTap: () {}),
    );
    expect(find.byIcon(Icons.push_pin), findsNothing);
  });

  testWidgets('in a grid the place comes first, where it is not cut off', (
    tester,
  ) async {
    await _card(
      tester,
      FolderCard(
        name: 'Camera',
        detail: '2 images',
        where: 'in DCIM',
        grid: true,
        pinned: true,
        onTap: () {},
      ),
    );
    expect(
      tester.widget<CoverCard>(find.byType(CoverCard)).detail,
      'in DCIM · 2 images',
    );
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
  });

  testWidgets('Videos shows folders as cards with a cover, count and size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final temp = Directory.systemTemp.createTempSync('porta-cards-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final root = '${temp.path}/Holiday';
    final video = VideoServices.inMemory();
    final library = video.library(library: LocalLibrary());
    await tester.runAsync(() async {
      for (final (name, bytes) in [
        ('Trips/a.mp4', 10),
        ('Trips/b.mp4', 20),
        ('Cats/c.mp4', 5),
      ]) {
        File('$root/$name')
          ..createSync(recursive: true)
          ..writeAsBytesSync(List.filled(bytes, 0));
      }
      await video.store.addVideoFolder(root);
      await video.store.setFolderPinned('$root/Trips', true);
      await library.reload();
    });
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: const MaterialApp(home: VideoWorkspaceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(Tab, 'Folders'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Folders'));
    await tester.pumpAndSettle();

    final card = find.byType(FolderCard);
    expect(card, findsOneWidget);
    expect(find.text('3 videos · 35 bytes'), findsOneWidget);
    // The tab already says Folders.
    expect(find.text('Folders'), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.byType(VideoThumbnail)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.byIcon(Icons.chevron_right)),
      findsNothing,
    );

    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    // The pinned folder and the storage it is on, neither saying its path.
    expect(find.byType(FolderCard), findsNWidgets(2));
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(find.text('2 videos · 30 bytes'), findsOneWidget);
    expect(
      tester
          .widgetList<FolderCard>(find.byType(FolderCard))
          .map((card) => card.where),
      everyElement(isNull),
    );

    // An added folder's storage is named after where it is.
    await tester.tap(find.text(library.folders.single.name));
    await tester.pumpAndSettle();
    expect(find.text('1 video · 5 bytes'), findsOneWidget);
    expect(find.text('2 videos · 30 bytes'), findsOneWidget);
    await tester.runAsync(() => video.store.setGrid('folders', true));
    await tester.pumpAndSettle();
    expect(find.byType(CoverCard), findsNWidgets(2));
    expect(find.byTooltip('Options for Cats'), findsOneWidget);
  });
}
