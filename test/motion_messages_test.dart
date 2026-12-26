import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/messages.dart';
import 'package:porta/shared/porta_motion.dart';

void main() {
  testWidgets('a message with a button goes away by itself', (tester) async {
    var undone = 0;
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    offerMessage(context, 'Removed', action: 'Undo', onPressed: () => undone++);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    offerMessage(context, 'Removed', action: 'Undo', onPressed: () => undone++);
    await tester.pumpAndSettle();
    await tester.pump(offerDuration);
    await tester.pumpAndSettle();
    expect(find.text('Removed'), findsNothing);
  });

  testWidgets('nothing moves when less motion is asked for', (tester) async {
    for (final still in [false, true]) {
      late Duration given;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Builder(
            builder: (context) {
              given = PortaMotion.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(given, still ? Duration.zero : PortaMotion.standard);
    }
  });
}
