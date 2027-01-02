import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../home_network/presentation/open_media_servers.dart';
import '../online/online_services.dart';
import '../online/presentation/stream_screen.dart';

/// Shared title row with Search and Settings actions for phone secondary tabs.
class HomeTabHeader extends StatelessWidget {
  const HomeTabHeader({
    super.key,
    required this.title,
    required this.desktop,
    required this.onSearch,
    required this.onSettings,
    this.trailing,
  });

  final String title;
  final bool desktop;
  final VoidCallback onSearch;
  final VoidCallback onSettings;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    // With large text a worded button beside the title has no room.
    final below =
        trailing != null && MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final row = Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.headlineMedium),
        ),
        if (!below) ?trailing,
        if (!desktop) ...[
          IconButton(
            onPressed: onSearch,
            tooltip: 'Search your files',
            icon: const Icon(Icons.search),
          ),
          IconButton(
            onPressed: onSettings,
            tooltip: 'Open settings',
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ],
    );
    return below
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [row, ?trailing],
          )
        : row;
  }
}

/// The Browse tab: file search, pickers and storage locations.
class BrowsePage extends StatelessWidget {
  const BrowsePage({
    super.key,
    required this.desktop,
    required this.opening,
    required this.locations,
    required this.onSearch,
    required this.onSettings,
    required this.onOpenFile,
    required this.onPickBatch,
  });

  final bool desktop;
  final bool opening;
  final List<Widget> locations;
  final VoidCallback onSearch;
  final VoidCallback onSettings;
  final VoidCallback onOpenFile;
  final VoidCallback onPickBatch;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      HomeTabHeader(
        title: 'Browse',
        desktop: desktop,
        onSearch: onSearch,
        onSettings: onSettings,
      ),
      const SizedBox(height: 16),
      PortaCard(
        radius: 16,
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          leading: const Icon(Icons.search),
          title: const Text('Search your files'),
          onTap: onSearch,
        ),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: opening ? null : onOpenFile,
          style: portaActionStyle,
          icon: opening
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.folder_open_outlined),
          label: Text(opening ? 'Opening…' : 'Open a file'),
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: onPickBatch,
          icon: const Icon(Icons.checklist),
          label: const Text('Select multiple files'),
        ),
      ),
      if (OnlineScope.read(context) != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => unawaited(openStreamAddress(context)),
            icon: const Icon(Icons.link),
            label: const Text('Open a stream address'),
          ),
        ),
      if (OnlineScope.read(context) != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => unawaited(openMediaServers(context)),
            icon: const Icon(Icons.dns_outlined),
            label: const Text('Media servers'),
          ),
        ),
      _sectionHeading(context, 'Locations'),
      ...locations,
    ],
  );

  Widget _sectionHeading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Text(label, style: Theme.of(context).textTheme.titleLarge),
  );
}
