import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/settings/settings_host.dart';
import 'package:porta/features/settings/settings_screen.dart';
import 'package:porta/l10n/app_localizations_en.dart';
import 'package:porta/shared/strings.dart';

/// Stands for a second language: a few words of its own, English for the rest.
class _Other extends AppLocalizationsEn {
  @override
  String get settingsTitle => 'Mipangilio';
  @override
  String get settingsGeneral => 'Jumla';
  @override
  String get themeSystem => 'Kama kifaa';
  @override
  String themeSummary(String theme) => 'Mandhari: $theme';
}

class _OtherDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _OtherDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async => _Other();

  @override
  bool shouldReload(_OtherDelegate old) => false;
}

void main() {
  testWidgets('the app carries its words and Flutter’s own', (tester) async {
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    expect(AppLocalizations.of(context).settingsTitle, 'Settings');
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.supportedLocales, AppLocalizations.supportedLocales);
    expect(
      app.localizationsDelegates,
      containsAll([
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ]),
    );
  });

  testWidgets('the main Settings page takes its words from the language', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: portaTheme(Brightness.light),
        localizationsDelegates: const [
          _OtherDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: PortaSettingsScreen(host: SettingsHost(library: LocalLibrary())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mipangilio'), findsOneWidget);
    expect(find.text('Jumla'), findsOneWidget);
    expect(find.text('Mandhari: Kama kifaa'), findsOneWidget);
    for (final english in ['Settings', 'General', 'Theme: Follow system']) {
      expect(find.text(english), findsNothing, reason: english);
    }
  });

  test('every string says what it is for', () {
    final arb = jsonDecode(
      File('lib/l10n/app_en.arb').readAsStringSync(),
    ) as Map<String, Object?>;
    for (final key in arb.keys.where((key) => !key.startsWith('@'))) {
      final about = (arb['@$key'] as Map?)?['description'];
      expect(about, isNotNull, reason: key);
    }
  });
}
