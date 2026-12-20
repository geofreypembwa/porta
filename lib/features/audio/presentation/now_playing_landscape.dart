import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import 'now_playing_pull_up_bar.dart';

/// Now Playing for a screen that is wider than it is tall, such as a phone
/// held sideways. The cover sits on the left, the details, seek bar and
/// transport beside it, and Equalizer, Lyrics or Queue open in a pane on the
/// right instead of rising over the player. Nothing here scrolls the player
/// itself, so every control stays in reach.
class NowPlayingLandscape extends StatelessWidget {
  const NowPlayingLandscape({
    super.key,
    required this.artwork,
    required this.details,
    required this.progress,
    required this.transport,
    required this.destination,
    required this.onSelect,
    required this.onCollapse,
    this.pane,
  });

  /// The cover, built for the square it is given.
  final Widget Function(double size) artwork;

  /// Title, artist, album, favourite star and menu.
  final Widget details;

  /// The seek bar with its times.
  final Widget progress;

  /// The play, skip, shuffle and repeat row.
  final Widget transport;

  /// The destination that is open, or null.
  final NowPlayingSheetKind? destination;

  /// Opens a destination, or closes it when it is already the open one.
  final ValueChanged<NowPlayingSheetKind> onSelect;

  /// Leaves the player.
  final VoidCallback onCollapse;

  /// The destination's content, shown in the pane when one is open.
  final Widget? pane;

  static const _destinations = [
    (NowPlayingSheetKind.eq, Icons.tune_rounded, 'Equalizer'),
    (NowPlayingSheetKind.lyrics, Icons.lyrics_outlined, 'Lyrics'),
    (NowPlayingSheetKind.queue, Icons.queue_music_rounded, 'Queue'),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        const gap = 18.0;
        // The cover gives up some width while a pane is open, so the controls
        // keep room beside it.
        final artSize = math
            .min(
              bounds.maxHeight - 28,
              bounds.maxWidth * (pane == null ? 0.34 : 0.26),
            )
            .clamp(96.0, 380.0);
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 30),
            details,
            const SizedBox(height: 6),
            SizedBox(height: 62, child: progress),
            SizedBox(height: 80, child: transport),
            const SizedBox(height: 4),
            LayoutBuilder(
              builder: (context, box) {
                // Icons alone when the column is too narrow for the names.
                final compact = box.maxWidth < 440;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final (kind, icon, label) in _destinations)
                      Tooltip(
                        message: label,
                        child: Semantics(
                          button: true,
                          selected: destination == kind,
                          label: label,
                          child: ExcludeSemantics(
                            child: FilledButton.tonal(
                              key: ValueKey('landscape-$label'),
                              style: FilledButton.styleFrom(
                                minimumSize: Size(compact ? 44 : 0, 40),
                                padding: EdgeInsets.symmetric(
                                  horizontal: compact ? 12 : 14,
                                ),
                                backgroundColor: destination == kind
                                    ? Theme.of(context).colorScheme.primary
                                    : palette.raised,
                                foregroundColor: destination == kind
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : palette.text,
                              ),
                              onPressed: () => onSelect(kind),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(icon, size: 18),
                                  if (!compact) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      label,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: artSize,
                    height: artSize,
                    child: artwork(artSize),
                  ),
                ],
              ),
              const SizedBox(width: gap),
              Expanded(
                flex: 5,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: SingleChildScrollView(child: controls),
                      ),
                    ),
                    Positioned(
                      left: -8,
                      top: -4,
                      child: IconButton(
                        tooltip: 'Collapse',
                        onPressed: onCollapse,
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                    ),
                  ],
                ),
              ),
              if (pane != null) ...[
                const SizedBox(width: gap),
                Expanded(
                  flex: 5,
                  child: Material(
                    key: const ValueKey('landscape-pane'),
                    color: palette.raised.withValues(alpha: 0.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                      side: BorderSide(color: palette.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: pane,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
