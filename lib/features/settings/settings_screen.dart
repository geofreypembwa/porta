import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../../shared/messages.dart';
import '../audio/audio_services.dart';
import '../audio/presentation/audio_settings_screen.dart';
import '../bin/bin_screen.dart';
import '../continue/continue_settings_screen.dart';
import '../documents/presentation/document_settings_screen.dart';
import '../haven/haven_scope.dart';
import '../haven/haven_screen.dart';
import '../images/presentation/image_settings_screen.dart';
import '../library/local_library.dart';
import '../online/online_services.dart';
import '../online/presentation/online_settings_screen.dart';
import '../video/presentation/video_settings_screen.dart';
import 'about_screen.dart';
import 'library_folders_screen.dart';
import 'privacy_screen.dart';
import 'settings_host.dart';
import 'settings_search_screen.dart';
import 'supported_formats_screen.dart';

const _themes = {
  ThemeMode.system: 'Follow system',
  ThemeMode.light: 'Light',
  ThemeMode.dark: 'Dark',
};

/// Asks which theme to use, and keeps the answer.
Future<void> chooseTheme(BuildContext context, LocalLibrary library) async {
  final chosen = await showDialog<ThemeMode>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: const Text('Theme'),
      children: [
        RadioGroup<ThemeMode>(
          groupValue: library.mode,
          onChanged: (mode) => Navigator.pop(dialog, mode),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final MapEntry(:key, :value) in _themes.entries)
                RadioListTile<ThemeMode>(value: key, title: Text(value)),
            ],
          ),
        ),
      ],
    ),
  );
  if (chosen == null) return;
  try {
    await library.changeTheme(chosen);
  } on Exception {
    if (context.mounted) {
      showMessage(context, 'Couldn’t save this setting. Try again.');
    }
  }
}

/// Settings: a search, then General, one page for each kind of file, Files,
/// Connections, Privacy and About. Things changed often stay in the players;
/// these are the defaults.
class PortaSettingsScreen extends StatelessWidget {
  const PortaSettingsScreen({super.key, required this.host});

  final SettingsHost host;

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Widget _row(
    BuildContext context, {
    Key? key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) => ListTile(
    key: key,
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final library = host.library;
    final online = OnlineScope.read(context);
    final haven = HavenScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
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
            Tooltip(
              message: 'Search settings',
              child: PortaCard(
                child: ListTile(
                  leading: const Icon(Icons.search),
                  title: const Text('Search'),
                  onTap: () => _open(context, SettingsSearchScreen(host: host)),
                ),
              ),
            ),
            _SettingsSection(
              title: 'General',
              children: [
                _row(
                  context,
                  icon: Icons.palette_outlined,
                  title: 'Appearance',
                  subtitle: 'Theme: ${_themes[library.mode]}',
                  onTap: () => unawaited(chooseTheme(context, library)),
                ),
                _row(
                  context,
                  icon: Icons.history_toggle_off,
                  title: 'Continue where you left off',
                  subtitle: 'Where the Continue rows appear, on Home and more',
                  onTap: () => ContinueSettingsScreen.open(context),
                ),
              ],
            ),
            _SettingsSection(
              title: 'Media',
              children: [
                _row(
                  context,
                  icon: Icons.music_note_outlined,
                  title: 'Audio',
                  subtitle: 'Playing, lyrics, library and history',
                  onTap: () => _open(context, const AudioSettingsScreen()),
                ),
                _row(
                  context,
                  icon: Icons.movie_outlined,
                  title: 'Videos',
                  subtitle: 'Playing, gestures, subtitles and history',
                  onTap: () => _open(context, const VideoSettingsScreen()),
                ),
                _row(
                  context,
                  icon: Icons.image_outlined,
                  title: 'Images',
                  subtitle: 'Sorting, view and picture folders',
                  onTap: () => _open(
                    context,
                    ImageSettingsScreen(pickFolder: host.pickFolder),
                  ),
                ),
                _row(
                  context,
                  icon: Icons.description_outlined,
                  title: 'Documents',
                  subtitle: 'Reading, previews, library and history',
                  onTap: () => _open(
                    context,
                    DocumentSettingsScreen(pickFolder: host.pickFolder),
                  ),
                ),
              ],
            ),
            _SettingsSection(
              title: 'Files',
              children: [
                _row(
                  context,
                  icon: Icons.folder_open_outlined,
                  title: 'Library & storage',
                  subtitle: host.onDeviceSettings != null
                      ? 'Storage access, scanning and excluded folders'
                      : 'Folders PORTA lists',
                  onTap:
                      host.onDeviceSettings ??
                      () => _open(context, LibraryFoldersScreen(host: host)),
                ),
                _row(
                  context,
                  icon: Icons.delete_outline,
                  title: 'Bin',
                  subtitle: 'Deleted files, before they are removed',
                  onTap: () => openBin(context, AudioScope.of(context).bin),
                ),
                _row(
                  context,
                  icon: Icons.fact_check_outlined,
                  title: 'Supported formats',
                  subtitle: 'What PORTA can open, and its limits',
                  onTap: () => _open(context, const SupportedFormatsScreen()),
                ),
              ],
            ),
            if (online != null)
              _SettingsSection(
                title: 'Connections',
                children: [
                  ListenableBuilder(
                    listenable: online.store,
                    builder: (context, _) => _row(
                      context,
                      key: const Key('open-online'),
                      icon: Icons.public,
                      title: 'Online features',
                      subtitle: online.store.enabled
                          ? 'On: only for what is switched on here.'
                          : 'Off: PORTA makes no network requests.',
                      onTap: () => _open(context, const OnlineSettingsScreen()),
                    ),
                  ),
                ],
              ),
            _SettingsSection(
              title: 'Privacy',
              children: [
                _row(
                  context,
                  icon: Icons.privacy_tip_outlined,
                  title: 'History & data',
                  subtitle: 'Recent files, and clearing history, positions and caches',
                  onTap: () => _open(context, PrivacyScreen(host: host)),
                ),
                if (haven != null)
                  _row(
                    context,
                    icon: Icons.lock_outline,
                    title: 'Haven',
                    subtitle: 'The locked place; its settings are inside',
                    onTap: () => unawaited(openHaven(context, haven)),
                  ),
              ],
            ),
            _SettingsSection(
              title: 'About',
              children: [
                _row(
                  context,
                  icon: Icons.info_outline,
                  title: 'About PORTA',
                  subtitle: 'Version, licenses and privacy',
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
