import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/back_steps.dart';
import 'package:porta/shared/porta_page_route.dart';

/// A section as the workspaces are built: tabs of lists under [BackSteps].
class _Section extends StatefulWidget {
  const _Section({this.held});

  final ValueNotifier<bool>? held;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  late final _held = widget.held ?? ValueNotifier(false);

  @override
  Widget build(BuildContext context) => BackSteps(
    tabs: _tabs,
    child: Scaffold(
      appBar: AppBar(title: const Text('Section')),
      body: ValueListenableBuilder(
        valueListenable: _held,
        builder: (context, held, _) => BackHold(
          active: held,
          child: PopScope(
            canPop: !held,
            onPopInvokedWithResult: (popped, _) {
              if (!popped) _held.value = false;
            },
            child: TabBarView(
              controller: _tabs,
              children: [
                for (final tab in ['All', 'Slides'])
                  ListView(
                    key: PageStorageKey(tab),
                    children: [
                      for (var i = 0; i < 60; i++)
                        SizedBox(height: 56, child: Text('$tab $i')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  Future<void> open(WidgetTester tester, Widget section) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                Navigator.of(context)
                    .push<void>(MaterialPageRoute(builder: (_) => section)),
            child: const Text('Home'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('Back goes to the top, then the first tab, then leaves', (
    tester,
  ) async {
    await open(tester, const _Section());
    await tester.fling(find.text('All 1'), const Offset(-600, 0), 1000);
    await tester.pumpAndSettle();
    await tester.drag(find.text('Slides 5'), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Slides 0'), findsNothing);

    await back(tester);
    expect(find.text('Slides 0'), findsOneWidget, reason: 'top first');
    await back(tester);
    expect(find.text('All 0'), findsOneWidget, reason: 'then the first tab');
    await back(tester);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Section'), findsNothing);
  });

  testWidgets('a selection closes before the list moves', (tester) async {
    final held = ValueNotifier(false);
    await open(tester, _Section(held: held));
    await tester.drag(find.text('All 5'), const Offset(0, -900));
    await tester.pumpAndSettle();
    held.value = true;
    await tester.pumpAndSettle();

    await back(tester);
    expect(held.value, isFalse);
    expect(find.text('All 0'), findsNothing, reason: 'still scrolled');
    await back(tester);
    expect(find.text('All 0'), findsOneWidget);
    await back(tester);
    expect(find.text('Section'), findsNothing);
  });

  test('screens on top move as every other screen does', () {
    expect(
      PortaPageRoute<void>(builder: (_) => const SizedBox()),
      isA<MaterialPageRoute<void>>(),
    );
  });
}
