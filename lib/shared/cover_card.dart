import 'package:material_ui/material_ui.dart';

/// Cards two or more to a row, for albums and folders.
class CoverGrid extends StatelessWidget {
  const CoverGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = const EdgeInsets.all(12),
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final text = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        const gap = 12.0;
        final room = bounds.maxWidth - padding.horizontal;
        final columns = (room / 220).ceil().clamp(2, 12);
        final width = (room - gap * (columns - 1)) / columns;
        return GridView.builder(
          padding: padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
            // A square picture, and room for two lines at any text size.
            mainAxisExtent: width + 8 + text.scale(14) * 1.5 * 2.2,
          ),
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        );
      },
    );
  }
}

/// A picture with a name and a line of detail under it.
class CoverCard extends StatelessWidget {
  const CoverCard({
    super.key,
    required this.title,
    required this.icon,
    required this.onTap,
    this.cover,
    this.detail,
  });

  final String title;

  /// Stands in when there is no [cover].
  final IconData icon;
  final Widget? cover;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: [title, ?detail].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox.expand(
                  child:
                      cover ??
                      ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Icon(icon, size: 36),
                      ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            if (detail case final detail?)
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}
