import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../../app/porta_theme.dart';
import '../../shared/strings.dart';
import '../audio/audio_services.dart';
import '../audio/presentation/audio_settings_screen.dart';
import '../bin/bin_screen.dart';
import '../continue/continue_settings_screen.dart';
import '../documents/presentation/document_settings_screen.dart';
import '../haven/haven_scope.dart';
import '../haven/haven_screen.dart';
import '../images/presentation/image_settings_screen.dart';
import '../online/online_services.dart';
import '../online/presentation/online_settings_screen.dart';
import '../updates/presentation/app_updates_screen.dart';
import '../video/presentation/video_settings_screen.dart';
import 'about_screen.dart';
import 'appearance_screen.dart';
import 'library_folders_screen.dart';
import 'privacy_screen.dart';
import 'settings_host.dart';
import 'settings_search_screen.dart';
import 'supported_formats_screen.dart';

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
    String? subtitle,
    required VoidCallback onTap,
  }) => ListTile(
    key: key,
    leading: Icon(icon),
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final library = host.library;
    final online = OnlineScope.read(context);
    final haven = HavenScope.of(context);
    final strings = context.strings;
    return Scaffold(
      appBar: AppBar(title: Text(strings.settingsTitle)),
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
              message: strings.settingsSearchTooltip,
              child: PortaCard(
                child: ListTile(
                  leading: const Icon(Icons.search),
                  title: Text(strings.settingsSearch),
                  onTap: () => _open(context, SettingsSearchScreen(host: host)),
                ),
              ),
            ),
            _SettingsSection(
              title: strings.settingsGeneral,
              children: [
                _row(
                  context,
                  icon: Icons.palette_outlined,
                  title: strings.appearance,
                  subtitle: strings.themeSummary(
                    themeName(strings, library.mode),
                  ),
                  onTap: () =>
                      _open(context, AppearanceScreen(library: library)),
                ),
                _row(
                  context,
                  icon: Icons.history_toggle_off,
                  title: strings.continueTitle,
                  onTap: () => ContinueSettingsScreen.open(context),
                ),
              ],
            ),
            _SettingsSection(
              title: strings.settingsMedia,
              children: [
                _row(
                  context,
                  icon: Icons.music_note_outlined,
                  title: strings.audio,
                  onTap: () => _open(context, const AudioSettingsScreen()),
                ),
                _row(
                  context,
                  icon: Icons.movie_outlined,
                  title: strings.videos,
                  onTap: () => _open(context, const VideoSettingsScreen()),
                ),
                _row(
                  context,
                  icon: Icons.image_outlined,
                  title: strings.images,
                  onTap: () => _open(
                    context,
                    ImageSettingsScreen(pickFolder: host.pickFolder),
                  ),
                ),
                _row(
                  context,
                  icon: Icons.description_outlined,
                  title: strings.documents,
                  onTap: () => _open(
                    context,
                    DocumentSettingsScreen(pickFolder: host.pickFolder),
                  ),
                ),
              ],
            ),
            _SettingsSection(
              title: strings.settingsFiles,
              children: [
                _row(
                  context,
                  icon: Icons.folder_open_outlined,
                  title: strings.libraryAndStorage,
                  onTap:
                      host.onDeviceSettings ??
                      () => _open(context, LibraryFoldersScreen(host: host)),
                ),
                _row(
                  context,
                  icon: Icons.delete_outline,
                  title: strings.bin,
                  onTap: () => openBin(context, AudioScope.of(context).bin),
                ),
                _row(
                  context,
                  icon: Icons.fact_check_outlined,
                  title: strings.supportedFormats,
                  onTap: () => _open(context, const SupportedFormatsScreen()),
                ),
              ],
            ),
            if (online != null)
              _SettingsSection(
                title: strings.settingsConnections,
                children: [
                  ListenableBuilder(
                    listenable: online.store,
                    builder: (context, _) => _row(
                      context,
                      key: const Key('open-online'),
                      icon: Icons.public,
                      title: strings.onlineFeatures,
                      subtitle: online.store.enabled
                          ? strings.onlineOn
                          : strings.onlineOff,
                      onTap: () => _open(context, const OnlineSettingsScreen()),
                    ),
                  ),
                ],
              ),
            _SettingsSection(
              title: strings.settingsPrivacy,
              children: [
                _row(
                  context,
                  icon: Icons.privacy_tip_outlined,
                  title: strings.historyAndData,
                  subtitle: strings.historyAndDataSummary,
                  onTap: () => _open(context, PrivacyScreen(host: host)),
                ),
                if (haven != null)
                  _row(
                    context,
                    icon: Icons.lock_outline,
                    title: strings.haven,
                    subtitle: strings.havenSummary,
                    onTap: () => unawaited(openHaven(context, haven)),
                  ),
              ],
            ),
            _SettingsSection(
              title: strings.settingsAbout,
              children: [
                if (online != null)
                  _row(
                    context,
                    key: const Key('open-updates'),
                    icon: Icons.system_update_alt,
                    title: strings.appUpdates,
                    subtitle: strings.versionSummary(portaVersion),
                    onTap: () => _open(context, const AppUpdatesScreen()),
                  ),
                _row(
                  context,
                  icon: Icons.info_outline,
                  title: strings.aboutPorta,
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
