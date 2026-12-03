import 'package:material_ui/material_ui.dart';

enum BriskArtwork {
  gateway('hero.webp', Color(0xFF301B14)),
  photos('photo.webp', Color(0xFF50391E)),
  videos('video.webp', Color(0xFF4C2419)),
  audio('audio.webp', Color(0xFF292D18));

  const BriskArtwork(this.filename, this.veil);
  final String filename;
  final Color veil;
}

/// The supplied decorative artwork stays underneath the text and controls.
class BriskArtPanel extends StatelessWidget {
  const BriskArtPanel({
    super.key,
    required this.artwork,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = 14,
    this.emphasis = false,
  });

  final BriskArtwork artwork;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool emphasis;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: DecoratedBox(
      decoration: BoxDecoration(color: artwork.veil),
      child: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/brisk/${artwork.filename}',
              fit: BoxFit.cover,
              alignment: Alignment.centerRight,
              excludeFromSemantics: true,
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  stops: const [0, .30, 1],
                  colors: [
                    artwork.veil,
                    artwork.veil.withValues(alpha: .96),
                    artwork.veil.withValues(alpha: emphasis ? .27 : .64),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: padding,
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: Color(0xFFFFF5E9)),
              child: IconTheme.merge(
                data: const IconThemeData(color: Color(0xFFFFF5E9)),
                child: child,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class BriskWorkspaceBanner extends StatelessWidget {
  const BriskWorkspaceBanner({
    super.key,
    required this.title,
    required this.artwork,
    this.detail,
    this.minHeight,
    this.verticalPadding = 14,
  });

  final String title;
  final BriskArtwork artwork;
  final String? detail;
  final double? minHeight;
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return BriskArtPanel(
      artwork: artwork,
      emphasis: true,
      padding: EdgeInsets.symmetric(
        horizontal: wide ? 26 : 16,
        vertical: wide ? 14 : verticalPadding,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: wide ? 126 : (minHeight ?? 82)),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style:
                    (wide
                            ? Theme.of(context).textTheme.displaySmall
                            : Theme.of(context).textTheme.headlineMedium)
                        ?.copyWith(color: const Color(0xFFFFF5E9)),
              ),
              if (detail != null) ...[const SizedBox(height: 4), Text(detail!)],
            ],
          ),
        ),
      ),
    );
  }
}
