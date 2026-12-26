import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';

/// Screens on a narrow phone with text twice as large. Only the layouts named
/// here are held to it so far; add a screen as it is made to fit.
void main() {
  for (final (place, file) in const [
    ('Recent', 'browse_page.dart'),
    ('Audio', 'audio_workspace.dart'),
  ]) {
    testWidgets('$place fits text twice as large', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final faults = <String>[];
      final report = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.toString().contains(file)) {
          faults.add('${details.exception}'.split('\n').first);
        }
      };
      addTearDown(() => FlutterError.onError = report);
      await tester.pumpWidget(PortaApp(pickFile: () async => null));
      await tester.pumpAndSettle();
      final entry = find.text(place).last;
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry, warnIfMissed: false);
      await tester.pumpAndSettle();
      FlutterError.onError = report;
      expect(faults, isEmpty);
    });
  }
}
