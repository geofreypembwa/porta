import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/settings/settings_search_screen.dart';

Future<void> _openSettings(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(412, 915);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(PortaApp(pickFile: () async => null));
  await tester.pumpAndSettle();
  await tester.tap(find.text('More'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Settings').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Settings').last);
  await tester.pumpAndSettle();
}

void main() {
  test('every word has to match, on the row, its page or its other words', () {
    final found = searchSettings('videos skip');
    expect(found.map((entry) => entry.label), ['Skip back']);
    expect(searchSettings('captions').single.label, 'Subtitle appearance');
    expect(searchSettings('   '), isEmpty);
    expect(searchSettings('zzz'), isEmpty);
    expect(searchSettings('captions', pages: [SettingsPage.audio]), isEmpty);
  });

  testWidgets('a result opens the page that has the row', (tester) async {
    await _openSettings(tester);
    await tester.tap(find.byTooltip('Search settings'));
    await tester.pumpAndSettle();

    for (final entry in settingsEntries) {
      await tester.enterText(find.byType(TextField), entry.label);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, entry.label).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(entry.label),
        250,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text(entry.label), findsWidgets, reason: entry.label);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings groups follow the rest of PORTA', (tester) async {
    await _openSettings(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Images'), lessThan(top('Videos')));
    expect(top('Videos'), lessThan(top('Audio')));
    expect(top('Audio'), lessThan(top('Documents')));
    await tester.scrollUntilVisible(find.text('About PORTA'), 200);
    expect(find.text('About'), findsOneWidget);
  });
}
