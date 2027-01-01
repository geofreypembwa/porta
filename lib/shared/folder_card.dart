import 'package:material_ui/material_ui.dart';

import 'cover_card.dart';
import 'file_labels.dart';

/// What the line under a folder's name says: [count], and the size of what is
/// in it when every file's size is known.
String folderDetail(String count, Iterable<int?> sizes) {
  var total = 0;
  for (final size in sizes) {
    if (size == null) return count;
    total += size;
  }
  return '$count · ${sizeLabel(total)}';
}

/// The names that more than one folder in [names] has, ignoring case. Only
/// those folders need to say where they are.
Set<String> sharedFolderNames(Iterable<String> names) {
  final seen = <String>{}, shared = <String>{};
  for (final name in names) {
    if (!seen.add(name.toLowerCase())) shared.add(name.toLowerCase());
  }
  return shared;
}

/// A folder, the same in every section: a picture from it or an icon, its
/// name, how much is in it, and where it is when another has the same name.
/// [grid] stands it among others in a [FolderGrid] or a [CoverGrid].
class FolderCard extends StatelessWidget {
  const FolderCard({
    super.key,
    required this.name,
    required this.detail,
    required this.onTap,
    this.where,
    this.cover,
    this.icon = Icons.folder_outlined,
    this.pinned = false,
    this.menu,
    this.grid = false,
  });

  final String name;
  final String detail;
  final String? where;

  /// A picture from inside, filling the room it is given.
  final Widget? cover;
  final IconData icon;
  final bool pinned;

  /// The folder's own actions.
  final Widget? menu;
  final bool grid;
  final VoidCallback onTap;

  static const _pin = Icon(Icons.push_pin, size: 16, semanticLabel: 'Pinned');

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (grid) {
      final card = CoverCard(
        title: name,
        // Where first: it is what tells two folders apart, and the end of
        // a long line is cut.
        detail: [?where, detail].join(' · '),
        icon: icon,
        cover: cover,
        onTap: onTap,
      );
      if (!pinned && menu == null) return card;
      return Stack(
        fit: StackFit.expand,
        children: [
          card,
          if (pinned)
            Positioned(
              top: 6,
              left: 6,
              child: CircleAvatar(
                radius: 14,
                backgroundColor: colors.surface,
                child: _pin,
              ),
            ),
          if (menu case final menu?)
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: colors.surface,
                shape: const CircleBorder(),
                child: menu,
              ),
            ),
        ],
      );
    }
    final quiet = TextStyle(color: colors.onSurfaceVariant);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        leading: SizedBox.square(
          dimension: 56,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: cover ?? Icon(icon, color: colors.primary, size: 32),
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (pinned)
              const Padding(padding: EdgeInsets.only(left: 6), child: _pin),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(detail, style: quiet),
            if (where case final where?)
              Text(
                where,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: quiet,
              ),
          ],
        ),
        trailing: menu,
        onTap: onTap,
      ),
    );
  }
}

/// Grid cards laid out like album covers, inside a longer list.
class FolderGrid extends StatelessWidget {
  const FolderGrid({super.key, required this.cards});

  final List<FolderCard> cards;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: LayoutBuilder(
      builder: (context, bounds) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        gridDelegate: CoverGrid.delegate(context, bounds.maxWidth),
        itemCount: cards.length,
        itemBuilder: (_, index) => cards[index],
      ),
    ),
  );
}
