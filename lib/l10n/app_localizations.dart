// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// Title of the Settings page
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// The search row at the top of Settings
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get settingsSearch;

  /// Tooltip of the search row in Settings
  ///
  /// In en, this message translates to:
  /// **'Search settings'**
  String get settingsSearchTooltip;

  /// Settings heading
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get settingsGeneral;

  /// Settings heading
  ///
  /// In en, this message translates to:
  /// **'Media'**
  String get settingsMedia;

  /// Settings heading
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get settingsFiles;

  /// Settings heading
  ///
  /// In en, this message translates to:
  /// **'Connections'**
  String get settingsConnections;

  /// Settings heading
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get settingsPrivacy;

  /// Settings heading
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get settingsAbout;

  /// Settings row: theme and colours
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// Under Appearance: the theme in use
  ///
  /// In en, this message translates to:
  /// **'Theme: {theme}'**
  String themeSummary(String theme);

  /// Theme that follows the device
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get themeSystem;

  /// Light theme
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// Dark theme
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// Settings row
  ///
  /// In en, this message translates to:
  /// **'Continue where you left off'**
  String get continueTitle;

  /// Settings row for sound files
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get audio;

  /// Settings row for videos
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get videos;

  /// Settings row for pictures
  ///
  /// In en, this message translates to:
  /// **'Images'**
  String get images;

  /// Settings row for documents
  ///
  /// In en, this message translates to:
  /// **'Documents'**
  String get documents;

  /// Settings row: folders and storage access
  ///
  /// In en, this message translates to:
  /// **'Library & storage'**
  String get libraryAndStorage;

  /// Settings row: deleted files
  ///
  /// In en, this message translates to:
  /// **'Bin'**
  String get bin;

  /// Settings row: what PORTA can open
  ///
  /// In en, this message translates to:
  /// **'Supported formats'**
  String get supportedFormats;

  /// Settings row
  ///
  /// In en, this message translates to:
  /// **'Online features'**
  String get onlineFeatures;

  /// Online features are switched on
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get onlineOn;

  /// Online features are switched off
  ///
  /// In en, this message translates to:
  /// **'Off. Nothing goes online.'**
  String get onlineOff;

  /// Settings row
  ///
  /// In en, this message translates to:
  /// **'History & data'**
  String get historyAndData;

  /// Under History & data
  ///
  /// In en, this message translates to:
  /// **'Clear history and saved places'**
  String get historyAndDataSummary;

  /// Name of the locked place for private files
  ///
  /// In en, this message translates to:
  /// **'Haven'**
  String get haven;

  /// Under Haven
  ///
  /// In en, this message translates to:
  /// **'Private files, behind a PIN'**
  String get havenSummary;

  /// Settings row
  ///
  /// In en, this message translates to:
  /// **'App updates'**
  String get appUpdates;

  /// Under App updates: the version in use
  ///
  /// In en, this message translates to:
  /// **'Version {version}'**
  String versionSummary(String version);

  /// Settings row
  ///
  /// In en, this message translates to:
  /// **'About PORTA'**
  String get aboutPorta;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
