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

  testWidgets('at twice the text size no name is broken in two', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    Size label(String text) => tester.getSize(
      find.descendant(of: find.byType(PortaSidebar), matching: find.text(text)),
    );
    final oneLine = label('Home').height;
    for (final text in ['Documents', 'Settings', 'PORTA']) {
      expect(label(text).height, lessThan(oneLine * 1.6), reason: text);
    }
  });
}
