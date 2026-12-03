import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';

/// Everything drawn over the picture uses the dark theme, whatever the app
/// theme is, so it stays readable on any video.
final videoOverlayTheme = portaTheme(Brightness.dark);

/// The length of an overlay animation; instant when the system asks for
/// reduced motion.
Duration overlayMotion(BuildContext context, [int milliseconds = 260]) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: milliseconds);

/// A panel over the picture: on the right in landscape, along the bottom in
/// portrait. Short panels size to their content; [itemBuilder] panels (long
/// lists) take a fixed height and build rows lazily.
class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.title,
    required this.landscape,
    required this.size,
    required this.onClose,
    this.children = const [],
    this.header = const [],
    this.actions = const [],
    this.itemCount = 0,
    this.itemBuilder,
  });

  final String title;
  final bool landscape;
  final Size size;
  final VoidCallback onClose;
  final List<Widget> children;

  /// Fixed rows above a lazy list.
  final List<Widget> header;
  final List<Widget> actions;
  final int itemCount;
  final IndexedWidgetBuilder? itemBuilder;

  @override
  Widget build(BuildContext context) {
    const radius = Radius.circular(24);
    final theme = Theme.of(context);
    final lazy = itemBuilder != null;
    final width = landscape
        ? (size.width * 0.46).clamp(300.0, 420.0)
        : size.width;
    final height = landscape ? size.height : size.height * 0.6;
    final body = lazy
        ? ListView.builder(
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: header.length + itemCount,
            itemBuilder: (context, index) => index < header.length
                ? header[index]
                : itemBuilder!(context, index - header.length),
          )
        : ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 16),
            children: children,
          );
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: title,
      child: Material(
        color: const Color(0xF516161A),
        shape: RoundedRectangleBorder(
          borderRadius: landscape
              ? const BorderRadius.horizontal(left: radius)
              : const BorderRadius.vertical(top: radius),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          height: landscape || lazy ? height : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: SafeArea(
              left: false,
              top: landscape,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!landscape)
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(top: 10),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 6, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        ...actions,
                        IconButton(
                          tooltip: 'Close',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: onClose,
                        ),
                      ],
                    ),
                  ),
                  if (lazy) Expanded(child: body) else Flexible(child: body),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small heading inside a [PlayerPanel].
class PanelHeading extends StatelessWidget {
  const PanelHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// Actions laid out in even columns, four or more per row.
class PanelGrid extends StatelessWidget {
  const PanelGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: LayoutBuilder(
      builder: (context, bounds) {
        final columns = (bounds.maxWidth / 84).floor().clamp(3, 6);
        final width = bounds.maxWidth / columns;
        return Wrap(
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    ),
  );
}

/// A round icon with a label under it. A [toggle] action shows its state in
/// the accent colour and reports it to screen readers.
class PanelAction extends StatelessWidget {
  const PanelAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.toggle = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final bool toggle;

  @override
  Widget build(BuildContext context) {
    final motion = overlayMotion(context, 200);
    return Semantics(
      toggled: toggle ? selected : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: motion,
                curve: Curves.easeOut,
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? portaEmber.withValues(alpha: 0.24)
                      : Colors.white.withValues(alpha: 0.08),
                ),
                child: Icon(
                  icon,
                  size: 22,
                  color: onTap == null
                      ? Colors.white38
                      : selected
                      ? portaEmber
                      : Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.2,
                  color: onTap == null ? Colors.white38 : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A vertical level meter shown at the screen edge while a swipe changes
/// volume or brightness.
class LevelBar extends StatelessWidget {
  const LevelBar({super.key, required this.icon, required this.level});

  final IconData icon;
  final double level;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 20),
          const SizedBox(height: 10),
          SizedBox(
            width: 6,
            height: 132,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  const ColoredBox(
                    color: Colors.white24,
                    child: SizedBox.expand(),
                  ),
                  AnimatedFractionallySizedBox(
                    duration: overlayMotion(context, 90),
                    heightFactor: level.clamp(0.0, 1.0),
                    widthFactor: 1,
                    child: const ColoredBox(color: portaEmber),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// A dark rounded label over the picture.
class HudPill extends StatelessWidget {
  const HudPill({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xB3000000),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: child,
      ),
    ),
  );
}
