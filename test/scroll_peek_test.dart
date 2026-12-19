import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/brisk_artwork.dart';
import 'package:porta/shared/brisk_library.dart';
import 'package:porta/shared/scroll_peek.dart';

Widget row({required int chips, String id = 'row', double width = 300}) =>
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: 60,
            child: ScrollPeek(
              peekId: id,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < chips; i++)
                      Padding(
                        padding: const EdgeInsets.all(4),
                        child: Chip(label: Text('Chip $i')),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

ScrollPosition position(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position;

/// Pumps frame by frame, recording where the row is.
Future<List<double>> watch(WidgetTester tester, {int ms = 3500}) async {
  final seen = <double>[];
  for (var t = 0; t < ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
    seen.add(position(tester).pixels);
  }
  return seen;
}

void main() {
  setUp(() {
    ScrollPeek.enabled = true;
    ScrollPeek.reset();
  });
  tearDown(() => ScrollPeek.enabled = false);

  testWidgets('a row with hidden chips scrolls to its end and back once', (
    tester,
  ) async {
    await tester.pumpWidget(row(chips: 12));
    await tester.pump();
    final max = position(tester).maxScrollExtent;
    expect(max, greaterThan(100));
    expect(position(tester).pixels, 0);

    final seen = await watch(tester);
    expect(
      seen.reduce((a, b) => a > b ? a : b),
      closeTo(max, 1),
      reason: 'it reached the end',
    );
    expect(seen.last, 0, reason: 'and came back to the start');
    // It moved smoothly, never jumping across the row.
    for (var i = 1; i < seen.length; i++) {
      expect((seen[i] - seen[i - 1]).abs(), lessThan(max * 0.4));
    }
  });

  testWidgets('a row that fits does not move', (tester) async {
    await tester.pumpWidget(row(chips: 1));
    final seen = await watch(tester, ms: 2500);
    expect(seen.every((p) => p == 0), isTrue);
  });

  testWidgets('the same row peeks only once while PORTA runs', (tester) async {
    await tester.pumpWidget(row(chips: 12));
    await watch(tester);
    // The screen is opened again.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(row(chips: 12));
    final seen = await watch(tester);
    expect(seen.every((p) => p == 0), isTrue, reason: 'already shown');
    // A different row still peeks.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(row(chips: 12, id: 'another'));
    final other = await watch(tester);
    expect(other.any((p) => p > 50), isTrue);
  });

  testWidgets('a finger on the row stops the hint', (tester) async {
    await tester.pumpWidget(row(chips: 12));
    await tester.pump();
    // Touch it before the hint starts.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ScrollPeek)),
    );
    await gesture.up();
    final seen = await watch(tester, ms: 2500);
    expect(seen.every((p) => p == 0), isTrue);
  });

  testWidgets('with animations turned off it stays still', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: row(chips: 12),
      ),
    );
    final seen = await watch(tester, ms: 2500);
    expect(seen.every((p) => p == 0), isTrue);
  });

  testWidgets('the shared tab bar and its chips peek on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: _Tabs()));
    await tester.pump();

    final scrollables = find.byType(Scrollable);
    // The tab bar is the first horizontal scrollable.
    final tabs = tester.state<ScrollableState>(scrollables.first).position;
    expect(tabs.maxScrollExtent, greaterThan(50), reason: 'tabs are hidden');
    expect(tabs.pixels, 0);

    var furthest = 0.0;
    for (var t = 0; t < 3500; t += 50) {
      await tester.pump(const Duration(milliseconds: 50));
      furthest = furthest > tabs.pixels ? furthest : tabs.pixels;
    }
    expect(furthest, closeTo(tabs.maxScrollExtent, 1));
    expect(tabs.pixels, 0, reason: 'back at the start');
  });
}

class _Tabs extends StatefulWidget {
  const _Tabs();

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> with SingleTickerProviderStateMixin {
  static const _names = [
    'Tracks',
    'Albums',
    'Artists',
    'Playlists',
    'Genres',
    'Folders',
  ];
  late final TabController _controller = TabController(
    length: _names.length,
    vsync: this,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: BriskLibraryHeader(
      title: 'Test',
      detail: '1 track',
      artwork: BriskArtwork.audio,
      controller: _controller,
      tabs: _names,
      showBanner: false,
      collections: [
        for (var i = 0; i < 8; i++)
          ActionChip(label: Text('Chip $i'), onPressed: () {}),
      ],
    ),
  );
}
