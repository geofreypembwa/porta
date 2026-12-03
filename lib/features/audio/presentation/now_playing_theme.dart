import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../domain/audio_track.dart';

/// Colours Now Playing after the playing track.
///
/// A track with embedded artwork takes its colours from the picture: the
/// cover is decoded small and its dominant colour seeds a Material colour
/// scheme. A track without artwork gets a randomly chosen cool colour
/// (teal, indigo, violet, ocean and similar), kept for that track for the
/// rest of the session so reopening Now Playing does not change it.
///
/// The light or dark brightness always follows the app. Changing tracks
/// cross-fades from the old colours to the new ones.
class NowPlayingTheme extends StatefulWidget {
  const NowPlayingTheme({
    super.key,
    required this.track,
    required this.child,
    this.background = true,
  });

  final AudioTrack? track;
  final Widget child;

  /// Paints a gradient from the scheme's main colour into its surface
  /// behind [child]. Scaffolds inside should stay transparent.
  final bool background;

  /// Seeds for tracks without artwork. All are cool hues that give readable
  /// schemes in light and dark themes.
  static const coolSeeds = <Color>[
    Color(0xFF0E7C86), // Teal
    Color(0xFF3949AB), // Indigo
    Color(0xFF7E57C2), // Violet
    Color(0xFF1E88E5), // Ocean blue
    Color(0xFF00897B), // Emerald
    Color(0xFF00ACC1), // Cyan
    Color(0xFF5E35B1), // Deep purple
    Color(0xFF8E24AA), // Orchid
    Color(0xFF283593), // Midnight
  ];

  static final _random = math.Random();
  static final _picks = <Uri, Color>{};
  static Color? _lastPick;

  /// The cool seed for [reference], chosen at random the first time and
  /// then kept for the session. Two tracks in a row get different colours.
  @visibleForTesting
  static Color coolSeedFor(Uri reference) => _picks.putIfAbsent(reference, () {
    if (_picks.length > 200) _picks.remove(_picks.keys.first);
    final choices = [
      for (final seed in coolSeeds)
        if (seed != _lastPick) seed,
    ];
    return _lastPick = choices[_random.nextInt(choices.length)];
  });

  @override
  State<NowPlayingTheme> createState() => _NowPlayingThemeState();
}

class _NowPlayingThemeState extends State<NowPlayingTheme> {
  /// Schemes taken from artwork, by track and brightness. Small, because a
  /// scheme is cheap to keep and quick to rebuild.
  // Map literals keep insertion order, so the first key is the oldest.
  static final _artworkSchemes = <String, ColorScheme>{};

  ColorScheme? _scheme;
  String? _key;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(NowPlayingTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track?.reference != widget.track?.reference ||
        oldWidget.track?.tags.hasArtwork != widget.track?.tags.hasArtwork) {
      _update();
    }
  }

  void _update() {
    final brightness = Theme.of(context).brightness;
    final library = AudioScope.maybeOf(context)?.loadedLibrary;
    final given = widget.track;
    final track = given == null || library == null
        ? given
        : library.resolve(given);
    if (track == null) {
      _key = null;
      _scheme = null;
      return;
    }
    final key = '${track.reference}|${track.tags.hasArtwork}|$brightness';
    if (key == _key) return;
    _key = key;
    final request = ++_request;

    final cool = ColorScheme.fromSeed(
      seedColor: NowPlayingTheme.coolSeedFor(track.reference),
      brightness: brightness,
    );
    if (!track.tags.hasArtwork || library == null) {
      _scheme = cool;
      return;
    }
    final cached = _artworkSchemes[key];
    if (cached != null) {
      _scheme = cached;
      return;
    }
    // Until the cover is read, keep the current colours, or the cool ones
    // when Now Playing has just opened.
    _scheme ??= cool;
    unawaited(_fromArtwork(library.artwork(track), brightness, key, request));
  }

  Future<void> _fromArtwork(
    Future<Uint8List?> bytes,
    Brightness brightness,
    String key,
    int request,
  ) async {
    ColorScheme? scheme;
    try {
      final data = await bytes;
      if (data != null && data.isNotEmpty) {
        scheme = await ColorScheme.fromImageProvider(
          // Decoded small: the colours are the same and the memory is not.
          provider: ResizeImage(
            MemoryImage(data),
            width: 96,
            height: 96,
            policy: ResizeImagePolicy.fit,
          ),
          brightness: brightness,
          // Keeps the picture's own colour rather than a muted version.
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        );
      }
    } on Object {
      // Unreadable artwork keeps the cool colours.
      scheme = null;
    }
    if (scheme != null) {
      _artworkSchemes[key] = scheme;
      if (_artworkSchemes.length > 32) {
        _artworkSchemes.remove(_artworkSchemes.keys.first);
      }
    }
    if (!mounted || request != _request || scheme == null) return;
    setState(() => _scheme = scheme);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = _scheme;
    if (scheme == null) return widget.child;
    final base = Theme.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 450);
    return AnimatedTheme(
      data: nowPlayingThemeData(base, scheme),
      duration: duration,
      child: widget.background
          ? Builder(
              builder: (context) {
                final colors = Theme.of(context).colorScheme;
                final dark = colors.brightness == Brightness.dark;
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color.alphaBlend(
                          colors.primary.withValues(alpha: dark ? .42 : .30),
                          colors.surface,
                        ),
                        Color.alphaBlend(
                          colors.primary.withValues(alpha: dark ? .14 : .10),
                          colors.surface,
                        ),
                        colors.surface,
                      ],
                      stops: const [0, .55, 1],
                    ),
                  ),
                  child: widget.child,
                );
              },
            )
          : widget.child,
    );
  }
}

/// [base] recoloured with [colors]. PORTA's theme sets many component
/// colours from its own palette, so those are replaced here too; shapes,
/// fonts and sizes stay as they are.
ThemeData nowPlayingThemeData(ThemeData base, ColorScheme colors) {
  final track = colors.primary.withValues(alpha: .24);
  return base.copyWith(
    colorScheme: colors,
    // The gradient behind Now Playing shows through.
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: colors.surface,
    dividerColor: colors.outlineVariant,
    dividerTheme: base.dividerTheme.copyWith(color: colors.outlineVariant),
    iconTheme: base.iconTheme.copyWith(color: colors.onSurface),
    textTheme: base.textTheme.apply(
      bodyColor: colors.onSurface,
      displayColor: colors.onSurface,
    ),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: colors.onSurface,
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: colors.primary,
      thumbColor: colors.primary,
      inactiveTrackColor: track,
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: colors.primary,
      linearTrackColor: track,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? colors.onSurface.withValues(alpha: .12)
              : colors.primary,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? colors.onSurface.withValues(alpha: .38)
              : colors.onPrimary,
        ),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: colors.surfaceContainerHigh,
      side: BorderSide(color: colors.outlineVariant),
      labelStyle: base.chipTheme.labelStyle?.copyWith(color: colors.onSurface),
    ),
    listTileTheme: base.listTileTheme.copyWith(
      iconColor: colors.onSurfaceVariant,
      textColor: colors.onSurface,
      selectedColor: colors.primary,
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: colors.surfaceContainerHigh,
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: colors.surfaceContainerHigh,
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: colors.surfaceContainerHigh,
    ),
  );
}
