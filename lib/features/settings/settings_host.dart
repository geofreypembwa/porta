import 'package:material_ui/material_ui.dart';

import '../library/local_library.dart';
import '../search/search_history.dart';

/// What the settings screens need from the app: the shared library, how to
/// reach Android storage settings and how to add a desktop folder.
class SettingsHost {
  const SettingsHost({
    required this.library,
    this.searchHistory,
    this.onDeviceSettings,
    this.pickFolder,
  });

  final LocalLibrary library;

  /// Recent device searches this session, or null when there is none.
  final SearchHistory? searchHistory;

  /// Opens Library & storage on Android; null elsewhere.
  final VoidCallback? onDeviceSettings;

  /// Chooses a folder on desktop; null on Android and iOS.
  final Future<String?> Function()? pickFolder;
}
