import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/images/data/image_store.dart';
import 'package:porta/features/images/domain/image_groups.dart';
import 'package:porta/features/images/domain/image_item.dart';
import 'package:porta/features/media/camera_folder.dart';
import 'package:porta/shared/cover_card.dart';
import 'package:porta/shared/picture_timeline.dart';

Uri _uri(int i) => Uri.parse('file:///p/$i.jpg');

ImageItem _image(String path, {int size = 1000, DateTime? modified}) =>
    ImageItem(
      reference: Uri.file(path),
      details: FileDetails(name: path.split('/').last, byteLength: size),
      folder: path.substring(0, path.lastIndexOf('/')),
      modified: modified,
    );

void main() {
  group('selecting by dragging', () {
    late PictureSelection selection;
    late List<PictureSection<int>> sections;
    late int opened;
    late StateSetter rebuild;

    // 400 wide at the largest size: three pictures of 132 to a row.
    Future<void> show(WidgetTester tester, {int count = 300}) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      selection = PictureSelection();
      opened = 0;
      sections = [
        (title: 'First', items: [0, 1, 2, 3]),
        (title: 'Second', items: [for (var i = 4; i < count; i++) i]),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return PictureTimeline<int>(
                  sections: sections,
                  referenceOf: _uri,
                  placeOf: (i) => 'place $i',
                  density: 0,
                  onDensity: (_) {},
                  selection: selection,
                  onRefresh: () async {},
                  header: const SizedBox(height: 50),
                  cell: (i, size) => PictureCell(
                    reference: _uri(i),
                    label: 'picture $i',
                    size: size,
                    cover: const ColoredBox(color: Colors.grey),
                    selection: selection,
                    onOpen: () => opened++,
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Offset at(WidgetTester tester, int i) =>
        tester.getCenter(find.bySemanticsLabel('picture $i'));
    Set<Uri> uris(Iterable<int> all) => {for (final i in all) _uri(i)};
    double scrolled(WidgetTester tester) => tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;

    Future<TestGesture> hold(WidgetTester tester, int i) async {
      final finger = await tester.startGesture(at(tester, i));
      await tester.pump(const Duration(milliseconds: 600));
      return finger;
    }

    testWidgets('takes everything on the way, over headings, and gives back '
        'what is passed again', (tester) async {
      await show(tester);
      final finger = await hold(tester, 1);
      expect(selection.value, uris([1]));
      await finger.moveTo(at(tester, 8));
      await tester.pump();
      expect(selection.value, uris([1, 2, 3, 4, 5, 6, 7, 8]));
      await finger.moveTo(at(tester, 2));
      await tester.pump();
      expect(selection.value, uris([1, 2]));
      await finger.moveTo(at(tester, 0));
      await tester.pump();
      expect(selection.value, uris([0, 1]));
      await finger.up();
      await tester.pumpAndSettle();
      expect(selection.value, uris([0, 1]));
      expect(opened, 0);
      expect(scrolled(tester), 0, reason: 'the list stays while selecting');
    });

    testWidgets('adds to what was selected, or takes away when it starts on '
        'a selected picture', (tester) async {
      await show(tester);
      selection.value = uris([0, 5, 6, 7]);
      await tester.pump();
      var finger = await hold(tester, 2);
      await finger.moveTo(at(tester, 3));
      await finger.up();
      await tester.pump();
      expect(selection.value, uris([0, 2, 3, 5, 6, 7]));

      finger = await hold(tester, 6);
      await finger.moveTo(at(tester, 3));
      await finger.up();
      await tester.pump();
      expect(selection.value, uris([0, 2, 7]));
    });

    testWidgets('near the edge the list moves along, and stops with the '
        'finger', (tester) async {
      await show(tester);
      final finger = await hold(tester, 4);
      await finger.moveTo(const Offset(200, 795));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final reached = scrolled(tester);
      expect(reached, greaterThan(500));
      expect(selection.value!.length, greaterThan(24));
      final numbers = [
        for (final uri in selection.value!)
          int.parse(uri.pathSegments.last.split('.').first),
      ]..sort();
      expect(numbers.first, 4);
      expect(numbers.last - 4 + 1, numbers.length, reason: 'without gaps');
      await finger.up();
      await tester.pumpAndSettle();
      expect(scrolled(tester), reached);
    });

    testWidgets('a list that changes under the finger keeps what is '
        'selected and goes no further', (tester) async {
      await show(tester);
      final finger = await hold(tester, 1);
      await finger.moveTo(at(tester, 2));
      rebuild(
        () => sections = [
          (title: 'New', items: [900, 901, 902]),
          ...sections,
        ],
      );
      await tester.pump();
      await finger.moveTo(const Offset(200, 600));
      await tester.pump();
      expect(selection.value, uris([1, 2]));
      await finger.up();
      expect(tester.takeException(), isNull);
    });

    testWidgets('holding a heading or empty space selects nothing', (
      tester,
    ) async {
      await show(tester);
      await tester.longPress(find.text('Second'));
      // Beside picture 3, the only one on its row.
      await tester.longPressAt(at(tester, 3) + const Offset(140, 0));
      await tester.pump();
      expect(selection.active, isFalse);
    });

    testWidgets('a screen reader can select one picture', (tester) async {
      await show(tester);
      final handle = tester.ensureSemantics();
      tester.semantics.longPress(find.semantics.byLabel('picture 2'));
      await tester.pump();
      expect(selection.value, uris([2]));
      handle.dispose();
    });

    testWidgets('pictures without a heading start at the top', (tester) async {
      await show(tester);
      rebuild(
        () => sections = [
          (title: null, items: [7, 8]),
        ],
      );
      await tester.pump();
      expect(tester.getTopLeft(find.bySemanticsLabel('picture 7')).dy, 50);
    });
  });

  group('folders', () {
    test('the usual ones first, then by name, with the newest as cover', () {
      const root = '/storage/emulated/0';
      final folders = imageFolders([
        _image('$root/Zebra/a.png'),
        _image('$root/Art/a.png'),
        _image('$root/Download/a.png'),
        _image('$root/WhatsApp/Media/WhatsApp Images/a.png'),
        _image('$root/DCIM/Screenshots/a.png'),
        _image('$root/DCIM/Camera/old.jpg', modified: DateTime(2024)),
        _image('$root/DCIM/Camera/new.jpg', modified: DateTime(2026)),
        _image('$root/DCIM/Camera/undated.jpg'),
      ]);
      expect(
        [for (final folder in folders) folder.name],
        [
          'Camera',
          'Screenshots',
          'WhatsApp Images',
          'Download',
          'Art',
          'Zebra',
        ],
      );
      expect(folders.first.count, 3);
      expect(folders.first.cover.name, 'new.jpg');
      expect(folders.every((folder) => folder.within == null), isTrue);
    });

    test('folders with the same name say where they are', () {
      final folders = imageFolders([
        _image('/card/Trips/Images/a.png'),
        _image('/card/Work/images/a.png'),
        _image('/card/Other/a.png'),
      ]);
      expect(
        [for (final f in folders) (f.name, f.within)],
        [('Images', 'Trips'), ('images', 'Work'), ('Other', null)],
      );
    });
  });

  test('quick filters go by folder, name, type and size', () {
    List<ImageKind> kinds(ImageItem item) => [
      for (final kind in ImageKind.values)
        if (kind.includes(item)) kind,
    ];
    expect(kinds(_image('/s/DCIM/Camera/a.jpg')), [ImageKind.camera]);
    expect(kinds(_image('/s/Pictures/Screenshots/a.png')), [
      ImageKind.screenshots,
    ]);
    expect(kinds(_image('/s/DCIM/Camera/Screenshot_20261224.png')), [
      ImageKind.screenshots,
    ]);
    expect(kinds(_image('/s/Download/a.GIF')), [ImageKind.gifs]);
    expect(kinds(_image('/s/Art/a.png', size: 10 * 1024 * 1024)), [
      ImageKind.large,
    ]);
    expect(kinds(_image('/s/Art/a.png', size: 10 * 1024 * 1024 - 1)), isEmpty);
    expect(isScreenshot('sunscreen.jpg', '/s/Art'), isFalse);
  });

  test('the picture size is remembered within its limits, and reset', () async {
    final store = ImageStore();
    expect(store.density, 0);
    await store.setDensity(9);
    expect(store.density, 2);
    await store.setDensity(-1);
    expect(store.density, 0);
    await store.setDensity(1);
    await store.resetPreferences();
    expect(store.density, 0);
  });

  testWidgets('cover cards fit narrow, wide and large-text screens', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (final (size, scale) in [
      (const Size(320, 640), 1.0),
      (const Size(412, 892), 2.0),
      (const Size(892, 412), 1.3),
      (const Size(1600, 900), 1.0),
    ]) {
      tester.view.physicalSize = size;
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: CoverGrid(
                itemCount: 9,
                itemBuilder: (_, i) => CoverCard(
                  title: 'A folder with a rather long name $i',
                  detail: '12 images · in Pictures',
                  icon: Icons.folder_outlined,
                  onTap: () => tapped++,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: '$size at $scale');
      await tester.tap(find.byType(CoverCard).first);
      expect(tapped, 1);
    }
  });
}
