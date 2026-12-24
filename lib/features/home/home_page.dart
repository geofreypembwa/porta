import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../../shared/brisk_artwork.dart';
import '../../shared/porta_brand.dart';
import '../device_library/device_library.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import 'home_data.dart';

/// Everything the Home page needs from the screen that owns it.
class HomeActions {
  const HomeActions({
    required this.openFile,
    required this.search,
    required this.settings,
    required this.openGallery,
    required this.openCategory,
    required this.browseAll,
    required this.viewRecent,
    required this.openSaved,
    required this.fileMenu,
    required this.resume,
    required this.viewFavorites,
    required this.viewCollections,
    required this.openCollection,
    required this.newCollection,
    required this.browseStorage,
    required this.openDownloads,
    required this.manageStorage,
    this.openVolume,
    this.deviceSettings,
  });

  final VoidCallback openFile;
  final VoidCallback search;
  final VoidCallback settings;
  final VoidCallback openGallery;
  final ValueChanged<LibraryCategory> openCategory;
  final VoidCallback browseAll;
  final VoidCallback viewRecent;
  final ValueChanged<LibraryFile> openSaved;
  final ValueChanged<LibraryFile> fileMenu;
  final ValueChanged<ContinueEntry> resume;
  final VoidCallback viewFavorites;
  final VoidCallback viewCollections;
  final ValueChanged<String> openCollection;
  final VoidCallback newCollection;
  final VoidCallback browseStorage;
  final VoidCallback openDownloads;
  final VoidCallback manageStorage;
  final ValueChanged<DeviceVolume>? openVolume;

  /// Opens Library & storage, where storage access is granted.
  final VoidCallback? deviceSettings;
}

/// The Home page: a hero, what to resume, the library by category, recent
/// files, favorites, collections and storage locations. Every number comes
/// from PORTA's stores; empty states say what to do instead of showing
/// invented files.
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.data,
    required this.actions,
    required this.desktop,
    required this.opening,
    this.device,
  });

  final HomeData data;
  final HomeActions actions;
  final bool desktop;
  final bool opening;

  final DeviceLibrary? device;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: data.listenable,
    builder: (context, _) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!desktop) _header(context),
          _Hero(actions: actions, opening: opening, desktop: desktop),
          const SizedBox(height: 12),
          _SearchBar(onTap: actions.search),
          if (data.continueEntries().isNotEmpty) ...[
            const _Heading('Continue where you left off'),
            _ContinueRow(data: data, actions: actions),
          ],
          _Heading(
            'Explore your library',
            action: ('Browse all', actions.browseAll),
          ),
          _Explore(data: data, actions: actions, device: device),
          _Heading('Recently opened', action: ('View all', actions.viewRecent)),
          _Recent(data: data, actions: actions),
          _Heading(
            'Collections',
            action: ('View all', actions.viewCollections),
          ),
          _Collections(data: data, actions: actions),
          _Heading(
            'Storage',
            action: ('Manage storage', actions.manageStorage),
          ),
          _DirectoryCard(rows: _storageRows()),
        ],
      );
    },
  );

  List<Widget> _storageRows() {
    final indexed = device;
    if (indexed == null) {
      return [
        _DirectoryRow(
          icon: Icons.storage_outlined,
          title: 'Internal storage',
          subtitle: 'Browse a folder',
          onTap: actions.browseStorage,
        ),
        _DirectoryRow(
          icon: Icons.download_outlined,
          title: 'Downloads',
          subtitle: 'Files saved on this device',
          onTap: actions.openDownloads,
        ),
      ];
    }
    final internal = indexed.internalVolume;
    final sdCard = indexed.sdCardVolume;
    final connected = indexed.connectedVolumes;
    return [
      _DirectoryRow(
        icon: Icons.storage_outlined,
        title: 'Internal storage',
        subtitle: indexed.access == DeviceAccess.granted
            ? 'Internal shared storage'
            : 'Open or enable access in Settings',
        onTap: internal != null && actions.openVolume != null
            ? () => actions.openVolume!(internal)
            : actions.browseStorage,
      ),
      if (sdCard != null)
        _DirectoryRow(
          icon: Icons.sd_storage_outlined,
          title: 'SD storage',
          subtitle: sdCard.readOnly
              ? '${sdCard.name} · Read-only'
              : sdCard.name,
          onTap: actions.openVolume != null
              ? () => actions.openVolume!(sdCard)
              : actions.browseStorage,
        ),
      _DirectoryRow(
        icon: Icons.download_outlined,
        title: 'Downloads',
        subtitle: 'Files saved on this device',
        onTap: actions.openDownloads,
      ),
      for (final extra in connected)
        _DirectoryRow(
          icon: Icons.usb_outlined,
          title: extra.name.isNotEmpty ? extra.name : 'Connected storage',
          subtitle: extra.readOnly
              ? 'External storage · Read-only'
              : 'Connected storage',
          onTap: actions.openVolume != null
              ? () => actions.openVolume!(extra)
              : actions.browseStorage,
        ),
    ];
  }

  Widget _header(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      children: [
        const Expanded(child: PortaBrand()),
        IconButton(
          onPressed: actions.search,
          tooltip: 'Search your files',
          icon: const Icon(Icons.search),
        ),
        IconButton(
          onPressed: actions.settings,
          tooltip: 'Open settings',
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.label, {this.action});

  final String label;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(label, style: Theme.of(context).textTheme.titleLarge),
          ),
        ),
        if (action case (final text, final onPressed))
          TextButton(onPressed: onPressed, child: Text(text)),
      ],
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.actions,
    required this.opening,
    required this.desktop,
  });

  final HomeActions actions;
  final bool opening;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    return BriskArtPanel(
      artwork: BriskArtwork.gateway,
      emphasis: true,
      radius: 16,
      padding: EdgeInsets.fromLTRB(desktop ? 36 : 20, 24, 20, 24),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              const TextSpan(
                text: 'Your files.\n',
                children: [
                  TextSpan(
                    text: 'In focus.',
                    style: TextStyle(color: Color(0xFFFFB578)),
                  ),
                ],
              ),
              style:
                  (desktop ? typography.displayLarge : typography.displaySmall)
                      ?.copyWith(color: const Color(0xFFFFF5E9)),
            ),
            const SizedBox(height: 12),
            const Text('Pick up where you left off, or open something new.'),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: opening ? null : actions.openFile,
              style: portaActionStyle.copyWith(
                backgroundColor: const WidgetStatePropertyAll(
                  Color(0xFFFFAD65),
                ),
                foregroundColor: const WidgetStatePropertyAll(
                  Color(0xFF241308),
                ),
              ),
              icon: opening
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.folder_open_outlined),
              label: Text(opening ? 'Opening…' : 'Open a file'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PortaCard(
    radius: 16,
    child: ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      leading: const Icon(Icons.search),
      title: const Text('Search your files'),
      onTap: onTap,
    ),
  );
}

class _ContinueRow extends StatelessWidget {
  const _ContinueRow({required this.data, required this.actions});

  final HomeData data;
  final HomeActions actions;

  @override
  Widget build(BuildContext context) {
    final entries = data.continueEntries();
    if (entries.isEmpty) {
      return const LibraryEmpty(
        message: 'Nothing in progress yet. Long recordings, videos and documents you stop part-way appear here.',
      );
    }
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return SizedBox(
      height: 148 + (scale - 1).clamp(0, 2) * 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) =>
            _ContinueCard(entry: entries[index], onTap: actions.resume),
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.entry, required this.onTap});

  final ContinueEntry entry;
  final ValueChanged<ContinueEntry> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = PortaPalette.of(context);
    final (icon, tint) = switch (entry.kind) {
      ContinueKind.listening => (Icons.headphones_outlined, palette.amber),
      ContinueKind.watching => (Icons.play_circle_outline, palette.clay),
      ContinueKind.reading => (Icons.auto_stories_outlined, palette.moss),
    };
    return SizedBox(
      width: 252,
      child: Semantics(
        button: true,
        label:
            'Continue ${entry.kind.label.toLowerCase()} ${entry.title}, ${entry.detail}',
        child: Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: palette.border),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => onTap(entry),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, color: tint, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        entry.kind.label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tint,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  const Spacer(),
                  Text(
                    entry.detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: entry.progress,
                      minHeight: 5,
                      color: tint,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Explore extends StatelessWidget {
  const _Explore({
    required this.data,
    required this.actions,
    required this.device,
  });

  final HomeData data;
  final HomeActions actions;
  final DeviceLibrary? device;

  String _countLabel(int? count) => count == null
      ? 'Open to look'
      : count == 0
      ? 'None found yet'
      : '$count ${count == 1 ? 'file' : 'files'}';

  @override
  Widget build(BuildContext context) {
    final indexed = device;
    final String? notice = indexed == null || !indexed.android
        ? null
        : indexed.running
        ? 'Finding files on your device… ${indexed.count} found'
        : indexed.access == DeviceAccess.limited
        ? 'Allow storage access to find the files on this device.'
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, bounds) {
            final columns = bounds.maxWidth >= 260 ? 2 : 1;
            final width = (bounds.maxWidth - (columns - 1) * 10) / columns;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: bounds.maxWidth,
                  child: _LibraryTile(
                    artwork: BriskArtwork.photos,
                    icon: Icons.photo_library_outlined,
                    title: 'Gallery',
                    detail: 'Your photos and clips, by date',
                    onTap: actions.openGallery,
                  ),
                ),
                for (final category in LibraryCategory.values)
                  SizedBox(
                    width: width,
                    child: _LibraryTile(
                      artwork: switch (category) {
                        LibraryCategory.images => BriskArtwork.photos,
                        LibraryCategory.videos => BriskArtwork.videos,
                        LibraryCategory.audio => BriskArtwork.audio,
                        LibraryCategory.documents => BriskArtwork.gateway,
                      },
                      icon: category.icon,
                      title: category.label,
                      detail: _countLabel(data.count(category)),
                      onTap: () => actions.openCategory(category),
                    ),
                  ),
              ],
            );
          },
        ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                Expanded(child: Text(notice)),
                if (actions.deviceSettings != null &&
                    indexed?.access == DeviceAccess.limited)
                  TextButton(
                    onPressed: actions.deviceSettings,
                    child: const Text('Allow access'),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _LibraryTile extends StatelessWidget {
  const _LibraryTile({
    required this.artwork,
    required this.icon,
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final BriskArtwork artwork;
  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: BriskArtPanel(
            artwork: artwork,
            padding: const EdgeInsets.all(14),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: const Color(0xFFFFF5E9)),
                  ),
                  Text(detail),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Recent extends StatelessWidget {
  const _Recent({required this.data, required this.actions});

  final HomeData data;
  final HomeActions actions;

  @override
  Widget build(BuildContext context) {
    final library = data.library;
    if (library.recent.isEmpty) {
      return LibraryEmpty(
        message: library.rememberRecent
            ? 'Nothing here yet. Files you open will appear here.'
            : 'Recent history is off.',
      );
    }
    return Column(
      children: [
        for (final file in library.recent.take(3))
          LibraryRow(
            file: file,
            onOpen: () => actions.openSaved(file),
            onMenu: () => actions.fileMenu(file),
          ),
      ],
    );
  }
}

class _Collections extends StatelessWidget {
  const _Collections({required this.data, required this.actions});

  final HomeData data;
  final HomeActions actions;

  @override
  Widget build(BuildContext context) {
    final library = data.library;
    return _DirectoryCard(
      rows: [
        _DirectoryRow(
          icon: Icons.star_outline,
          title: 'Favorites',
          subtitle: 'Files you’ve saved',
          onTap: actions.viewFavorites,
        ),
        if (library.collections.isEmpty)
          _DirectoryRow(
            icon: Icons.create_new_folder_outlined,
            title: 'Create a collection',
            subtitle: 'Group files for easy access',
            onTap: actions.newCollection,
          ),
        for (final name in library.collections.take(2))
          _DirectoryRow(
            icon: Icons.layers_outlined,
            title: name,
            subtitle: _savedReferences(library.members(name).length),
            onTap: () => actions.openCollection(name),
          ),
      ],
    );
  }

  String _savedReferences(int count) =>
      "$count saved ${count == 1 ? 'reference' : 'references'}";
}

class _DirectoryCard extends StatelessWidget {
  const _DirectoryCard({required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => PortaCard(
    radius: 14,
    child: Column(
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (index > 0) const Divider(height: 1),
          row,
        ],
      ],
    ),
  );
}

class _DirectoryRow extends StatelessWidget {
  const _DirectoryRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = PortaPalette.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 2),
      leading: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.raised,
          borderRadius: BorderRadius.circular(9),
        ),
        child: SizedBox.square(
          dimension: 44,
          child: Icon(icon, color: palette.accent, size: 20),
        ),
      ),
      title: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: theme.textTheme.bodySmall?.copyWith(color: palette.muted),
      ),
      trailing: Icon(Icons.chevron_right, color: palette.muted),
      onTap: onTap,
    );
  }
}
