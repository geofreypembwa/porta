import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';

/// A transport toggle whose on-state is a tonal field plus the accent glyph,
/// so the state reads by shape as well as colour. The tooltip and the spoken
/// announcement after each press carry it too.
class TransportToggle extends StatelessWidget {
  const TransportToggle({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.on,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool on;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: on,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: 44,
          child: Material(
            // The artwork behind can be any colour, so the icon brings its own
            // ground: 3:1 against it even over pure white or black.
            color: on
                ? colors.primaryContainer
                : palette.background.withValues(alpha: .72),
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Icon(
                icon,
                size: 21,
                color: on ? colors.primary : palette.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A 44px circular icon action that stays bare without a background highlight
/// so it matches sibling toolbar icon buttons.
class NowPlayingIconAction extends StatelessWidget {
  const NowPlayingIconAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.foreground,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool selected;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: selected,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: 44,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Icon(icon, size: 22, color: foreground ?? palette.muted),
            ),
          ),
        ),
      ),
    );
  }
}
