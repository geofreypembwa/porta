import 'package:material_ui/material_ui.dart';

import '../../../shared/cover_card.dart';
import '../../../shared/dock_insets.dart';
import '../domain/gallery_item.dart';
import '../domain/memories.dart';
import 'gallery_cover.dart';

String countOf(int count) => '$count ${count == 1 ? 'item' : 'items'}';

/// A collection of the library, as far as it holds photos and clips.
typedef GalleryAlbum = ({String name, List<GalleryItem> items, Uri? cover});

/// One of the always present groups, or an added folder.
typedef GalleryGroup = ({
  String title,
  IconData icon,
  List<GalleryItem> items,
  VoidCallback onTap,
});

/// The albums to show: every collection with a photo or clip among [known],
/// and those that are still empty.
List<GalleryAlbum> galleryAlbums(
  Iterable<String> names,
  List<Uri> Function(String name) members,
  List<GalleryItem> known,
  Uri? Function(String name) cover,
) {
  final albums = <GalleryAlbum>[];
  for (final name in names) {
    final references = members(name).toSet();
    final items = [
      for (final item in known)
        if (references.contains(item.reference)) item,
    ];
    if (items.isEmpty && references.isNotEmpty) continue;
    albums.add((name: name, items: items, cover: cover(name)));
  }
  return albums;
}

/// The chosen cover while the album still holds it, else its newest.
GalleryItem? albumCover(GalleryAlbum album) =>
    album.items.where((item) => item.reference == album.cover).firstOrNull ??
    album.items.firstOrNull;

/// Pinned groups, albums, added folders and the places that belong to them.
class GalleryCollections extends StatelessWidget {
  const GalleryCollections({
    super.key,
    required this.groups,
    required this.albums,
    required this.pinned,
    required this.folders,
    required this.onAlbum,
    required this.onNewAlbum,
    required this.onFolders,
    this.onBin,
    this.onHaven,
    this.memories = const [],
    this.onMemory,
    this.onShowHidden,
    this.onCleanUp,
  });

  final List<Memory> memories;
  final ValueChanged<Memory>? onMemory;

  /// Null while no memory is hidden.
  final VoidCallback? onShowHidden;
  final VoidCallback? onCleanUp;

  final List<GalleryGroup> groups;
  final List<GalleryAlbum> albums;

  /// Names of the albums that also sit among [groups].
  final List<String> pinned;
  final List<GalleryGroup> folders;
  final ValueChanged<String> onAlbum;

  /// Null when there is nothing to make an album from.
  final VoidCallback? onNewAlbum;
  final VoidCallback onFolders;
  final VoidCallback? onBin;
  final VoidCallback? onHaven;

  static const _pinnedSize = 112.0;

  Widget _album(GalleryAlbum album) {
    final cover = albumCover(album);
    return CoverCard(
      title: album.name,
      icon: Icons.photo_album_outlined,
      detail: countOf(album.items.length),
      cover: cover == null
          ? null
          : GalleryCover(key: ValueKey(cover.reference), item: cover),
      onTap: () => onAlbum(album.name),
    );
  }

  Widget _group(GalleryGroup group) => CoverCard(
    title: group.title,
    icon: group.icon,
    detail: countOf(group.items.length),
    cover: switch (group.items.firstOrNull) {
      final first? => GalleryCover(key: ValueKey(first.reference), item: first),
      null => null,
    },
    onTap: group.onTap,
  );

  Widget _heading(BuildContext context, String title, {Widget? action}) =>
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              ?action,
            ],
          ),
        ),
      );

  Widget _utility(IconData icon, String title, VoidCallback onTap) =>
      ActionChip(avatar: Icon(icon), label: Text(title), onPressed: onTap);

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final group in groups) _group(group),
      for (final album in albums)
        if (pinned.contains(album.name)) _album(album),
    ];
    return CustomScrollView(
      key: const PageStorageKey('gallery collections'),
      slivers: [
        // First, so that none of them sits under the last album.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(
              spacing: 8,
              children: [
                if (onBin case final open?)
                  _utility(Icons.delete_outline, 'Bin', open),
                if (onHaven case final open?)
                  _utility(Icons.lock_outline, 'Haven', open),
                if (onCleanUp case final open?)
                  _utility(
                    Icons.cleaning_services_outlined,
                    'Clean up pictures',
                    open,
                  ),
                _utility(
                  Icons.create_new_folder_outlined,
                  'Choose folders',
                  onFolders,
                ),
                if (onShowHidden case final show?)
                  _utility(
                    Icons.visibility_outlined,
                    'Show hidden memories',
                    show,
                  ),
              ],
            ),
          ),
        ),
        if (memories.isNotEmpty) ...[
          _heading(context, 'Memories'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 220,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: memories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, index) => MemoryCard(
                  memory: memories[index],
                  width: 180,
                  onTap: () => onMemory?.call(memories[index]),
                ),
              ),
            ),
          ),
        ],
        _heading(context, 'Pinned'),
        SliverToBoxAdapter(
          child: SizedBox(
            height: _pinnedSize + 8 + CoverGrid.height(context),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: cards.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, index) =>
                  SizedBox(width: _pinnedSize, child: cards[index]),
            ),
          ),
        ),
        _heading(
          context,
          'Albums',
          action: TextButton.icon(
            onPressed: onNewAlbum,
            icon: const Icon(Icons.add),
            label: const Text('New album'),
          ),
        ),
        if (albums.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Put photos and clips you choose together. Nothing is moved '
                'or copied.',
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverLayoutBuilder(
              builder: (context, bounds) => SliverGrid.builder(
                gridDelegate: CoverGrid.delegate(
                  context,
                  bounds.crossAxisExtent,
                ),
                itemCount: albums.length,
                itemBuilder: (_, index) => _album(albums[index]),
              ),
            ),
          ),
        if (folders.isNotEmpty) ...[
          _heading(context, 'Folders'),
          SliverList.list(
            children: [
              for (final folder in folders)
                ListTile(
                  leading: Icon(folder.icon),
                  title: Text(folder.title),
                  subtitle: Text(countOf(folder.items.length)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: folder.onTap,
                ),
            ],
          ),
        ],
        SliverToBoxAdapter(
          child: SizedBox(height: 16 + bottomOverlayClearance(context)),
        ),
      ],
    );
  }
}

/// A memory's cover with its name, as large as the list it is in makes it.
class MemoryCard extends StatelessWidget {
  const MemoryCard({
    super.key,
    required this.memory,
    required this.width,
    required this.onTap,
  });

  final Memory memory;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      button: true,
      label: '${memory.title}, ${memory.subtitle}',
      onTap: onTap,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          // Wider with large text, so that names are not cut off.
          width:
              width * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.5),
          child: Stack(
            fit: StackFit.expand,
            children: [
              GalleryCover(item: memory.items.first, large: true),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xCC000000)],
                  ),
                ),
              ),
              Positioned(
                left: 10,
                right: 10,
                bottom: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      memory.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      memory.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: onTap),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
