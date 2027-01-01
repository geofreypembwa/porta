import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'brisk_artwork.dart';
import 'scroll_peek.dart';

/// Shared BRISK controls. The label expands on desktop and the button tooltips
/// carry the same descriptions when horizontal space is tight.
AppBar briskLibraryBar(
  BuildContext context, {
  required String title,
  required bool exploring,
  required VoidCallback onSearch,
  required VoidCallback onSwitch,
  required VoidCallback onSettings,
  List<Widget> actions = const [],
}) {
  final searchLabel = 'Search ${title.toLowerCase()}';
  final wide = MediaQuery.sizeOf(context).width >= 700;
  // A shortcut hint means nothing on a touch screen.
  final touch =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  return AppBar(
    titleSpacing: wide ? null : 4,
    title: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(title, maxLines: 1),
    ),
    actions: [
      if (wide)
        OutlinedButton.icon(
          onPressed: onSearch,
          icon: const Icon(Icons.search),
          label: Text(touch ? searchLabel : '$searchLabel   Ctrl K'),
        )
      else
        IconButton(
          onPressed: onSearch,
          tooltip: searchLabel,
          icon: const Icon(Icons.search),
        ),
      const SizedBox(width: 4),
      // At the largest text sizes this word would push the icons off a narrow
      // phone, so it stops growing where the bar's title does.
      MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.34,
        child: OutlinedButton(
          onPressed: onSwitch,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Text(exploring ? 'Library' : 'Explore'),
        ),
      ),
      IconButton(
        onPressed: onSettings,
        tooltip: '${title.replaceFirst(RegExp(r's$'), '')} settings',
        icon: const Icon(Icons.settings_outlined),
      ),
      ...actions,
    ],
  );
}

class BriskLibrarySearchShortcut extends StatelessWidget {
  const BriskLibrarySearchShortcut({
    super.key,
    required this.onSearch,
    required this.child,
  });

  final VoidCallback onSearch;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): onSearch,
    },
    child: Focus(autofocus: true, child: child),
  );
}

/// The height from which a library screen shows its artwork banner. Below it
/// (a phone held sideways) the compact header is used so the list has room.
const briskTallScreenHeight = 600.0;

/// The height below which the quick-filter chips are left out too.
const briskChipsMinHeight = 360.0;

class BriskLibraryHeader extends StatelessWidget {
  const BriskLibraryHeader({
    super.key,
    required this.title,
    required this.detail,
    required this.artwork,
    required this.controller,
    required this.tabs,
    required this.collections,
    this.compact = false,
    this.showBanner = true,
    this.showDetailStrip = false,
    this.showCollections = true,
  });

  final String title;
  final String detail;
  final BriskArtwork artwork;
  final TabController controller;
  final List<String> tabs;
  final List<Widget> collections;
  final bool compact;
  final bool showBanner;
  final bool showDetailStrip;
  final bool showCollections;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final height =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    // The artwork banner only fits a tall screen. A phone turned sideways is
    // about 500 dp high, so it keeps to the compact header and the list gets
    // the room; the chips stay until the screen is really short.
    final tall = height >= briskTallScreenHeight;
    final showArtwork = !compact && showBanner && tall;
    final showDetail =
        !compact && !showBanner && showDetailStrip && detail.isNotEmpty;
    final showChips =
        !compact &&
        showCollections &&
        height >= briskChipsMinHeight &&
        collections.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showArtwork)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: BriskWorkspaceBanner(
              title: title,
              detail: '$detail on this device',
              artwork: artwork,
            ),
          )
        else if (showDetail)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
            child: Text(
              '$detail on this device',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
        ScrollPeek(
          peekId: '$title tabs',
          child: TabBar(
            controller: controller,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            labelPadding: const EdgeInsets.symmetric(horizontal: 14),
            dividerColor: Colors.transparent,
            indicatorSize: TabBarIndicatorSize.tab,
            indicator: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            labelColor: colors.onPrimaryContainer,
            unselectedLabelColor: colors.onSurfaceVariant,
            tabs: [for (final tab in tabs) Tab(height: 38, text: tab)],
          ),
        ),
        if (showChips)
          ScrollPeek(
            peekId: '$title chips',
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
              child: Row(spacing: 8, children: collections),
            ),
          ),
      ],
    );
  }
}

/// A folder overview shares the library's row treatment and delegates opening
/// to the feature that owns the folder or storage provider.
class BriskLibraryFolders extends StatelessWidget {
  const BriskLibraryFolders({super.key, required this.folders});

  final List<({String name, int count, VoidCallback open})> folders;

  @override
  Widget build(BuildContext context) => ListView.builder(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
    itemCount: folders.isEmpty ? 1 : folders.length + 1,
    itemBuilder: (context, index) {
      if (folders.isEmpty) {
        return const ListTile(
          leading: Icon(Icons.folder_outlined),
          title: Text('No folders found'),
          subtitle: Text('Open a local file or add a folder to get started.'),
        );
      }
      if (index == 0) {
        return ListTile(
          title: Text(
            'Folders',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        );
      }
      final folder = folders[index - 1];
      return Card(
        child: ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: Text(folder.name),
          subtitle: Text(
            '${folder.count} ${folder.count == 1 ? 'file' : 'files'}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: folder.open,
        ),
      );
    },
  );
}

class BriskExploreHeading extends StatelessWidget {
  const BriskExploreHeading({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Explore $title',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 4),
        const Text('Folders on this device. Select a folder to see its files.'),
      ],
    ),
  );
}

/// The count and controls use the same reading order on all screen widths.
/// Wrapping preserves the action labels and tap targets on narrow phones.
class BriskLibraryListControls extends StatelessWidget {
  const BriskLibraryListControls({
    super.key,
    required this.title,
    required this.actions,
  });

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: actions,
        ),
      ],
    ),
  );
}

/// Tracks vertical scroll travel to collapse or restore secondary header
/// controls across library workspaces without toggling on minor jitter.
class ScrollCollapseTracker {
  bool collapsed = false;
  double _travel = 0;

  void reset() {
    collapsed = false;
    _travel = 0;
  }

  /// Returns `true` when [collapsed] changed and the host should rebuild.
  bool handle(
    ScrollNotification notification, {
    int maxDepth = 1,
    double minExtent = 240,
  }) {
    if (notification is! ScrollUpdateNotification ||
        notification.metrics.axis != Axis.vertical ||
        notification.depth > maxDepth) {
      return false;
    }
    final metrics = notification.metrics;
    if (metrics.maxScrollExtent < minExtent) {
      if (!collapsed) return false;
      collapsed = false;
      _travel = 0;
      return true;
    }
    final delta = notification.scrollDelta ?? 0;
    if (delta == 0) return false;
    if (delta.sign != _travel.sign) _travel = 0;
    _travel += delta;
    if (_travel > 24 && !collapsed && metrics.pixels > 0) {
      collapsed = true;
      return true;
    }
    if ((_travel < -24 || metrics.pixels <= 0) && collapsed) {
      collapsed = false;
      return true;
    }
    return false;
  }
}
