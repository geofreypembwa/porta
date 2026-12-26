import 'package:material_ui/material_ui.dart';

import '../audio/presentation/audio_settings_screen.dart';
import '../continue/continue_settings_screen.dart';
import '../documents/presentation/document_settings_screen.dart';
import '../images/presentation/image_settings_screen.dart';
import '../online/online_services.dart';
import '../online/presentation/online_settings_screen.dart';
import '../video/presentation/video_settings_screen.dart';
import 'about_screen.dart';
import 'library_folders_screen.dart';
import 'privacy_screen.dart';
import 'settings_host.dart';
import 'supported_formats_screen.dart';

/// The pages a setting can be on.
enum SettingsPage {
  library('Library & storage'),
  formats('Supported formats'),
  images('Images'),
  videos('Videos'),
  audio('Audio'),
  documents('Documents'),
  continuing('Continue where you left off'),
  online('Online features'),
  privacy('Privacy & data'),
  about('About PORTA');

  const SettingsPage(this.label);

  final String label;
}

/// One thing that can be searched for: a page, or a row as that page words
/// it, with other words a person might use for it.
typedef SettingsEntry = ({String label, SettingsPage page, String words});

/// Rows every device shows, so a result never leads to a page without it.
/// `settings_search_test.dart` opens each page and looks for its rows.
const settingsEntries = <SettingsEntry>[
  (
    label: 'Reset sort and view choices',
    page: SettingsPage.images,
    words: 'pictures photos order grid',
  ),
  (
    label: 'Countdown before the next video',
    page: SettingsPage.videos,
    words: 'autoplay next episode',
  ),
  (label: 'Skip back', page: SettingsPage.videos, words: 'seek rewind'),
  (
    label: 'Hide controls after',
    page: SettingsPage.videos,
    words: 'player buttons timeout',
  ),
  (label: 'Pinch to zoom', page: SettingsPage.videos, words: 'gesture'),
  (
    label: 'Video decoding',
    page: SettingsPage.videos,
    words: 'hardware software decoder',
  ),
  (
    label: 'Subtitle appearance',
    page: SettingsPage.videos,
    words: 'captions size color style',
  ),
  (
    label: 'Preferred audio language',
    page: SettingsPage.videos,
    words: 'track dub',
  ),
  (
    label: 'Default playback speed',
    page: SettingsPage.audio,
    words: 'rate faster slower',
  ),
  (label: 'Skip forward', page: SettingsPage.audio, words: 'seek'),
  (label: 'Crossfade tracks', page: SettingsPage.audio, words: 'blend'),
  (label: 'Gapless playback', page: SettingsPage.audio, words: 'albums'),
  (label: 'Lyrics text', page: SettingsPage.audio, words: 'size words'),
  (
    label: 'When a document has a saved position',
    page: SettingsPage.documents,
    words: 'resume continue page',
  ),
  (
    label: 'Keep screen on',
    page: SettingsPage.documents,
    words: 'awake sleep reading',
  ),
  (
    label: 'Show previews',
    page: SettingsPage.documents,
    words: 'thumbnails first page',
  ),
  (
    label: 'Clear bookmarks',
    page: SettingsPage.documents,
    words: 'delete data',
  ),
];

/// Pages and rows matching every word of [query].
List<SettingsEntry> searchSettings(
  String query, {
  Iterable<SettingsPage> pages = SettingsPage.values,
}) {
  final terms = query.toLowerCase().split(' ').where((t) => t.isNotEmpty);
  if (terms.isEmpty) return const [];
  final all = [
    for (final page in pages) (label: page.label, page: page, words: ''),
    ...settingsEntries.where((entry) => pages.contains(entry.page)),
  ];
  return [
    for (final entry in all)
      if (terms.every(
        '${entry.label} ${entry.page.label} ${entry.words}'
            .toLowerCase()
            .contains,
      ))
        entry,
  ];
}

class SettingsSearchScreen extends StatefulWidget {
  const SettingsSearchScreen({super.key, required this.host});

  final SettingsHost host;

  @override
  State<SettingsSearchScreen> createState() => _SettingsSearchScreenState();
}

class _SettingsSearchScreenState extends State<SettingsSearchScreen> {
  String _query = '';

  void _open(SettingsPage page) {
    final host = widget.host;
    if (page == SettingsPage.library && host.onDeviceSettings != null) {
      host.onDeviceSettings!();
      return;
    }
    if (page == SettingsPage.continuing) {
      ContinueSettingsScreen.open(context);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => switch (page) {
          SettingsPage.library => LibraryFoldersScreen(host: host),
          SettingsPage.formats => const SupportedFormatsScreen(),
          SettingsPage.images => ImageSettingsScreen(
            onDeviceSettings: host.onDeviceSettings,
            pickFolder: host.pickFolder,
          ),
          SettingsPage.videos => VideoSettingsScreen(
            onDeviceSettings: host.onDeviceSettings,
          ),
          SettingsPage.audio => AudioSettingsScreen(
            onDeviceSettings: host.onDeviceSettings,
          ),
          SettingsPage.documents => DocumentSettingsScreen(
            onDeviceSettings: host.onDeviceSettings,
            pickFolder: host.pickFolder,
          ),
          SettingsPage.online => const OnlineSettingsScreen(),
          SettingsPage.privacy => PrivacyScreen(host: host),
          SettingsPage.continuing || SettingsPage.about => const AboutScreen(),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final results = searchSettings(
      _query,
      pages: [
        for (final page in SettingsPage.values)
          if (page != SettingsPage.online || OnlineScope.read(context) != null)
            page,
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Search settings',
            border: InputBorder.none,
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
      ),
      body: results.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _query.trim().isEmpty
                    ? 'Type the name of a setting.'
                    : 'No setting matches.',
              ),
            )
          : ListView(
              padding: EdgeInsets.only(
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                for (final entry in results)
                  ListTile(
                    title: Text(entry.label),
                    subtitle: entry.label == entry.page.label
                        ? null
                        : Text(entry.page.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(entry.page),
                  ),
              ],
            ),
    );
  }
}
