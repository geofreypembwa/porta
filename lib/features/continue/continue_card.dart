import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import 'continue_actions.dart';
import 'continue_entries.dart';
import 'continue_screen.dart';

/// One card: what it is, where it stopped and how far that is.
class ContinueCard extends StatelessWidget {
  const ContinueCard({super.key, required this.entry, required this.actions});

  final ContinueEntry entry;
  final ContinueActions actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = PortaPalette.of(context);
    final (icon, tint) = switch (entry.kind) {
      ContinueKind.listening => (Icons.headphones_outlined, palette.amber),
      ContinueKind.watching => (Icons.play_circle_outline, palette.clay),
      ContinueKind.reading => (Icons.auto_stories_outlined, palette.moss),
    };
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: palette.border),
      ),
      child: Stack(
        children: [
          Semantics(
            button: true,
            label:
                'Continue ${entry.kind.label.toLowerCase()} ${entry.title}, ${entry.detail}',
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => actions.resume(context, entry),
              onLongPress: () => actions.menu(context, entry),
              onSecondaryTap: () => actions.menu(context, entry),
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
                    // The title takes what room is left, so large text
                    // shortens it rather than spilling over.
                    Expanded(
                      child: Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    Text(
                      entry.detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: entry.progress ?? 0,
                        minHeight: 5,
                        color: tint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Remove ${entry.title} from Continue',
              icon: const Icon(Icons.close, size: 20),
              onPressed: () =>
                  actions.remove(context, [entry], 'Removed from Continue.'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cards side by side.
class ContinueRow extends StatelessWidget {
  const ContinueRow({
    super.key,
    required this.entries,
    required this.actions,
    this.padding = EdgeInsets.zero,
  });

  final List<ContinueEntry> entries;
  final ContinueActions actions;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return SizedBox(
      height: 148 + (scale - 1).clamp(0, 2) * 84,
      child: ListView.separated(
        padding: padding,
        scrollDirection: Axis.horizontal,
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) => SizedBox(
          width: 252,
          child: ContinueCard(entry: entries[index], actions: actions),
        ),
      ),
    );
  }
}

/// A section's own row: one kind, hidden when there is nothing to continue.
class ContinueSection extends StatelessWidget {
  const ContinueSection({
    super.key,
    required this.kind,
    required this.actions,
    this.only,
  });

  final ContinueKind kind;
  final ContinueActions actions;

  /// Shows only these, such as films. See all would hold the others too, so
  /// it is left out.
  final bool Function(ContinueEntry entry)? only;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: actions.source.listenable,
    builder: (context, _) {
      // The paused queue already shows in the mini player.
      final entries = [
        for (final entry in actions.source.entries(kind: kind))
          if (!entry.queue && (only?.call(entry) ?? true)) entry,
      ];
      if (entries.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 8, only == null ? 0 : 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Continue ${kind.label.toLowerCase()}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (only == null)
                  TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => ContinueScreen(
                          actions: ContinueHost.actions ?? actions,
                          kind: kind,
                        ),
                      ),
                    ),
                    child: const Text('See all'),
                  ),
              ],
            ),
          ),
          ContinueRow(
            entries: entries.take(12).toList(),
            actions: actions,
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          const SizedBox(height: 8),
        ],
      );
    },
  );
}
