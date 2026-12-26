import 'package:material_ui/material_ui.dart';

import '../../../shared/cover_card.dart';
import '../../../shared/dock_insets.dart';
import '../domain/gallery_item.dart';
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
  });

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

  Widget _row(IconData icon, String title, VoidCallback onTap) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );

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
        _heading(context, 'Utilities'),
        SliverList.list(
          children: [
            if (onBin case final open?) _row(Icons.delete_outline, 'Bin', open),
            if (onHaven case final open?)
              _row(Icons.lock_outline, 'Haven', open),
            _row(Icons.create_new_folder_outlined, 'Choose folders', onFolders),
          ],
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: 16 + bottomOverlayClearance(context)),
        ),
      ],
    );
  }
}
