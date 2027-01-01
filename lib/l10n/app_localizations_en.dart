// ignore_for_file: deprecated_member_use

// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSearch => 'Search';

  @override
  String get settingsSearchTooltip => 'Search settings';

  @override
  String get settingsGeneral => 'General';

  @override
  String get settingsMedia => 'Media';

  @override
  String get settingsFiles => 'Files';

  @override
  String get settingsConnections => 'Connections';

  @override
  String get settingsPrivacy => 'Privacy';

  @override
  String get settingsAbout => 'About';

  @override
  String get appearance => 'Appearance';

  @override
  String themeSummary(String theme) {
    return 'Theme: $theme';
  }

  @override
  String get themeSystem => 'Follow system';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get continueTitle => 'Continue where you left off';

  @override
  String get audio => 'Audio';

  @override
  String get videos => 'Videos';

  @override
  String get images => 'Images';

  @override
  String get documents => 'Documents';

  @override
  String get libraryAndStorage => 'Library & storage';

  @override
  String get bin => 'Bin';

  @override
  String get supportedFormats => 'Supported formats';

  @override
  String get onlineFeatures => 'Online features';

  @override
  String get onlineOn => 'On';

  @override
  String get onlineOff => 'Off. Nothing goes online.';

  @override
  String get historyAndData => 'History & data';

  @override
  String get historyAndDataSummary => 'Clear history and saved places';

  @override
  String get haven => 'Haven';

  @override
  String get havenSummary => 'Private files, behind a PIN';

  @override
  String get appUpdates => 'App updates';

  @override
  String versionSummary(String version) {
    return 'Version $version';
  }

  @override
  String get aboutPorta => 'About PORTA';
}
