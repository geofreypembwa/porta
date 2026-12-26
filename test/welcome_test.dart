import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/welcome_screen.dart';

void main() {
  for (final asks in [true, false]) {
    testWidgets(
      asks
          ? 'says the file access question follows'
          : 'says nothing of a question that will not come',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: WelcomeScreen(onStart: (_) {}, asksForFiles: asks),
          ),
        );
        expect(
          find.textContaining('may ask to find the files'),
          asks ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining('cover art'), findsNothing);
      },
    );
  }
}
