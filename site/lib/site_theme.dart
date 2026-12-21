import 'package:material_ui/material_ui.dart';

/// The BRISK palette, the same values the app uses in
/// `lib/app/porta_theme.dart`: charcoal with warm brown surfaces for dark,
/// parchment for light, and ember as the accent in both.
class SitePalette extends ThemeExtension<SitePalette> {
  const SitePalette({
    required this.background,
    required this.surface,
    required this.raised,
    required this.text,
    required this.muted,
    required this.accent,
    required this.border,
  });

  static const dark = SitePalette(
    background: Color(0xFF100F0E),
    surface: Color(0xFF1B1815),
    raised: Color(0xFF24201B),
    text: Color(0xFFFBF5EB),
    muted: Color(0xFFC0B3A4),
    accent: Color(0xFFFFAC63),
    border: Color(0xFF3A332B),
  );

  static const light = SitePalette(
    background: Color(0xFFF9F3E9),
    surface: Color(0xFFFFFAF3),
    raised: Color(0xFFF0E5D7),
    text: Color(0xFF241A13),
    muted: Color(0xFF544538),
    accent: Color(0xFF8D3916),
    border: Color(0xFFDDCDB8),
  );

  final Color background;
  final Color surface;
  final Color raised;
  final Color text;
  final Color muted;
  final Color accent;
  final Color border;

  static SitePalette of(BuildContext context) =>
      Theme.of(context).extension<SitePalette>() ?? dark;

  @override
  SitePalette copyWith() => this;

  @override
  SitePalette lerp(SitePalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return SitePalette(
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      raised: mix(raised, other.raised),
      text: mix(text, other.text),
      muted: mix(muted, other.muted),
      accent: mix(accent, other.accent),
      border: mix(border, other.border),
    );
  }
}

const _body = 'Inter';
const _heading = 'Plus Jakarta Sans';

ThemeData siteTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final p = dark ? SitePalette.dark : SitePalette.light;
  final onAccent = dark ? p.background : p.surface;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: p.accent,
        brightness: brightness,
      ).copyWith(
        primary: p.accent,
        onPrimary: onAccent,
        surface: p.background,
        onSurface: p.text,
        onSurfaceVariant: p.muted,
        outline: p.muted,
        outlineVariant: p.border,
        surfaceTint: Colors.transparent,
      );
  final base = ThemeData.from(colorScheme: scheme);
  final text = base.textTheme.apply(
    fontFamily: _body,
    bodyColor: p.text,
    displayColor: p.text,
  );
  TextStyle? heading(TextStyle? s, {double spacing = -.2}) => s?.copyWith(
    fontFamily: _heading,
    fontWeight: FontWeight.w800,
    letterSpacing: spacing,
  );
  return base.copyWith(
    extensions: [p],
    scaffoldBackgroundColor: p.background,
    canvasColor: p.background,
    textTheme: text.copyWith(
      displayLarge: heading(
        text.displayLarge,
        spacing: -.9,
      )?.copyWith(wordSpacing: 4),
      displayMedium: heading(
        text.displayMedium,
        spacing: -.6,
      )?.copyWith(wordSpacing: 3),
      headlineLarge: heading(text.headlineLarge),
      headlineMedium: heading(text.headlineMedium),
      headlineSmall: heading(text.headlineSmall),
      titleLarge: heading(text.titleLarge),
      titleMedium: heading(text.titleMedium),
    ),
  );
}
