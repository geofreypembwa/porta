import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/continue/continue_actions.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/home/home_data.dart';
import 'package:porta/features/home/home_page.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/video_services.dart';

void main() {
  testWidgets('the hero makes way for Continue, and Storage opens the bin', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 915);
    addTearDown(tester.view.reset);
    final local = LocalLibrary();
    final audio = AudioServices.inMemory();
    final video = VideoServices.inMemory();
    final documents = DocumentServices.inMemory();
    final images = ImageServices.inMemory();
    addTearDown(() {
      local.dispose();
      video.dispose();
      documents.dispose();
      images.dispose();
    });
    var bins = 0;
    var scale = 1.0;
    Widget home() => MaterialApp(
      theme: portaTheme(Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: SingleChildScrollView(
            child: HomePage(
              desktop: false,
              opening: false,
              data: HomeData(
                library: local,
                audio: audio,
                video: video,
                documents: documents,
                images: images,
              ),
              actions: HomeActions(
                openFile: () {},
                search: () {},
                settings: () {},
                openGallery: () {},
                openCategory: (_) {},
                browseAll: () {},
                viewRecent: () {},
                openSaved: (_) {},
                fileMenu: (_) {},
                continuing: ContinueActions(
                  source: const ContinueSource(),
                  open: (_) async {},
                ),
                viewContinue: () {},
                viewFavorites: () {},
                viewCollections: () {},
                openCollection: (_) {},
                newCollection: () {},
                browseStorage: () {},
                openDownloads: () {},
                manageStorage: () {},
                openBin: () => bins++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(home());
    const explain = 'Pick up where you left off, or open something new.';
    double libraryTop() =>
        tester.getTopLeft(find.text('Explore your library')).dy;
    expect(find.text(explain), findsOneWidget);
    expect(find.text('Continue where you left off'), findsNothing);
    final before = libraryTop();

    await documents.store.savePosition(
      Uri.file('/docs/Report.pdf'),
      ReadingPosition(
        unit: PositionUnit.page,
        index: 6,
        total: 12,
        updated: DateTime.now(),
        name: 'Report.pdf',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(explain), findsNothing);
    expect(find.text('Open a file'), findsOneWidget);
    final row = tester.getTopLeft(find.text('Continue where you left off')).dy;
    expect(row, lessThan(before));

    await tester.ensureVisible(find.text('Bin'));
    await tester.tap(find.text('Bin'));
    expect(bins, 1);
    expect(tester.takeException(), isNull);

    // Narrow, with large text: headings must not run off the side.
    // Without the Continue row, whose card has its own limits.
    await documents.store.clearPositions();
    tester.view.physicalSize = const Size(320, 700);
    scale = 2;
    await tester.pumpWidget(home());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
