import 'package:material_ui/material_ui.dart';

import '../continue/continue_settings_screen.dart';
import '../../app/porta_theme.dart';
import '../audio/presentation/audio_settings_screen.dart';
import '../documents/presentation/document_settings_screen.dart';
import '../images/presentation/image_settings_screen.dart';
import '../online/online_services.dart';
import '../online/presentation/online_settings_screen.dart';
import '../video/presentation/video_settings_screen.dart';
import 'about_screen.dart';
import 'library_folders_screen.dart';
import 'privacy_screen.dart';
import 'settings_host.dart';
import 'settings_search_screen.dart';
import 'supported_formats_screen.dart';
import '../../shared/messages.dart';

/// Settings: Appearance, one page for each kind of file, Storage, Home,
/// Online, Privacy and About, and a search over all of them.
class PortaSettingsScreen extends StatelessWidget {
  const PortaSettingsScreen({super.key, required this.host});

  final SettingsHost host;

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _save(BuildContext context, Future<void> operation) async {
    try {
      await operation;
    } on Exception {
      if (context.mounted) {
        showMessage(context, 'Couldn’t save this setting. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = host.library;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          IconButton(
            tooltip: 'Search settings',
            icon: const Icon(Icons.search),
            onPressed: () => _open(context, SettingsSearchScreen(host: host)),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: library,
        builder: (context, _) => ListView(
          padding: EdgeInsets.fromLTRB(
            12,
            0,
            12,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _SettingsSection(
              title: 'Appearance',
              children: [
                RadioGroup<ThemeMode>(
                  groupValue: library.mode,
                  onChanged: (mode) {
                    if (mode != null) _save(context, library.changeTheme(mode));
                  },
                  child: const Column(
                    children: [
                      RadioListTile<ThemeMode>(
                        value: ThemeMode.system,
                        title: Text('Follow system'),
                      ),
                      RadioListTile<ThemeMode>(
                        value: ThemeMode.light,
                        title: Text('Light'),
                      ),
                      RadioListTile<ThemeMode>(
                        value: ThemeMode.dark,
                        title: Text('Dark'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            _SettingsSection(
              title: 'Library',
              children: [
                ListTile(
                  leading: const Icon(Icons.image_outlined),
                  title: const Text('Images'),
                  subtitle: const Text('Thumbnails, sorting and folders'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    ImageSettingsScreen(
                      onDeviceSettings: host.onDeviceSettings,
                      pickFolder: host.pickFolder,
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.movie_outlined),
                  title: const Text('Videos'),
                  subtitle: const Text(
                    'Playback, subtitles, gestures and watch history',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    VideoSettingsScreen(
                      onDeviceSettings: host.onDeviceSettings,
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.music_note_outlined),
                  title: const Text('Audio'),
                  subtitle: const Text(
                    'Playback, library, lyrics and listening history',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    AudioSettingsScreen(
                      onDeviceSettings: host.onDeviceSettings,
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: const Text('Documents'),
                  subtitle: const Text(
                    'Reading, saved positions and bookmarks',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(
                    context,
                    DocumentSettingsScreen(
                      onDeviceSettings: host.onDeviceSettings,
                      pickFolder: host.pickFolder,
                    ),
                  ),
                ),
              ],
            ),
            _SettingsSection(
              title: 'Storage',
              children: [
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('Library & storage'),
                  subtitle: Text(
                    host.onDeviceSettings != null
                        ? 'Storage access, scanning and excluded folders'
                        : 'Folders PORTA lists',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap:
                      host.onDeviceSettings ??
                      () => _open(context, LibraryFoldersScreen(host: host)),
                ),
                ListTile(
                  leading: const Icon(Icons.fact_check_outlined),
                  title: const Text('Supported formats'),
                  subtitle: const Text('What PORTA can open, and its limits'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(context, const SupportedFormatsScreen()),
                ),
              ],
            ),
            _SettingsSection(
              title: 'Home',
              children: [
                ListTile(
                  leading: const Icon(Icons.history_toggle_off),
                  title: const Text('Continue where you left off'),
                  subtitle: const Text('Choose where the Continue rows appear'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => ContinueSettingsScreen.open(context),
                ),
              ],
            ),
            if (OnlineScope.read(context) case final online?)
              _SettingsSection(
                title: 'Online',
                children: [
                  ListenableBuilder(
                    listenable: online.store,
                    builder: (context, _) => ListTile(
                      key: const Key('open-online'),
                      leading: const Icon(Icons.public),
                      title: const Text('Online features'),
                      subtitle: Text(
                        online.store.enabled
                            ? 'On: update checks. Lyrics, covers and subtitles are planned.'
                            : 'Off: PORTA makes no network requests.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(context, const OnlineSettingsScreen()),
                    ),
                  ),
                ],
              ),
            _SettingsSection(
              title: 'Privacy',
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.history_outlined),
                  title: const Text('Keep recent files'),
                  subtitle: const Text(
                    'Turning this off also clears recent history.',
                  ),
                  value: library.rememberRecent,
                  onChanged: (value) =>
                      _save(context, library.clearRecent(remember: value)),
                ),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Privacy & data'),
                  subtitle: const Text(
                    'Clear history, statistics, bookmarks, positions and caches',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(context, PrivacyScreen(host: host)),
                ),
              ],
            ),
            _SettingsSection(
              title: 'About',
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('About PORTA'),
                  subtitle: const Text('Version, licenses and privacy'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(context, const AboutScreen()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
        ),
        PortaCard(
          child: Column(
            children: [
              for (final (index, child) in children.indexed) ...[
                if (index > 0) const Divider(height: 1, indent: 56),
                child,
              ],
            ],
          ),
        ),
      ],
    ),
  );
}
