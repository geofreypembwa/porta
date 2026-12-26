import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/home/porta_sidebar.dart';

void main() {
  testWidgets('a 720 high window keeps every section in sight and in reach', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    Finder row(String label) => find.descendant(
      of: find.byType(PortaSidebar),
      matching: find.widgetWithText(ListTile, label),
    );
    final settings = tester.getRect(row('Settings'));
    expect(tester.getRect(row('Bin')).bottom, lessThanOrEqualTo(settings.top));
    for (final label in [
      'Search',
      'Favorites',
      'My collections',
      'Clean up',
      'Bin',
      'Settings',
    ]) {
      await tester.tap(row(label));
      await tester.pumpAndSettle();
      expect(find.byType(PortaSidebar), findsOneWidget, reason: label);
      expect(tester.widget<ListTile>(row(label)).selected, isTrue);
    }
    expect(tester.takeException(), isNull);
  });
}
