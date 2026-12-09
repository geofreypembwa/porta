import 'dart:math' as math;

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
/// portrait, with square edges and a "← Title" header. The back arrow closes
/// the panel, or returns to the page that opened this one. A [body] panel
/// (a long list) takes a fixed height; a [children] panel sizes to its
/// content. Changing [title] (another page) cross-fades the contents.
class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.title,
    required this.landscape,
    required this.size,
    required this.onBack,
    this.backTooltip = 'Close',
    this.showHeader = true,
    this.children = const [],
    this.body,
    this.actions = const [],
  });

  final String title;
  final bool landscape;
  final Size size;
  final VoidCallback onBack;
  final String backTooltip;
  final bool showHeader;
  final List<Widget> children;
  final Widget? body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fixed = body != null;
    final width = landscape
        ? (size.width * 0.38).clamp(300.0, 400.0)
        : size.width;
    final height = landscape ? size.height : size.height * 0.6;
    final content = Column(
      key: ValueKey(title),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: backTooltip,
                  icon: const Icon(Icons.arrow_back),
                  onPressed: onBack,
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        if (fixed)
          Expanded(child: body!)
        else
          Flexible(
            // Every row starts 20 dp in, like the headings and dividers;
            // switch rows would otherwise keep Material's 16.
            child: ListTileTheme.merge(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.only(top: showHeader ? 0 : 12, bottom: 16),
                children: children,
              ),
            ),
          ),
      ],
    );
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: title,
      child: Material(
        color: const Color(0xEB111114),
        child: SizedBox(
          width: width,
          height: landscape || fixed ? height : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: SafeArea(
              left: false,
              top: landscape,
              child: AnimatedSize(
                duration: overlayMotion(context, 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.bottomCenter,
                child: AnimatedSwitcher(
                  duration: overlayMotion(context, 220),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(
                        begin: const Offset(0.08, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.topCenter,
                    children: [...previous, ?current],
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row that opens another page of a panel: a title, an optional value
/// under it, and a chevron.
class PanelLink extends StatelessWidget {
  const PanelLink({
    super.key,
    required this.title,
    this.value,
    required this.onTap,
  });

  final String title;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    title: Text(title),
    subtitle: value == null
        ? null
        : Text(value!, maxLines: 1, overflow: TextOverflow.ellipsis),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: onTap,
  );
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
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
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

/// The width a toolbar [PanelAction] needs so that its [label] breaks only
/// between words: the longest word at the label size, and at least [min].
/// "Background play" then shows as "Background" over "play", never
/// "Backgroun" over "d play".
double panelLabelWidth(BuildContext context, String label, {double min = 72}) {
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  );
  // Measure in the font the label is drawn in (PORTA's body font), not
  // Flutter's default, which is narrower.
  final style = DefaultTextStyle.of(context).style.merge(
    TextStyle(
      fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      fontSize: 12,
      height: 1.2,
    ),
  );
  var widest = 0.0;
  for (final word in label.split(' ')) {
    painter.text = TextSpan(text: word, style: style);
    painter.layout();
    if (painter.width > widest) widest = painter.width;
  }
  painter.dispose();
  // PanelAction pads its label by 2 on each side; 4 more keeps rounding
  // from breaking a word that only just fits.
  return math.max(min, widest.ceilToDouble() + 8);
}

/// A round button with a label under it, as in the player's toolbar and
/// panels. It shows an [icon] or a short [text] such as "16:9". A [toggle]
/// action shows its state in the accent colour and reports it to screen
/// readers.
class PanelAction extends StatelessWidget {
  const PanelAction({
    super.key,
    this.icon,
    this.text,
    this.label,
    required this.onTap,
    this.selected = false,
    this.toggle = false,
    this.diameter = 46,
    this.semanticsLabel,
  });

  final IconData? icon;
  final String? text;
  final String? label;
  final VoidCallback? onTap;
  final bool selected;
  final bool toggle;
  final double diameter;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final motion = overlayMotion(context, 200);
    final foreground = onTap == null
        ? Colors.white38
        : selected
        ? const Color(0xFF241308)
        : Colors.white;
    return Semantics(
      button: true,
      toggled: toggle ? selected : null,
      selected: toggle ? null : selected,
      label: semanticsLabel ?? label ?? text,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: motion,
                curve: Curves.easeOut,
                width: diameter,
                height: diameter,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? portaEmber
                      : Colors.white.withValues(alpha: 0.12),
                ),
                child: icon != null
                    ? Icon(icon, size: 22, color: foreground)
                    : Text(
                        text ?? '',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: (text?.length ?? 0) > 4 ? 11.5 : 13,
                          fontWeight: FontWeight.w600,
                          color: foreground,
                        ),
                      ),
              ),
              if (label != null) ...[
                const SizedBox(height: 6),
                Text(
                  label!,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    color: onTap == null
                        ? Colors.white38
                        : selected
                        ? portaEmber
                        : Colors.white,
                  ),
                ),
              ],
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
          SizedBox(
            width: 4,
            height: 96,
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
          const SizedBox(height: 10),
          Icon(icon, color: Colors.white, size: 20),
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

/// A short message near the bottom of the picture, such as "Switched to
/// 16:9 aspect ratio."
class PlayerToast extends StatelessWidget {
  const PlayerToast({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xD9202024),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(10, 9, 18, 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.play_circle_outline_rounded,
            color: portaEmber,
            size: 20,
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
        ],
      ),
    ),
  );
}
