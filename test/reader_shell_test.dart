import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/viewers/reader_shell.dart';
import 'package:porta/shared/keep_awake.dart';

void main() {
  late List<bool> awake;
  late Future<void> Function(bool) real;

  setUp(() {
    awake = [];
    real = KeepAwake.apply;
    KeepAwake.apply = (on) async => awake.add(on);
  });
  tearDown(() => KeepAwake.apply = real);

  Future<void> show(
    WidgetTester tester, {
    bool pinned = false,
    bool screenReader = false,
    DocumentServices? services,
    Widget? page,
    Widget? rest,
  }) async {
    Widget home = Scaffold(
      body: ReaderShell(
        pinned: pinned,
        badge: '3 / 12',
        rest: rest,
        top: AppBar(title: const Text('Report')),
        bottom: TextButton(onPressed: () {}, child: const Text('Pages')),
        body: (context, bars) =>
            page ??
            ListView(children: [for (var i = 0; i < 60; i++) Text('line $i')]),
      ),
    );
    if (services != null) {
      home = DocumentScope(services: services, child: home);
    }
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(accessibleNavigation: screenReader),
          child: home,
        ),
      ),
    );
  }

  /// Whether the bars can be used.
  bool shown(WidgetTester tester) =>
      find.text('Pages').hitTestable().evaluate().isNotEmpty;

  Future<void> tap(WidgetTester tester) async {
    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  testWidgets('one tap hides and shows the bars, a double tap leaves them', (
    tester,
  ) async {
    await show(tester);
    expect(shown(tester), isTrue);
    expect(find.text('3 / 12'), findsNothing);
    await tap(tester);
    expect(shown(tester), isFalse);
    expect(find.text('3 / 12'), findsOneWidget);
    await tap(tester);
    expect(shown(tester), isTrue);

    await tester.tapAt(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(const Offset(400, 300));
    // Just after the first tap would have acted on its own.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('3 / 12'), findsNothing);
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
  });

  testWidgets('what rests at the bottom shows only without the bars', (
    tester,
  ) async {
    await show(tester, rest: const Text('line'));
    expect(find.text('line'), findsNothing);
    await tap(tester);
    expect(find.text('line'), findsOneWidget);
    await tap(tester);
    expect(find.text('line'), findsNothing);
  });

  testWidgets('a tap beside a small page counts too', (tester) async {
    await show(
      tester,
      page: const Center(child: SizedBox(width: 100, height: 60)),
    );
    await tap(tester);
    await tester.tapAt(const Offset(40, 300));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
    await tester.tapAt(const Offset(40, 300));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(shown(tester), isFalse);
  });

  testWidgets('they leave by themselves, but not while pinned', (tester) async {
    await show(tester);
    await tester.pump(ReaderShell.hideAfter);
    await tester.pumpAndSettle();
    expect(shown(tester), isFalse);

    await show(tester, pinned: true);
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
    await tester.pump(ReaderShell.hideAfter * 2);
    await tap(tester);
    expect(shown(tester), isTrue);
  });

  testWidgets('reading on hides them and going back shows them', (
    tester,
  ) async {
    await show(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(shown(tester), isFalse);
    await tester.drag(find.byType(ListView), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
  });

  testWidgets('they stay for a screen reader and behind an open dialog', (
    tester,
  ) async {
    await show(tester, screenReader: true);
    await tester.pump(ReaderShell.hideAfter * 2);
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
    await tap(tester);
    expect(shown(tester), isTrue);

    await show(tester);
    showDialog<void>(
      context: tester.element(find.byType(ReaderShell)),
      builder: (_) => const AlertDialog(title: Text('Menu')),
    );
    await tester.pumpAndSettle();
    await tester.pump(ReaderShell.hideAfter * 2);
    Navigator.of(tester.element(find.text('Menu'))).pop();
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
  });

  testWidgets('a screen reader gets the page between the bars', (tester) async {
    const page = ColoredBox(key: Key('page'), color: Colors.white);
    await show(tester, screenReader: true, page: page);
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byKey(const Key('page')));
    expect(box.top, tester.getRect(find.byType(AppBar)).bottom);
    expect(
      box.bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(TextButton)).top),
    );

    // Otherwise the bars lie over the page.
    await show(tester, page: page);
    await tester.pumpAndSettle();
    final full = tester.getRect(find.byKey(const Key('page')));
    expect((full.top, full.bottom), (0, 600));
  });

  testWidgets('what hangs under the top bar is part of its room', (
    tester,
  ) async {
    late EdgeInsets room;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderShell(
            top: AppBar(title: const Text('Report')),
            under: const SizedBox(height: 40),
            body: (context, bars) {
              room = bars;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(room.top, kToolbarHeight + 40);
  });

  testWidgets('the screen stays on while reading, unless switched off', (
    tester,
  ) async {
    await show(tester, services: DocumentServices.inMemory());
    expect(awake, [true]);
    await tester.pumpWidget(const SizedBox());
    expect(awake, [true, false]);

    awake.clear();
    final off = DocumentServices(store: DocumentStore()..keepScreenOn = false);
    await show(tester, services: off);
    await tester.pumpWidget(const SizedBox());
    expect(awake, isEmpty);
  });

  testWidgets('two readers release the screen only after both close', (
    tester,
  ) async {
    Widget two(bool second) => MaterialApp(
      home: Column(
        children: [
          const KeepAwake(child: SizedBox()),
          if (second) const KeepAwake(child: SizedBox()),
        ],
      ),
    );
    await tester.pumpWidget(two(true));
    await tester.pumpWidget(two(false));
    expect(awake, [true]);
    await tester.pumpWidget(const SizedBox());
    expect(awake, [true, false]);
  });
}
