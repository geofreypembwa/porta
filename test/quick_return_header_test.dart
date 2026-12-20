import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/quick_return_header.dart';

Widget _page(ScrollController controller) => MaterialApp(
  home: Scaffold(
    body: CustomScrollView(
      controller: controller,
      slivers: [
        const SliverQuickReturnHeader(
          child: SizedBox(height: 60, child: Text('header')),
        ),
        SliverList.builder(
          itemCount: 100,
          itemBuilder: (_, i) => SizedBox(height: 50, child: Text('row $i')),
        ),
      ],
    ),
  ),
);

double _headerTop(WidgetTester tester) =>
    tester.getTopLeft(find.text('header')).dy;

void main() {
  testWidgets('it leaves with the list and comes back as far as the finger '
      'moves, then stays', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_page(controller));
    expect(_headerTop(tester), 0);

    controller.jumpTo(500);
    await tester.pump();
    expect(find.text('header'), findsNothing, reason: 'gone from view');

    // The finger moves the list back down by 25: the header shows 25.
    controller.jumpTo(475);
    await tester.pump();
    expect(_headerTop(tester), closeTo(-35, 0.01));
    final rowBefore = tester.getTopLeft(find.text('row 9')).dy;
    controller.jumpTo(455);
    await tester.pump();
    expect(_headerTop(tester), closeTo(-15, 0.01));
    // The rows moved by exactly the scroll, not more.
    expect(
      tester.getTopLeft(find.text('row 9')).dy - rowBefore,
      closeTo(20, 0.01),
    );

    // It stays partly shown; nothing finishes the move by itself.
    await tester.pump(const Duration(seconds: 2));
    expect(_headerTop(tester), closeTo(-15, 0.01));

    // Scrolling on towards the end hides it again as far as it goes.
    controller.jumpTo(480);
    await tester.pump();
    expect(_headerTop(tester), closeTo(-40, 0.01));

    // And at the start of the list it is simply in place.
    controller.jumpTo(0);
    await tester.pump();
    expect(_headerTop(tester), 0);
  });

  testWidgets('a long pull back shows all of it and no more', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_page(controller));
    controller.jumpTo(1000);
    await tester.pump();
    for (var offset = 1000.0; offset >= 700; offset -= 25) {
      controller.jumpTo(offset);
      await tester.pump();
    }
    expect(_headerTop(tester), 0, reason: 'fully shown, not beyond');
  });
}
