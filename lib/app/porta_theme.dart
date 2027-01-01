import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../shared/porta_motion.dart';

/// The ember accent used for the dark theme.
const portaEmber = Color(0xFFFFAC63);
const portaTagline = 'Everything you keep, within reach.';

/// The accent colours offered in Settings, each with a shade for light and one
/// for dark. A fixed set, so that `theme_test.dart` can promise readable text.
enum PortaAccent {
  ember('Ember', light: Color(0xFF8D3916), dark: portaEmber),
  rose('Rose', light: Color(0xFF93264C), dark: Color(0xFFFF9EB8)),
  violet('Violet', light: Color(0xFF5B3BA6), dark: Color(0xFFC9B3FF)),
  blue('Blue', light: Color(0xFF1A548F), dark: Color(0xFF96C7FF)),
  teal('Teal', light: Color(0xFF0B5958), dark: Color(0xFF72D8D0)),
  green('Green', light: Color(0xFF3A641F), dark: Color(0xFFA4DB7F));

  const PortaAccent(this.label, {required this.light, required this.dark});

  final String label;
  final Color light;
  final Color dark;

  Color of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// What a person chose in Appearance beside light or dark: the accent, and
/// whether the dark theme's background is true black.
typedef PortaLook = ({PortaAccent accent, bool black});

const PortaLook portaDefaultLook = (accent: PortaAccent.ember, black: false);

/// The accent for controls drawn over a picture or a video, which is dark
/// whatever the theme.
Color portaAccentOnDark(BuildContext context) =>
    PortaPalette.of(context).look.accent.dark;

/// The dark theme with the chosen look, for screens that are always dark.
ThemeData portaDarkOf(BuildContext context) =>
    portaTheme(Brightness.dark, PortaPalette.of(context).look);

/// The BRISK palette. Dark is charcoal with warm brown surfaces; light is
/// parchment. Ember is the accent unless another was chosen.
class PortaPalette extends ThemeExtension<PortaPalette> {
  const PortaPalette({
    required this.background,
    required this.surface,
    required this.raised,
    required this.text,
    required this.muted,
    required this.accent,
    required this.moss,
    required this.clay,
    required this.amber,
    required this.border,
    this.look = portaDefaultLook,
  });

  /// [dark] or [light] with the chosen accent, and black behind dark.
  factory PortaPalette.forLook(Brightness brightness, PortaLook look) {
    final isDark = brightness == Brightness.dark;
    final base = isDark ? dark : light;
    final black = isDark && look.black;
    return PortaPalette(
      background: black ? const Color(0xFF000000) : base.background,
      surface: black ? const Color(0xFF0E0D0B) : base.surface,
      raised: black ? const Color(0xFF171512) : base.raised,
      text: base.text,
      muted: base.muted,
      accent: look.accent.of(brightness),
      moss: base.moss,
      clay: base.clay,
      amber: base.amber,
      border: black ? const Color(0xFF2B2620) : base.border,
      look: look,
    );
  }

  static const dark = PortaPalette(
    background: Color(0xFF100F0E),
    surface: Color(0xFF1B1815),
    raised: Color(0xFF24201B),
    text: Color(0xFFFBF5EB),
    muted: Color(0xFFC0B3A4),
    accent: Color(0xFFFFAC63),
    moss: Color(0xFFCAD48C),
    clay: Color(0xFFF4A98A),
    amber: Color(0xFFEDC875),
    border: Color(0xFF3A332B),
  );

  /// Light mode defines background, surface, raised, text, muted and accent.
  /// Moss, clay and amber are darkened versions of the dark-mode accents so
  /// that they keep a readable contrast on parchment.
  static const light = PortaPalette(
    background: Color(0xFFF9F3E9),
    surface: Color(0xFFFFFAF3),
    raised: Color(0xFFF0E5D7),
    text: Color(0xFF241A13),
    muted: Color(0xFF544538),
    accent: Color(0xFF8D3916),
    moss: Color(0xFF59651F),
    clay: Color(0xFF9B4A2E),
    amber: Color(0xFF7A5A0C),
    border: Color(0xFFDDCDB8),
  );

  final Color background;
  final Color surface;
  final Color raised;
  final Color text;
  final Color muted;
  final Color accent;
  final Color moss;
  final Color clay;
  final Color amber;
  final Color border;
  final PortaLook look;

  /// The palette of the current theme.
  static PortaPalette of(BuildContext context) =>
      Theme.of(context).extension<PortaPalette>() ?? dark;

  @override
  PortaPalette copyWith() => this;

  @override
  PortaPalette lerp(PortaPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return PortaPalette(
      background: mix(background, other.background),
      surface: mix(surface, other.surface),
      raised: mix(raised, other.raised),
      text: mix(text, other.text),
      muted: mix(muted, other.muted),
      accent: mix(accent, other.accent),
      moss: mix(moss, other.moss),
      clay: mix(clay, other.clay),
      amber: mix(amber, other.amber),
      border: mix(border, other.border),
      look: t < .5 ? look : other.look,
    );
  }
}

/// System bars that let PORTA's own surfaces reach the edges of the display.
///
/// Both bars are transparent, so whatever a screen is painting — charcoal, a
/// cover wash, a palette — runs to the bottom of the window instead of stopping
/// at an opaque band the operating system drew. Icon brightness follows the
/// theme so the gesture handle and status icons stay visible either way, and
/// the contrast scrim is off because PORTA supplies the background itself.
SystemUiOverlayStyle portaSystemBars(Brightness brightness) {
  final icons = brightness == Brightness.dark
      ? Brightness.light
      : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarContrastEnforced: false,
  );
}

const _bodyFont = 'Inter';
const _headingFont = 'Plus Jakarta Sans';

final _themes = <(Brightness, PortaLook, TargetPlatform), ThemeData>{};

/// The theme for [brightness]. Each is built once: screens that are always
/// dark ask for theirs while building.
ThemeData portaTheme(
  Brightness brightness, [
  PortaLook look = portaDefaultLook,
]) => _themes[(brightness, look, defaultTargetPlatform)] ??= _buildTheme(
  brightness,
  look,
);

ThemeData _buildTheme(Brightness brightness, PortaLook look) {
  final dark = brightness == Brightness.dark;
  final palette = PortaPalette.forLook(brightness, look);
  final onAccent = dark ? palette.background : palette.surface;
  final colors =
      ColorScheme.fromSeed(
        seedColor: palette.accent,
        brightness: brightness,
      ).copyWith(
        primary: palette.accent,
        onPrimary: onAccent,
        primaryContainer: Color.alphaBlend(
          palette.accent.withValues(alpha: dark ? .24 : .16),
          palette.surface,
        ),
        onPrimaryContainer: dark ? palette.text : palette.accent,
        secondary: palette.moss,
        onSecondary: onAccent,
        secondaryContainer: Color.alphaBlend(
          palette.moss.withValues(alpha: dark ? .2 : .18),
          palette.surface,
        ),
        onSecondaryContainer: palette.text,
        tertiary: palette.clay,
        onTertiary: onAccent,
        tertiaryContainer: Color.alphaBlend(
          palette.clay.withValues(alpha: dark ? .2 : .16),
          palette.surface,
        ),
        onTertiaryContainer: palette.text,
        surface: palette.background,
        onSurface: palette.text,
        onSurfaceVariant: palette.muted,
        surfaceDim: palette.background,
        surfaceBright: palette.raised,
        surfaceContainerLowest: palette.background,
        surfaceContainerLow: palette.surface,
        surfaceContainer: palette.surface,
        surfaceContainerHigh: palette.raised,
        surfaceContainerHighest: palette.raised,
        outline: palette.muted,
        outlineVariant: palette.border,
        error: dark ? const Color(0xFFFFB4A8) : const Color(0xFFB3261E),
        onError: dark ? const Color(0xFF410002) : Colors.white,
        inverseSurface: palette.text,
        onInverseSurface: palette.background,
        inversePrimary: dark ? look.accent.light : look.accent.dark,
        surfaceTint: Colors.transparent,
        shadow: Colors.black,
      );
  final base = ThemeData.from(colorScheme: colors);
  final body = base.textTheme.apply(
    fontFamily: _bodyFont,
    bodyColor: palette.text,
    displayColor: palette.text,
  );
  TextStyle? heading(TextStyle? style) => style?.copyWith(
    fontFamily: _headingFont,
    fontWeight: FontWeight.w700,
    letterSpacing: -.2,
  );
  final card = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(20),
    side: BorderSide(color: palette.border),
  );
  return base.copyWith(
    extensions: [palette],
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: _PortaDesktopTransition(),
        TargetPlatform.macOS: _PortaDesktopTransition(),
        TargetPlatform.linux: _PortaDesktopTransition(),
        TargetPlatform.windows: _PortaDesktopTransition(),
      },
    ),
    scaffoldBackgroundColor: palette.background,
    canvasColor: palette.background,
    dividerColor: palette.border,
    dividerTheme: DividerThemeData(color: palette.border, space: 1),
    textTheme: body.copyWith(
      displayLarge: heading(body.displayLarge),
      displayMedium: heading(body.displayMedium),
      displaySmall: heading(body.displaySmall),
      headlineLarge: heading(body.headlineLarge),
      headlineMedium: heading(body.headlineMedium),
      headlineSmall: heading(body.headlineSmall),
      titleLarge: heading(body.titleLarge),
      titleMedium: heading(body.titleMedium),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.background,
      foregroundColor: palette.text,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      systemOverlayStyle: portaSystemBars(brightness),
    ),
    cardTheme: CardThemeData(
      color: palette.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: card,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: palette.muted,
      textColor: palette.text,
      selectedColor: palette.accent,
      selectedTileColor: colors.primaryContainer,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: colors.primaryContainer,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(
          fontFamily: _bodyFont,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: palette.text,
        ),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: palette.surface,
      indicatorColor: colors.primaryContainer,
      selectedIconTheme: IconThemeData(color: palette.accent),
      unselectedIconTheme: IconThemeData(color: palette.muted),
      selectedLabelTextStyle: TextStyle(
        fontFamily: _bodyFont,
        fontWeight: FontWeight.w700,
        color: palette.text,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontFamily: _bodyFont,
        color: palette.muted,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: palette.accent,
      unselectedLabelColor: palette.muted,
      indicatorColor: palette.accent,
      dividerColor: palette.border,
      labelStyle: const TextStyle(
        fontFamily: _bodyFont,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelStyle: const TextStyle(fontFamily: _bodyFont),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: palette.surface,
      selectedColor: colors.primaryContainer,
      side: BorderSide(color: palette.border),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(fontFamily: _bodyFont, color: palette.text),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.raised,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.border),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.raised,
      contentTextStyle: TextStyle(fontFamily: _bodyFont, color: palette.text),
      actionTextColor: palette.accent,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        side: BorderSide(color: palette.border),
        selectedBackgroundColor: colors.primaryContainer,
        selectedForegroundColor: palette.text,
        foregroundColor: palette.muted,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: onAccent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.text,
        side: BorderSide(color: palette.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? onAccent : palette.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.accent
            : palette.raised,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.accent
            : palette.border,
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: palette.accent,
      thumbColor: palette.accent,
      inactiveTrackColor: palette.border,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.accent,
      linearTrackColor: palette.border,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: palette.accent, width: 2),
      ),
    ),
  );
}

ButtonStyle get portaActionStyle => FilledButton.styleFrom(
  minimumSize: const Size(0, 52),
  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
);

/// A bordered, rounded Material surface for cards that hold tappable rows.
/// Unlike a decorated box it lets ListTile paint its ink on the card.
class PortaCard extends StatelessWidget {
  const PortaCard({
    super.key,
    required this.child,
    this.raised = false,
    this.radius = 20,
  });

  final Widget child;
  final bool raised;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return Material(
      color: raised ? palette.raised : palette.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: palette.border),
      ),
      child: child,
    );
  }
}

class _PortaDesktopTransition extends PageTransitionsBuilder {
  const _PortaDesktopTransition();

  @override
  Duration get transitionDuration => PortaMotion.standard;

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final curve = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
      child: SlideTransition(
        position: curve.drive(
          Tween(begin: const Offset(0, 0.015), end: Offset.zero),
        ),
        child: child,
      ),
    );
  }
}
