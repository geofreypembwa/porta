import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/link.dart';

import 'gateway_mark.dart';
import 'reveal.dart';
import 'site_theme.dart';

final releasesUrl = Uri.parse(
  'https://github.com/geofreypembwa/porta/releases/latest',
);
final sourceUrl = Uri.parse('https://github.com/geofreypembwa/porta');

const _tagline = 'Everything you keep, within reach.';

class LandingPage extends StatefulWidget {
  const LandingPage({super.key, required this.onToggleTheme});

  final void Function(Brightness current) onToggleTheme;

  @override
  State<LandingPage> createState() => _LandingPageState();
}

class _LandingPageState extends State<LandingPage> {
  final _scroll = ScrollController();
  final _features = GlobalKey();
  final _privacy = GlobalKey();
  final _download = GlobalKey();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _goTo(GlobalKey key) async {
    final target = key.currentContext;
    if (target == null) return;
    final still = MediaQuery.disableAnimationsOf(context);
    await Scrollable.ensureVisible(
      target,
      duration: still ? Duration.zero : const Duration(milliseconds: 900),
      curve: Curves.easeInOutCubic,
      alignment: .04,
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 860;
    final gutter = wide ? 40.0 : 22.0;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              controller: _scroll,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 96),
                        _Hero(wide: wide, onMore: () => _goTo(_features)),
                        SizedBox(height: wide ? 120 : 84),
                        _Features(key: _features, wide: wide),
                        SizedBox(height: wide ? 96 : 72),
                        _Everyday(wide: wide),
                        SizedBox(height: wide ? 120 : 84),
                        _Privacy(key: _privacy, wide: wide),
                        SizedBox(height: wide ? 120 : 84),
                        _Download(key: _download, wide: wide),
                        const SizedBox(height: 72),
                        const _Footer(),
                        const SizedBox(height: 36),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _TopBar(
            scroll: _scroll,
            wide: wide,
            gutter: gutter,
            onDownload: () => _goTo(_download),
            onToggleTheme: widget.onToggleTheme,
          ),
        ],
      ),
    );
  }
}

// Top bar -------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.scroll,
    required this.wide,
    required this.gutter,
    required this.onDownload,
    required this.onToggleTheme,
  });

  final ScrollController scroll;
  final bool wide;
  final double gutter;
  final VoidCallback onDownload;
  final void Function(Brightness) onToggleTheme;

  @override
  Widget build(BuildContext context) {
    final p = SitePalette.of(context);
    final theme = Theme.of(context);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: ListenableBuilder(
        listenable: scroll,
        builder: (context, _) {
          final offset = scroll.hasClients ? scroll.offset : 0.0;
          final solid = (offset / 80).clamp(0.0, 1.0);
          return DecoratedBox(
            decoration: BoxDecoration(
              color: p.background.withValues(alpha: .92 * solid),
              border: Border(
                bottom: BorderSide(color: p.border.withValues(alpha: solid)),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: gutter,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        const GatewayMark(size: 30),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'PORTA',
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: theme.textTheme.titleLarge?.copyWith(
                              letterSpacing: .8,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (wide) _TextLink(label: 'Source', uri: sourceUrl),
                        IconButton(
                          tooltip: theme.brightness == Brightness.dark
                              ? 'Light theme'
                              : 'Dark theme',
                          onPressed: () => onToggleTheme(theme.brightness),
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 300),
                            child: Icon(
                              theme.brightness == Brightness.dark
                                  ? Icons.light_mode_outlined
                                  : Icons.dark_mode_outlined,
                              key: ValueKey(theme.brightness),
                              color: p.muted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        FilledButton(
                          onPressed: onDownload,
                          style: _pill(context, compact: !wide),
                          child: const Text('Download'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

ButtonStyle _pill(
  BuildContext context, {
  bool large = false,
  bool compact = false,
}) => FilledButton.styleFrom(
  shape: const StadiumBorder(),
  padding: EdgeInsets.symmetric(
    horizontal: large ? 28 : (compact ? 16 : 20),
    vertical: large ? 18 : 12,
  ),
  textStyle: TextStyle(
    fontFamily: 'Inter',
    fontWeight: FontWeight.w700,
    fontSize: large ? 16 : 14,
  ),
);

// Hero ----------------------------------------------------------------------

class _Hero extends StatelessWidget {
  const _Hero({required this.wide, required this.onMore});

  final bool wide;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = SitePalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Reveal(
          child: Text(
            wide ? _tagline.replaceFirst(', ', ',\n') : _tagline,
            textAlign: TextAlign.center,
            style: theme.textTheme.displayLarge?.copyWith(
              fontSize: wide ? 68 : 38,
              height: 1.05,
            ),
          ),
        ),
        const SizedBox(height: 22),
        Reveal(
          delay: const Duration(milliseconds: 120),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Text(
                'PORTA opens your photos, music, videos and documents right '
                'on your phone. No account, no ads, no tracking, and your '
                'original files are never changed unless you say so.',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: 'Inter',
                  fontWeight: FontWeight.w400,
                  fontSize: wide ? 19 : 17,
                  height: 1.55,
                  color: p.muted,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 34),
        Reveal(
          delay: const Duration(milliseconds: 240),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              _LinkButton(
                label: 'Download for Android',
                uri: releasesUrl,
                filled: true,
                large: true,
              ),
              TextButton(
                onPressed: onMore,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 18,
                  ),
                  shape: const StadiumBorder(),
                  foregroundColor: p.text,
                  textStyle: const TextStyle(
                    fontFamily: 'Inter',
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
                child: const Text('See what it does'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Reveal(
          delay: const Duration(milliseconds: 320),
          child: Text(
            'Free · Android 7 or newer',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
          ),
        ),
        SizedBox(height: wide ? 64 : 44),
        Reveal(
          delay: const Duration(milliseconds: 200),
          rise: 28,
          child: _ArtPanel(
            image: 'hero',
            veil: const Color(0xFF301B14),
            aspect: wide ? 2.6 : 1.5,
            radius: wide ? 32 : 22,
            child: Center(
              child: GatewayMark(
                size: wide ? 96 : 64,
                inner: const Color(0xFFFBF5EB),
                outer: const Color(0xFFFFAC63),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// Features ------------------------------------------------------------------

class _Feature {
  const _Feature(
    this.image,
    this.veil,
    this.title,
    this.lead,
    this.points, {
    this.align = Alignment.center,
  });

  final String image;
  final Color veil;
  final String title;
  final String lead;
  final List<String> points;
  final Alignment align;
}

const _features = [
  _Feature(
    'audio',
    Color(0xFF292D18),
    'Music',
    'A player that stays out of your way.',
    [
      'Gapless playback and crossfade',
      'Synced lyrics, a 10-band equalizer and volume boost',
      'Sleep timer, A–B repeat and a yearly listening recap',
    ],
  ),
  _Feature(
    'video',
    Color(0xFF4C2419),
    'Video',
    'One player, wherever you watch.',
    [
      'Clips, movies, series and music videos, each in its own view',
      'Subtitles in your own style, audio tracks and chapters',
      'One player for portrait, full screen and picture-in-picture',
    ],
  ),
  _Feature('photo', Color(0xFF50391E), 'Photos', 'Your days, kept close.', [
    'A gallery by day, with memories and your own albums',
    'An editor that always saves a new picture',
    'Zoom, details, slideshow and smaller copies',
  ]),
  _Feature('hero', Color(0xFF301B14), 'Documents', 'Read what you keep.', [
    'PDF with search, highlights, notes and page tools',
    'Word, Excel and PowerPoint previews, printing and PDF copies',
    'Text, code and web pages, opened safely',
  ], align: Alignment.centerRight),
];

class _Features extends StatelessWidget {
  const _Features({super.key, required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          wide: wide,
          title: 'Four kinds of files. One calm place.',
          body:
              'Pick a file and it opens. PORTA works from the files already on '
              'your device, so there is nothing to import and nothing to sign '
              'in to.',
        ),
        SizedBox(height: wide ? 56 : 36),
        LayoutBuilder(
          builder: (context, box) {
            final columns = wide ? 2 : 1;
            const gap = 20.0;
            final width = (box.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (i, f) in _features.indexed)
                  SizedBox(
                    width: width,
                    child: Reveal(
                      delay: Duration(milliseconds: wide ? (i % 2) * 120 : 0),
                      child: _FeatureCard(feature: f),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({required this.feature});

  final _Feature feature;

  @override
  Widget build(BuildContext context) {
    final p = SitePalette.of(context);
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ArtPanel(
            image: feature.image,
            veil: feature.veil,
            aspect: 2.4,
            radius: 25,
            align: feature.align,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Text(
                feature.title,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: const Color(0xFFFBF5EB),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(feature.lead, style: theme.textTheme.titleMedium),
                const SizedBox(height: 14),
                for (final point in feature.points)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 8, right: 12),
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: p.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            point,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: p.muted,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// Everyday ------------------------------------------------------------------

class _Everyday extends StatelessWidget {
  const _Everyday({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _SectionTitle(
        wide: wide,
        title: 'Made for every day.',
        body: 'The same menu, search and bin for every kind of file.',
      ),
      SizedBox(height: wide ? 56 : 36),
      _Trio(
        wide: wide,
        items: const [
          (
            Icons.play_circle_outline,
            'Carry on where you were',
            'Videos, documents and long recordings resume from Home. Hold a '
                'file to look inside before opening it.',
          ),
          (
            Icons.cleaning_services_outlined,
            'Make room, carefully',
            'Clean up shows the largest and identical files. Nothing is chosen '
                'for you.',
          ),
          (
            Icons.lock_outline,
            'Haven, for private files',
            'A PIN-locked place on Android. Files there are locked, not '
                'encrypted, and uninstalling PORTA deletes them.',
          ),
        ],
      ),
    ],
  );
}

// Privacy -------------------------------------------------------------------

class _Privacy extends StatelessWidget {
  const _Privacy({super.key, required this.wide});

  final bool wide;

  static const _items = [
    (
      Icons.wifi_off_outlined,
      'Works offline',
      'Everything above runs on your device. PORTA does not need the internet '
          'to open a file.',
    ),
    (
      Icons.folder_open_outlined,
      'Your files stay yours',
      'PORTA never edits an original. Renaming, moving and deleting happen '
          'only when you ask, and deleting can go to a bin first.',
    ),
    (
      Icons.toggle_off_outlined,
      'Online only if you ask',
      'Update checks, lyrics and film details stay off until you turn them '
          'on. A network activity list shows what was sent.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          wide: wide,
          title: 'Private by default.',
          body:
              'No account, no ads, no analytics. That is a promise the '
              'code keeps: PORTA cannot go online until you let it.',
        ),
        SizedBox(height: wide ? 56 : 36),
        _Trio(wide: wide, items: _items),
      ],
    );
  }
}

/// Three short points, side by side on a wide screen.
class _Trio extends StatelessWidget {
  const _Trio({required this.wide, required this.items});

  final bool wide;
  final List<(IconData, String, String)> items;

  @override
  Widget build(BuildContext context) {
    final p = SitePalette.of(context);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final columns = wide ? 3 : 1;
        const gap = 32.0;
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 36,
          children: [
            for (final (i, item) in items.indexed)
              SizedBox(
                width: width,
                child: Reveal(
                  delay: Duration(milliseconds: wide ? i * 140 : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: p.raised,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: p.border),
                        ),
                        child: Icon(item.$1, color: p.accent),
                      ),
                      const SizedBox(height: 18),
                      Text(item.$2, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(
                        item.$3,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: p.muted,
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// Download ------------------------------------------------------------------

class _Download extends StatelessWidget {
  const _Download({super.key, required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = SitePalette.of(context);
    final theme = Theme.of(context);
    return Reveal(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.raised,
          borderRadius: BorderRadius.circular(wide ? 36 : 26),
          border: Border.all(color: p.border),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 64 : 24,
            vertical: wide ? 64 : 36,
          ),
          child: Column(
            children: [
              const GatewayMark(size: 44),
              const SizedBox(height: 22),
              Text(
                'Get PORTA',
                textAlign: TextAlign.center,
                style: theme.textTheme.displayMedium?.copyWith(
                  fontSize: wide ? 44 : 32,
                ),
              ),
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Text(
                  'PORTA is shared as a signed app file on GitHub, not through '
                  'a store. Choose the file for your phone (most phones use '
                  'arm64-v8a) and compare it with the published checksums. '
                  'The first time, Android asks you to allow installs from '
                  'your browser.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: p.muted,
                    height: 1.6,
                  ),
                ),
              ),
              const SizedBox(height: 30),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  _LinkButton(
                    label: 'Download for Android',
                    uri: releasesUrl,
                    filled: true,
                    large: true,
                  ),
                  _LinkButton(
                    label: 'View the source',
                    uri: sourceUrl,
                    large: true,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Free · Android 7 or newer · Desktop builds from source',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Footer --------------------------------------------------------------------

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    final p = SitePalette.of(context);
    final theme = Theme.of(context);
    return Column(
      children: [
        Divider(color: p.border),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            const GatewayMark(size: 20),
            Text(
              'PORTA · A BRISK project',
              style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
            ),
            _TextLink(label: 'Source', uri: sourceUrl),
            _TextLink(label: 'Releases', uri: releasesUrl),
          ],
        ),
      ],
    );
  }
}

// Shared pieces -------------------------------------------------------------

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.wide,
    required this.title,
    required this.body,
  });

  final bool wide;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = SitePalette.of(context);
    final theme = Theme.of(context);
    return Reveal(
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.displayMedium?.copyWith(
              fontSize: wide ? 44 : 30,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: p.muted,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A picture from the app's own artwork under a warm veil, fading in once it
/// has loaded so nothing pops.
class _ArtPanel extends StatelessWidget {
  const _ArtPanel({
    required this.image,
    required this.veil,
    required this.aspect,
    required this.radius,
    this.align = Alignment.center,
    this.child,
  });

  final String image;
  final Color veil;
  final double aspect;
  final double radius;
  final Alignment align;
  final Widget? child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: AspectRatio(
      aspectRatio: aspect,
      child: DecoratedBox(
        decoration: BoxDecoration(color: veil),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              'assets/brisk/$image.webp',
              fit: BoxFit.cover,
              alignment: align,
              excludeFromSemantics: true,
              frameBuilder: (context, child, frame, sync) => AnimatedOpacity(
                opacity: sync || frame != null ? 1 : 0,
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOut,
                child: child,
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    veil.withValues(alpha: .10),
                    veil.withValues(alpha: .62),
                  ],
                ),
              ),
            ),
            if (child != null)
              Padding(padding: const EdgeInsets.all(22), child: child),
          ],
        ),
      ),
    ),
  );
}

/// A pill button that is a real link, so it opens in a new tab and can be
/// copied, middle-clicked and read by a screen reader as a link.
class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.label,
    required this.uri,
    this.filled = false,
    this.large = false,
  });

  final String label;
  final Uri uri;
  final bool filled;
  final bool large;

  @override
  Widget build(BuildContext context) => Link(
    uri: uri,
    target: LinkTarget.blank,
    builder: (context, followLink) {
      final p = SitePalette.of(context);
      return filled
          ? FilledButton(
              onPressed: followLink,
              style: _pill(context, large: large),
              child: Text(label),
            )
          : OutlinedButton(
              onPressed: followLink,
              style: OutlinedButton.styleFrom(
                shape: const StadiumBorder(),
                side: BorderSide(color: p.border),
                foregroundColor: p.text,
                padding: EdgeInsets.symmetric(
                  horizontal: large ? 28 : 20,
                  vertical: large ? 18 : 12,
                ),
                textStyle: TextStyle(
                  fontFamily: 'Inter',
                  fontWeight: FontWeight.w600,
                  fontSize: large ? 16 : 14,
                ),
              ),
              child: Text(label),
            );
    },
  );
}

class _TextLink extends StatelessWidget {
  const _TextLink({required this.label, required this.uri});

  final String label;
  final Uri uri;

  @override
  Widget build(BuildContext context) => Link(
    uri: uri,
    target: LinkTarget.blank,
    builder: (context, followLink) => TextButton(
      onPressed: followLink,
      style: TextButton.styleFrom(
        foregroundColor: SitePalette.of(context).muted,
        textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 13),
      ),
      child: Text(label),
    ),
  );
}
