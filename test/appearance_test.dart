import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/settings/appearance_screen.dart';

void main() {
  test('the accent and the black background are saved', () async {
    final folder = await Directory.systemTemp.createTemp('porta_look');
    addTearDown(() => folder.delete(recursive: true));
    Future<File> file() async => File('${folder.path}/library.json');

    final first = LocalLibrary(locate: file);
    await first.load();
    expect(first.look, portaDefaultLook);
    await first.changeAccent(PortaAccent.teal);
    await first.changeBlack(true);

    final second = LocalLibrary(locate: file);
    await second.load();
    expect(second.look, (accent: PortaAccent.teal, black: true));
  });

  testWidgets('a choice in Appearance changes the app at once', (tester) async {
    final library = LocalLibrary();
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, library: library),
    );
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AppearanceScreen(library: library),
          ),
        )
        .ignore();
    await tester.pumpAndSettle();
    ThemeData theme() => Theme.of(tester.element(find.text('Accent colour')));

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(theme().brightness, Brightness.dark);
    expect(theme().colorScheme.primary, portaEmber);

    await tester.tap(find.byKey(const ValueKey('accent-blue')));
    await tester.pumpAndSettle();
    expect(theme().colorScheme.primary, PortaAccent.blue.dark);

    await tester.tap(find.text('Black background'));
    await tester.pumpAndSettle();
    expect(theme().scaffoldBackgroundColor, const Color(0xFF000000));

    // Light keeps the accent, in its own shade, and is not black.
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(theme().colorScheme.primary, PortaAccent.blue.light);
    expect(theme().scaffoldBackgroundColor, PortaPalette.light.background);
    // Screens that stay dark follow both choices.
    final context = tester.element(find.text('Accent colour'));
    expect(portaDarkOf(context).colorScheme.primary, PortaAccent.blue.dark);
    expect(
      portaDarkOf(context).scaffoldBackgroundColor,
      const Color(0xFF000000),
    );
    expect(portaAccentOnDark(context), PortaAccent.blue.dark);
  });
}
