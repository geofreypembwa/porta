import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../l10n/app_localizations_en.dart';

export '../l10n/app_localizations.dart' show AppLocalizations;

final _english = AppLocalizationsEn();

extension PortaStrings on BuildContext {
  /// PORTA's words in the app's language. English where the app has not said
  /// otherwise, so a screen also stands on its own.
  AppLocalizations get strings =>
      Localizations.of<AppLocalizations>(this, AppLocalizations) ?? _english;
}
