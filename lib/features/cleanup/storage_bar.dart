import 'package:material_ui/material_ui.dart';

import '../../shared/file_labels.dart';
import 'clean_up_data.dart';

/// One colour per kind, in a fixed order, checked to stay apart for people who
/// see colour differently. Every colour also has its name and size under the
/// bar.
Color _colorOf(FileKind kind, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return Color(switch (kind) {
    FileKind.images => dark ? 0xFF338CED : 0xFF257DE0,
    FileKind.videos => dark ? 0xFFE76624 : 0xFFF47230,
    FileKind.audio => dark ? 0xFF00A888 : 0xFF00B894,
    FileKind.documents => dark ? 0xFFD28E05 : 0xFFF2A600,
    FileKind.other => dark ? 0xFFE24D8B : 0xFFEE7FAC,
  });
}

/// What takes up the storage: one bar, then each part by name and size. A
/// kind can be tapped to see its files.
class StorageBar extends StatelessWidget {
  const StorageBar({
    super.key,
    required this.bytes,
    required this.onKind,
    this.total = 0,
    this.rest = 0,
    this.restLabel = 'Apps and system',
  });

  /// Bytes by [FileKind.name].
  final Map<String, int> bytes;

  /// All the room there is, or 0 when Android cannot say: the bar then shows
  /// only the kinds.
  final int total;

  /// Used, but by nothing listed here.
  final int rest;
  final String restLabel;
  final ValueChanged<FileKind> onKind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final parts = [
      for (final kind in FileKind.values)
        if ((bytes[kind.name] ?? 0) > 0) (kind, bytes[kind.name]!),
    ];
    final counted = parts.fold(rest, (sum, part) => sum + part.$2);
    if (counted == 0) return const SizedBox.shrink();
    final free = total > counted ? total - counted : 0;
    // Nothing that is there becomes too thin to see.
    final least = (counted + free) ~/ 100;
    final restColor = theme.colorScheme.outline;
    Widget part(Color color, int size) => Expanded(
      flex: size > least ? size : least + 1,
      child: ColoredBox(color: color),
    );
    Widget swatch(Color color) => SizedBox.square(
      dimension: 14,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(4),
        ),
      ),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 16,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 2,
                  children: [
                    for (final (kind, size) in parts)
                      part(_colorOf(kind, theme.brightness), size),
                    if (rest > 0) part(restColor, rest),
                    if (free > 0)
                      part(theme.colorScheme.surfaceContainerHighest, free),
                  ],
                ),
              ),
            ),
          ),
        ),
        for (final (kind, size) in parts)
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            leading: swatch(_colorOf(kind, theme.brightness)),
            title: Text(kind.label),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Text(sizeLabel(size)),
                const Icon(Icons.chevron_right),
              ],
            ),
            onTap: () => onKind(kind),
          ),
        if (rest > 0)
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            leading: swatch(restColor),
            title: Text(restLabel),
            trailing: Padding(
              // Level with the sizes that have a chevron after them.
              padding: const EdgeInsets.only(right: 28),
              child: Text(sizeLabel(rest)),
            ),
          ),
      ],
    );
  }
}
