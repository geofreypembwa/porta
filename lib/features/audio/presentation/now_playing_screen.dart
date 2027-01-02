import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../media/playback_session.dart';
import '../../media/video_surface.dart';
import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../../media/play_queue.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import 'now_playing_backdrop.dart';
import 'now_playing_palette.dart';
import 'growing_player_card.dart';
import 'marquee_text.dart';
import 'now_playing_pull_up_bar.dart';
import 'artwork_carousel.dart';
import 'lyrics_screen.dart';
import 'more_options_sheet.dart';
import 'now_playing_controls.dart';
import 'lyrics_view.dart' show SyncedLyricsView;
import 'now_playing_landscape.dart';
import 'now_playing_route.dart';
import 'now_playing_sheets.dart';
import 'player_composition.dart';
import '../../../shared/messages.dart';

export 'lyrics_screen.dart';
export 'now_playing_route.dart';
export 'now_playing_sheets.dart';

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({
    super.key,
    this.embedded = false,
    this.routeAnimation,
    this.sourceRect,
  });

  /// True when shown as a pane beside other content on wide screens.
  final bool embedded;
  final Animation<double>? routeAnimation;
  final Rect? sourceRect;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen>
    with TickerProviderStateMixin {
  double? _scrub;
  bool _remaining = false;

  late final AnimationController _sheetAnim =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 320),
          reverseDuration: const Duration(milliseconds: 240),
        )
        ..addListener(() => setState(() {}))
        ..addStatusListener(_onSheetStatus);
  // Full-bleed artwork: 0 is the cover as a card, 1 is the cover filling the
  // screen behind the title and controls. It is a second shared value beside
  // the sheet's, so the cover grows by the same kind of continuous motion.
  late final AnimationController _immersion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 300),
  )..addListener(() => setState(() {}));
  bool _immersive = false;
  DateTime? _lastCoverTap;
  bool _immersiveBeforeTap = false;
  NowPlayingSheetKind? _activeSheet;
  double _dragAccumulatedPx = 0;
  bool _sheetDragging = false;

  Uri? _lyricsTrackUri;
  (String?, LyricsSource?, int?)? _lyricsRevision;
  Future<Lyrics?>? _lyricsFuture;

  final ScrollController _scrollController = ScrollController();
  NowPlayingRoute? _dismissRoute;
  bool _draggingDismiss = false;

  /// The destination open in the landscape layout's sheet, if any. It stays
  /// set while the sheet sinks away.
  NowPlayingSheetKind? _landscapeDestination;

  /// How far the landscape sheet has risen, 0 to 1.
  late final AnimationController _landscapeSheet = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    reverseDuration: const Duration(milliseconds: 240),
  );
  double _landscapeSheetHeight = 300;

  /// The position, in milliseconds, a record turn started from.
  double _turnFrom = 0;

  bool _immersionInitialised = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_immersionInitialised) return;
    _immersionInitialised = true;
    // The chosen mode is remembered for every song: a player opened with it on
    // starts tall at once instead of growing after it opens.
    final audio = AudioScope.maybeOf(context);
    if (audio != null &&
        audio.store.tallCover &&
        _canImmerse(audio.controller.track)) {
      _immersive = true;
      _immersion.value = 1;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _sheetAnim.dispose();
    _landscapeSheet.dispose();
    _immersion.dispose();
    super.dispose();
  }

  bool get _canDismissByDrag =>
      !widget.embedded &&
      _activeSheet == null &&
      (!_scrollController.hasClients || _scrollController.offset <= 0.5);

  void _onDismissScreenDragStart(DragStartDetails details) {
    if (!_canDismissByDrag) return;
    final route = ModalRoute.of(context);
    if (route is! NowPlayingRoute) return;
    _setImmersive(false);
    _dismissRoute = route..startDismissDrag();
    _draggingDismiss = true;
  }

  void _onDismissScreenDragUpdate(DragUpdateDetails details) {
    if (!_draggingDismiss) {
      if (!_canDismissByDrag || details.delta.dy <= 0) return;
      final route = ModalRoute.of(context);
      if (route is! NowPlayingRoute) return;
      _dismissRoute = route..startDismissDrag();
      _draggingDismiss = true;
    }
    _dismissRoute?.updateDragByDelta(details.delta.dy);
  }

  void _onDismissScreenDragEnd(DragEndDetails details) {
    if (!_draggingDismiss) return;
    final route = _dismissRoute;
    _dismissRoute = null;
    _draggingDismiss = false;
    route?.endDrag(
      velocityDy: details.velocity.pixelsPerSecond.dy,
      dismissGesture: true,
    );
  }

  void _cancelDismissScreenDrag() {
    if (!_draggingDismiss) return;
    final route = _dismissRoute;
    _dismissRoute = null;
    _draggingDismiss = false;
    route?.endDrag(velocityDy: 0, dismissGesture: true);
  }

  void _onSheetStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        _activeSheet != null &&
        mounted) {
      setState(() => _activeSheet = null);
    }
  }

  void _syncLyricsCache(AudioServices audio, AudioTrack track) {
    // The lyrics added here, the ones chosen to show, and the count of those
    // written to files.
    final revision = (
      audio.store.addedLyricsFor(track.reference)?.text,
      audio.store.lyricsSource(track.reference),
      audio.loadedLibrary?.lyricsRevision,
    );
    if (_lyricsTrackUri == track.reference && _lyricsRevision == revision) {
      return;
    }
    _lyricsTrackUri = track.reference;
    _lyricsRevision = revision;
    _lyricsFuture = _resolveTrackLyrics(audio, track);
  }

  Future<Lyrics?> _resolveTrackLyrics(
    AudioServices audio,
    AudioTrack track,
  ) async {
    final library = audio.loadedLibrary;
    if (library != null) return library.lyrics(track);
    final saved = audio.store.addedLyricsFor(track.reference);
    if (saved != null) {
      final parsed = parseLyrics(saved.text);
      if (!parsed.isEmpty) return parsed;
    }
    final embedded = track.tags.lyrics;
    if (embedded == null) return null;
    final parsed = parseLyrics(embedded);
    return parsed.isEmpty ? null : parsed;
  }

  Duration _animDuration({bool reverse = false}) {
    if (MediaQuery.disableAnimationsOf(context)) return Duration.zero;
    return Duration(milliseconds: reverse ? 240 : 320);
  }

  Duration _landscapeDuration({bool reverse = false}) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : Duration(milliseconds: reverse ? 240 : 320);

  /// Opens [kind] in the landscape sheet, switches to it when another is open,
  /// or closes the sheet when [kind] is already the open one.
  void _selectLandscape(NowPlayingSheetKind kind) {
    if (_landscapeDestination == kind) {
      _closeLandscape();
      return;
    }
    final wasOpen = _landscapeDestination != null;
    setState(() => _landscapeDestination = kind);
    if (!wasOpen) {
      unawaited(
        _landscapeSheet.animateTo(
          1,
          duration: _landscapeDuration(),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _closeLandscape() {
    if (_landscapeDestination == null) return;
    unawaited(
      _landscapeSheet
          .animateTo(
            0,
            duration: _landscapeDuration(reverse: true),
            curve: Curves.easeInCubic,
          )
          .whenComplete(() {
            if (mounted && _landscapeSheet.value == 0) {
              setState(() => _landscapeDestination = null);
            }
          }),
    );
  }

  void _landscapeSheetDrag(double dy) {
    _landscapeSheet.stop();
    _landscapeSheet.value = (_landscapeSheet.value - dy / _landscapeSheetHeight)
        .clamp(0.0, 1.0);
  }

  void _landscapeSheetDragEnd(double velocity) {
    if (velocity > 600 || (velocity >= -600 && _landscapeSheet.value < 0.55)) {
      _closeLandscape();
    } else {
      unawaited(
        _landscapeSheet.animateTo(
          1,
          duration: _landscapeDuration(),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  /// Seconds of the song one full turn of the record is worth: a song takes
  /// about a dozen turns from end to end, at least 15 seconds a turn.
  static double _secondsPerTurn(Duration duration) =>
      (duration.inSeconds / 12).clamp(15.0, 180.0);

  /// Detent a destination opens to: half, for all three (Lyrics, Equalizer,
  /// Queue), so the content and the player stay on screen together; a second
  /// pull or a flick goes on to full.
  double _restingProgress(NowPlayingSheetKind kind) =>
      NowPlayingPullUpSheet.halfProgressFor(context);

  void _openSheet(NowPlayingSheetKind kind) {
    _setImmersive(false);
    if (_activeSheet != null) {
      setState(() => _activeSheet = kind);
      return;
    }
    setState(() => _activeSheet = kind);
    unawaited(
      _sheetAnim.animateTo(
        _restingProgress(kind),
        duration: _animDuration(),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// [light] with its colours blended [t] of the way to the dark theme's.
  /// (`ThemeData.lerp` cannot blend these two themes: their text styles
  /// differ in `inherit`, which Flutter refuses to interpolate.)
  static ThemeData _towardsDark(ThemeData light, double t) {
    final base = light.extension<PortaPalette>() ?? PortaPalette.light;
    final dark = portaTheme(Brightness.dark, base.look);
    final scheme = ColorScheme.lerp(light.colorScheme, dark.colorScheme, t);
    final text = Color.lerp(
      light.colorScheme.onSurface,
      dark.colorScheme.onSurface,
      t,
    )!;
    return light.copyWith(
      colorScheme: scheme,
      textTheme: light.textTheme.apply(bodyColor: text, displayColor: text),
      extensions: [base.lerp(dark.extension<PortaPalette>(), t)],
    );
  }

  /// Whether this track's cover can be shown full screen: it has a picture of
  /// its own (the placeholder would only be a big note) and is not a video.
  bool _canImmerse(AudioTrack? track) =>
      !widget.embedded &&
      track != null &&
      !track.isVideo &&
      track.tags.hasArtwork;

  void _setImmersive(bool value) {
    if (_immersive == value) return;
    _immersive = value;
    if (MediaQuery.disableAnimationsOf(context)) {
      _immersion.value = value ? 1 : 0;
    } else {
      unawaited(
        _immersion.animateTo(value ? 1 : 0, curve: Curves.easeInOutCubic),
      );
    }
    setState(() {});
  }

  /// The user's choice of the tall cover: remembered for every song (and after
  /// a restart), and shown at once.
  void _chooseTall(AudioServices audio, bool value) {
    unawaited(audio.store.setTallCover(value));
    _setImmersive(value);
  }

  /// A tap on the cover. It acts at once, so the cover feels immediate; if a
  /// second tap follows within the double-tap window it was a double tap (the
  /// seek and play zones), and the first tap's change is taken back.
  void _onCoverTap() {
    final audio = AudioScope.maybeOf(context);
    if (_activeSheet != null || !_canImmerse(audio?.controller.track)) return;
    final now = DateTime.now();
    final last = _lastCoverTap;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 320)) {
      _lastCoverTap = null;
      _chooseTall(audio!, _immersiveBeforeTap);
      return;
    }
    _lastCoverTap = now;
    _immersiveBeforeTap = _immersive;
    _chooseTall(audio!, !_immersive);
  }

  /// Lets go of a drag that pulled [kind] up: the sheet runs on from where the
  /// finger left it to its resting height. (Choosing a destination while one is
  /// already open goes through [_openSheet], which deliberately does not move
  /// the sheet, so the height and the transition carry on undisturbed.)
  void _settleOpen(NowPlayingSheetKind kind) {
    _setImmersive(false);
    setState(() => _activeSheet = kind);
    unawaited(
      _sheetAnim.animateTo(
        _restingProgress(kind),
        duration: _animDuration(),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _closeSheet() {
    if (_activeSheet == null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _sheetAnim.value = 0;
      setState(() => _activeSheet = null);
      return;
    }
    unawaited(
      _sheetAnim
          .animateBack(
            0.0,
            duration: _animDuration(reverse: true),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (mounted && _sheetAnim.value == 0 && _activeSheet != null) {
              setState(() => _activeSheet = null);
            }
          }),
    );
  }

  void _onZoneDragStart(NowPlayingSheetKind kind, DragStartDetails details) {
    _setImmersive(false);
    _sheetAnim.stop();
    _sheetDragging = false;
    setState(() {
      _activeSheet = kind;
      _dragAccumulatedPx = 0;
    });
  }

  double _sheetTravelDistance(NowPlayingSheetKind kind) =>
      NowPlayingPullUpSheet.maxHeightFor(context, NowPlayingSheetKind.queue);

  void _onZoneDragUpdate(DragUpdateDetails details) {
    final kind = _activeSheet;
    if (kind == null) return;
    _dragAccumulatedPx -= details.delta.dy;
    _sheetAnim.value = (_dragAccumulatedPx / _sheetTravelDistance(kind)).clamp(
      0.0,
      1.0,
    );
  }

  void _onZoneDragEnd(DragEndDetails details) {
    final kind = _activeSheet;
    if (kind == null) return;
    final upwardVelocity = -(details.primaryVelocity ?? 0);
    if (_dragAccumulatedPx > 22 || upwardVelocity > 180) {
      HapticFeedback.lightImpact();
      // Pulled up from the bar: at least half, and a hard flick goes to full.
      _setImmersive(false);
      setState(() => _activeSheet = kind);
      _settleSheet(-upwardVelocity, allowClose: false);
    } else if (_dragAccumulatedPx.abs() < 4 && upwardVelocity.abs() < 40) {
      _settleOpen(kind);
    } else {
      _closeSheet();
    }
  }

  /// Re-sizes the open sheet by raw finger travel: positive [dyPx] is
  /// downward, so the sheet follows the finger 1:1 in both directions.
  void _onSheetDrag(double dyPx) {
    final kind = _activeSheet;
    if (kind == null) return;
    // A new grab during a snap finishes that snap and hands control back to the
    // finger, so the sheet never keeps easing away from a touch.
    if (!_sheetDragging) _sheetAnim.stop();
    _sheetDragging = true;
    _sheetAnim.value = (_sheetAnim.value - dyPx / _sheetTravelDistance(kind))
        .clamp(0.0, 1.0);
  }

  void _onSheetDragEnd(double velocityDy) {
    final kind = _activeSheet;
    if (kind == null || !_sheetDragging) return;
    _sheetDragging = false;
    _settleSheet(velocityDy);
  }

  /// Release speed (logical px/s) above which a swipe is a flick: it then steps
  /// to the next detent in its direction instead of settling on the nearest one.
  static const double _queueFlingVelocity = 240;

  /// Settles the open destination on a detent (closed, half, full). A flick moves one
  /// detent the way it was thrown, so a short upward swipe still reaches full
  /// and a short downward swipe closes from half; anything slower rests on the
  /// nearest detent to where the finger let go.
  void _settleSheet(double velocityDy, {bool allowClose = true}) {
    if (_activeSheet == null) return;
    final half = NowPlayingPullUpSheet.halfProgressFor(context);
    final detents = <double>[if (allowClose) 0.0, half, 1.0];
    final current = _sheetAnim.value;
    final upward = -velocityDy;

    final double target;
    if (upward >= _queueFlingVelocity) {
      target = detents.firstWhere(
        (detent) => detent > current + 0.01,
        orElse: () => detents.last,
      );
    } else if (upward <= -_queueFlingVelocity) {
      target = detents.lastWhere(
        (detent) => detent < current - 0.01,
        orElse: () => detents.first,
      );
    } else {
      target = detents.reduce(
        (a, b) => (a - current).abs() <= (b - current).abs() ? a : b,
      );
    }
    if (target <= 0.0) {
      _closeSheet();
      return;
    }
    HapticFeedback.selectionClick();
    unawaited(
      _sheetAnim.animateTo(
        target,
        duration: _animDuration(),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// The top of the screen in the body's own coordinates (the body starts
  /// below the header slot): the tall cover starts there.
  double? _bleedTop(BuildContext context) {
    if (widget.embedded) return null;
    return -(MediaQuery.viewPaddingOf(context).top + kToolbarHeight);
  }

  Rect? _bodySourceRect(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final source =
        widget.sourceRect ??
        Rect.fromLTWH(0, screen.height - 76, screen.width, 76);
    final top = MediaQuery.viewPaddingOf(context).top + kToolbarHeight;
    return source.shift(Offset(0, -top));
  }

  /// How far the header and the pull-up bar have arrived (0 to 1): they stay
  /// out until the card is most of the way up, then move in with it.
  /// Eases a 0..1 value in and out; used to fade the chrome with the sheet.
  static double _ease(double x) {
    final v = x.clamp(0.0, 1.0);
    return v * v * (3 - 2 * v);
  }

  /// How visible the header is for a sheet progress: gone by the half height
  /// (where it is mostly folded away), fully there when the sheet is closed.
  static double _headerFade(double sheet) => _ease((1 - sheet - 0.35) / 0.65);

  /// How visible the bottom bar is: it folds away well before the half height.
  static double _barFade(double sheet) => _ease(1 - sheet / 0.4);

  static double _chromeEnter(double routeProgress) {
    final v = ((routeProgress - 0.7) / 0.3).clamp(0.0, 1.0);
    return v * v * (3 - 2 * v);
  }

  Widget _buildHeader(BuildContext context, double topInset) => SizedBox(
    height: topInset + kToolbarHeight,
    child: Padding(
      padding: EdgeInsets.only(top: topInset),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: _onDismissScreenDragStart,
        onVerticalDragUpdate: _onDismissScreenDragUpdate,
        onVerticalDragEnd: _onDismissScreenDragEnd,
        onVerticalDragCancel: _cancelDismissScreenDrag,
        child: AppBar(
          primary: false,
          backgroundColor: Colors.transparent,
          leading: IconButton(
            tooltip: 'Collapse',
            icon: const Icon(Icons.keyboard_arrow_down),
            onPressed: () => Navigator.maybePop(context),
          ),
          title: const Text('Now Playing'),
          centerTitle: true,
          titleTextStyle: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontSize: 16),
        ),
      ),
    ),
  );

  Widget _buildPullUpBar(AudioServices audio, AudioTrack? track) {
    final offset = track == null
        ? Duration.zero
        : audio.store.lyricsOffset(track.reference);
    return NowPlayingPullUpBar(
      eqActive:
          audio.store.effects.changesSound || audio.store.volumeBoost > 100,
      lyricsFuture: track == null ? null : _lyricsFuture,
      position: track == null
          ? Duration.zero
          : audio.controller.state.position - offset,
      onTapZone: _openSheet,
      onDragStart: _onZoneDragStart,
      onDragUpdate: _onZoneDragUpdate,
      onDragEnd: _onZoneDragEnd,
    );
  }

  Widget _buildDestinationContent(AudioServices audio, AudioTrack track) {
    final controller = audio.controller;
    return NowPlayingDestinationContent(
      kind: _activeSheet!,
      track: track,
      lyricsFuture: _lyricsFuture,
      onDone: _closeSheet,
      onOpenSpeed: () => unawaited(showSpeedSheet(context)),
      onOpenSleep: () => unawaited(showSleepTimerSheet(context)),
      onOpenFullLyrics: () => unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => LyricsScreen(track: track)),
        ),
      ),
      onAddOfflineLyrics: () => unawaited(
        pickAndSaveOfflineLyrics(context, track).then((parsed) {
          if (parsed != null && mounted) _syncLyricsCache(audio, track);
        }),
      ),
      onRemoveOfflineLyrics: () => unawaited(
        runAudioAction(
          context,
          () => audio.store.clearAddedLyrics(track.reference),
          success: 'Removed added offline lyrics.',
        ),
      ),
      sleepSummary: controller.sleepAfterTrack
          ? 'After track'
          : controller.sleepAt != null
          ? durationLabel(timeUntil(controller.sleepAt!))
          : 'Off',
      progress: _sheetAnim,
      sheetHeight: NowPlayingPullUpSheet.maxHeightFor(context, _activeSheet!),
      onDragBy: _onSheetDrag,
      onDragEnd: _onSheetDragEnd,
      // The shared player owns the transformation and its compact header.
      // Destination content must not introduce a second sheet header or drag
      // handle inside that composition.
      showHandle: false,
      onSwitch: _openSheet,
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    final routeAnimation = widget.routeAnimation;
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        audio.store,
        ?audio.localLibrary,
        ?routeAnimation,
      ]),
      builder: (context, _) {
        final routeProgress = routeAnimation?.value ?? 1.0;
        final track = controller.track;
        if (track != null) _syncLyricsCache(audio, track);
        // The tall cover follows the remembered choice for every song: a track
        // without a picture of its own cannot fill the screen (it shows the
        // card, and the next track with a picture is tall again), and it makes
        // room while a destination is open or the screen is being dragged away.
        final wantTall =
            audio.store.tallCover &&
            _canImmerse(track) &&
            _activeSheet == null &&
            !_draggingDismiss;
        if (wantTall != _immersive) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _setImmersive(wantTall);
          });
        }
        // A track without a cover has no colour of its own, so it borrows one
        // from the curated set. The choice is derived from the track, so it
        // holds for as long as that track is on screen and only a different
        // track picks another.
        final chosen = NowPlayingPalette.forTrack(track);
        final base = Theme.of(context);
        final colors = chosen?.colorsFor(base.brightness);
        // Keep one Theme node regardless of whether the track carries a cover
        // or borrows a palette so track switches never remount the player tree.
        // The player's own palette comes in over the first part of the rise,
        // so the colours do not jump when the card leaves the Mini-Player,
        // which wears the app's colours.
        final blend = Curves.easeOut.transform(
          (routeProgress / 0.6).clamp(0.0, 1.0),
        );
        Color mix(Color from, Color to) => Color.lerp(from, to, blend)!;
        final themedData = colors == null
            ? base
            : base.copyWith(
                colorScheme: base.colorScheme.copyWith(
                  primary: mix(base.colorScheme.primary, colors.accent),
                  onPrimary: mix(base.colorScheme.onPrimary, colors.onAccent),
                  primaryContainer: mix(
                    base.colorScheme.primaryContainer,
                    colors.container,
                  ),
                  onPrimaryContainer: mix(
                    base.colorScheme.onPrimaryContainer,
                    colors.onContainer,
                  ),
                ),
                chipTheme: base.chipTheme.copyWith(
                  selectedColor: mix(
                    base.colorScheme.primaryContainer,
                    colors.container,
                  ),
                ),
                // The app theme pins these to the fixed ember accent, so they are
                // restated here or the seek bar and the Equalizer faders would stay
                // orange on a tinted screen.
                sliderTheme: base.sliderTheme.copyWith(
                  activeTrackColor: mix(
                    base.colorScheme.primary,
                    colors.accent,
                  ),
                  thumbColor: mix(base.colorScheme.primary, colors.accent),
                  overlayColor: mix(
                    base.colorScheme.primary,
                    colors.accent,
                  ).withValues(alpha: 0.16),
                  inactiveTrackColor: mix(
                    base.colorScheme.primary,
                    colors.accent,
                  ).withValues(alpha: 0.26),
                ),
                progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
                  color: mix(base.colorScheme.primary, colors.accent),
                ),
              );
        return Theme(
          data: themedData,
          // Everything below reads its colours from the theme, so the palette
          // reaches the transport, the seek bar, the favourite star and the
          // artwork placeholder without threading it through each widget.
          child: Builder(
            builder: (themed) => _buildScreen(
              themed,
              audio,
              controller,
              track,
              chosen,
              routeProgress,
            ),
          ),
        );
      },
    );
  }

  Widget _buildScreen(
    BuildContext context,
    AudioServices audio,
    AudioController controller,
    AudioTrack? track,
    NowPlayingPalette? chosen,
    double routeProgress,
  ) {
    final size = MediaQuery.sizeOf(context);
    // A screen wider than it is tall (a phone held sideways, a short window)
    // gets its own layout instead of the tall composition squeezed flat.
    final landscape =
        !widget.embedded &&
        track != null &&
        size.width > size.height &&
        size.height < 700;
    if (landscape) {
      return _buildLandscapeScreen(
        context,
        audio,
        controller,
        track,
        chosen,
        routeProgress,
      );
    }
    final body = track == null
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nothing is playing. Choose a track in Audio.'),
            ),
          )
        : _content(context, audio, track, routeProgress);
    if (widget.embedded) {
      return Stack(
        children: [
          Positioned.fill(
            child: NowPlayingBackdrop(track: track, palette: chosen),
          ),
          body,
        ],
      );
    }
    // Read outside the Scaffold: inside its body the bottom padding is already
    // removed because a bottom bar is present.
    final inset = MediaQuery.viewPaddingOf(context);
    return PopScope(
      canPop: _activeSheet == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_activeSheet != null) _closeSheet();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): () =>
              unawaited(controller.togglePlay()),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              unawaited(controller.seekBy(audio.store.skipForward)),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              unawaited(controller.seekBy(-audio.store.skipBack)),
        },
        child: Focus(
          autofocus: true,
          // A card that grows out of the Mini-Player, with the screen it came
          // from showing (dimmed) around it, instead of a full-screen layer
          // that appears at the first touch.
          child: GrowingPlayerCard(
            progress: routeProgress,
            sourceRect: widget.sourceRect,
            child: Stack(
              children: [
                Positioned.fill(
                  child: NowPlayingBackdrop(track: track, palette: chosen),
                ),
                // The Mini-Player's own surface colour, fading out as the
                // card grows, so the card does not change colour the moment
                // it leaves the Mini-Player.
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      key: const ValueKey('now-playing-mini-tint'),
                      color: Theme.of(context).colorScheme.surfaceContainerHigh
                          .withValues(
                            alpha:
                                1 -
                                Curves.easeOut.transform(
                                  (routeProgress / 0.6).clamp(0.0, 1.0),
                                ),
                          ),
                    ),
                  ),
                ),
                Scaffold(
                  // The backdrop sits behind the whole screen, including the
                  // header and the bottom section.
                  backgroundColor: Colors.transparent,
                  // The header and the pull-up bar are not Scaffold slots: they
                  // fold away in step with the sheet's progress. Removing them
                  // when a drag starts would unmount the bar's own gesture
                  // recognizer mid-drag, so the drag would never be heard again,
                  // and would resize the whole player in a single frame.
                  // The Scaffold positions snackbars above this slot, so the bar
                  // stays here (always present, folding by height) rather than
                  // moving into the body.
                  // Its slot is reserved from the first frame of the route, so
                  // the body never changes size when the transition ends; the
                  // bar itself rises into the slot from below the screen.
                  bottomNavigationBar: ClipRect(
                    key: const ValueKey('now-playing-bar'),
                    clipBehavior: routeProgress >= 1.0
                        ? Clip.hardEdge
                        : Clip.none,
                    child: Align(
                      alignment: Alignment.topCenter,
                      // The bar is gone well before the half height, so no
                      // sliver of it shows under the destination.
                      heightFactor: track != null
                          ? (1 - _sheetAnim.value / 0.4).clamp(0.0, 1.0)
                          : 0.0,
                      child: track != null
                          ? IgnorePointer(
                              ignoring: routeProgress < 1.0,
                              child: FractionalTranslation(
                                translation: Offset(
                                  0,
                                  1 - _chromeEnter(routeProgress),
                                ),
                                child: Opacity(
                                  opacity:
                                      _chromeEnter(routeProgress) *
                                      _barFade(_sheetAnim.value),
                                  child: Offstage(
                                    offstage: _sheetAnim.value >= 0.399,
                                    child: _buildPullUpBar(audio, track),
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  body: Builder(
                    builder: (context) {
                      final fold = (1 - _sheetAnim.value).clamp(0.0, 1.0);
                      final headerHeight = inset.top + kToolbarHeight;
                      // The header slides down from the card's top edge as the
                      // card reaches the top of the screen.
                      final cardTop = growingCardFrame(
                        MediaQuery.sizeOf(context),
                        widget.sourceRect,
                        routeProgress,
                      ).rect.top;
                      // The header is drawn in a layer above the column, so a
                      // tall cover that reaches the top of the screen runs
                      // under it. The column keeps an empty slot of the same
                      // size, so nothing below ever moves.
                      Widget headerSlot(Widget child, {Key? key}) => ClipRect(
                        key: key,
                        clipBehavior: routeProgress >= 1.0
                            ? Clip.hardEdge
                            : Clip.none,
                        child: Align(
                          alignment: Alignment.topCenter,
                          heightFactor:
                              (inset.top + kToolbarHeight * fold) /
                              headerHeight,
                          child: child,
                        ),
                      );
                      final header = IgnorePointer(
                        ignoring: fold <= 0.001 || routeProgress < 1.0,
                        child: ExcludeSemantics(
                          excluding: fold <= 0.001,
                          // It rides just inside the card's top edge, so the
                          // closing card never cuts it: it moves down with the
                          // card and fades out on the way (and the other way
                          // round on open).
                          child: Transform.translate(
                            offset: Offset(
                              0,
                              routeProgress >= 1.0 ? 0.0 : cardTop,
                            ),
                            child: Opacity(
                              opacity:
                                  _chromeEnter(routeProgress) *
                                  _headerFade(_sheetAnim.value),
                              // Over the tall cover a light theme's dark text
                              // blends to light so it reads over the picture.
                              child: Theme(
                                data:
                                    Theme.of(context).brightness ==
                                        Brightness.light
                                    ? _towardsDark(
                                        Theme.of(context),
                                        _immersion.value,
                                      )
                                    : Theme.of(context),
                                child: _buildHeader(context, inset.top),
                              ),
                            ),
                          ),
                        ),
                      );
                      final column = Column(
                        children: [
                          // The slots always exist, so the body keeps its
                          // element (and its recognizers) as the chrome comes
                          // and goes; only their size changes.
                          headerSlot(
                            SizedBox(height: headerHeight),
                            key: const ValueKey('now-playing-header'),
                          ),
                          Expanded(
                            key: const ValueKey('now-playing-body'),
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              dragStartBehavior: DragStartBehavior.down,
                              // With a destination open, a downward drag on the
                              // compact header (or anywhere not scrollable) pulls
                              // the shared player back down. Lyrics and Queue
                              // lists are deeper and win their own area.
                              onVerticalDragStart: _activeSheet == null
                                  ? _onDismissScreenDragStart
                                  : null,
                              onVerticalDragUpdate: _activeSheet == null
                                  ? _onDismissScreenDragUpdate
                                  : (details) => _onSheetDrag(details.delta.dy),
                              onVerticalDragEnd: _activeSheet == null
                                  ? _onDismissScreenDragEnd
                                  : (details) => _onSheetDragEnd(
                                      details.primaryVelocity ?? 0,
                                    ),
                              onVerticalDragCancel: _activeSheet == null
                                  ? _cancelDismissScreenDrag
                                  : () => _onSheetDragEnd(0),
                              // The bar brings its own bottom inset, so the body
                              // takes the inset only as the bar folds away.
                              child: Padding(
                                padding: EdgeInsets.only(
                                  bottom: track != null
                                      ? inset.bottom * (1 - fold)
                                      : inset.bottom,
                                ),
                                child: SafeArea(
                                  top: false,
                                  bottom: false,
                                  child: body,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(child: column),
                          Positioned(
                            left: 0,
                            right: 0,
                            top: 0,
                            child: headerSlot(header),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The synced lyrics shown beside the record, or nothing while they load or
  /// when the song has none (the Lyrics button still opens the full pane).
  Widget? _inlineLyrics(AudioServices audio, AudioTrack track) =>
      FutureBuilder<Lyrics?>(
        future: _lyricsFuture,
        builder: (context, snapshot) {
          final lyrics = snapshot.data;
          if (lyrics == null || lyrics.isEmpty) return const SizedBox.shrink();
          return ListenableBuilder(
            listenable: audio.store,
            builder: (context, _) => SyncedLyricsView(
              lyrics: lyrics,
              controller: audio.controller,
              playingThis: audio.controller.track == track,
              timing: audio.store.lyricsTiming(track.reference),
              scale: audio.store.lyricsScale,
              centered: false,
              sweep: audio.store.lyricsSweep,
              blur: audio.store.lyricsBlur,
              autoFollow: audio.store.lyricsFollow,
              tapToSeek: audio.store.lyricsTapToSeek,
              spacing: audio.store.lyricsSpacing,
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            ),
          );
        },
      );

  Widget _buildLandscapeScreen(
    BuildContext context,
    AudioServices audio,
    AudioController controller,
    AudioTrack track,
    NowPlayingPalette? chosen,
    double routeProgress,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = controller.status;
    final longForm =
        (track.duration ?? controller.state.duration) >= longFormDuration;
    final favorite = isFavorite(audio, track);
    final destination = _landscapeDestination;
    final album = track.tags.album?.trim() ?? '';

    final details = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: MarqueeText(
                    controller.title,
                    textKey: const ValueKey('now-playing-title'),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                MarqueeText(
                  album.isEmpty
                      ? controller.artist
                      : '${controller.artist} · $album',
                  textKey: const ValueKey('now-playing-artist'),
                  style: TextStyle(
                    // Dimmer than the title, but tinted from the body colour so
                    // it stays readable over a bright cover.
                    color: PortaPalette.of(context).text
                        .withValues(alpha: 0.84),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (canFavorite(track))
          NowPlayingIconAction(
            tooltip: favorite ? 'Remove from Favorites' : 'Add to Favorites',
            selected: favorite,
            foreground: favorite ? colors.primary : null,
            icon: favorite ? Icons.star_rounded : Icons.star_outline_rounded,
            onPressed: () => setFavorite(context, [track], favorite: !favorite),
          ),
        const SizedBox(width: 4),
        _moreMenu(context, audio, track),
      ],
    );

    // A music video keeps a square picture; every other song plays on the
    // record, with its cover as the label.
    Widget videoPicture(double size) {
      final surface = switch (controller.player) {
        final VideoSurfaceSource source => source.surface,
        _ => null,
      };
      return GestureDetector(
        onTap: controller.togglePlay,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: surface == null
              ? const ColoredBox(
                  color: Color(0xFF111111),
                  child: Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Opening music video',
                    ),
                  ),
                )
              : Video(
                  controller: surface,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                ),
        ),
      );
    }

    final state = controller.state;
    final durationMs = state.duration.inMilliseconds.toDouble();
    final seekable = status == PlaybackStatus.ready && durationMs > 0;
    final insets = MediaQuery.viewPaddingOf(context);

    final landscape = NowPlayingLandscape(
      key: const ValueKey('now-playing-landscape'),
      insets: insets,
      artwork: track.isVideo ? videoPicture : null,
      label: track.isVideo
          ? null
          : (diameter) => AudioArtwork(
              key: ValueKey(track.reference),
              track: track,
              size: diameter,
              radius: 0,
              decodeScale: 1,
            ),
      playing: controller.playing,
      disc: Color.lerp(colors.surfaceContainerHigh, colors.primary, 0.30)!,
      // Turning the record seeks: the seek bar and the times follow the
      // finger, and one seek is made when it lifts.
      onTurnStart: seekable
          ? () => setState(
              () => _turnFrom = state.position.inMilliseconds.toDouble(),
            )
          : null,
      onTurn: seekable
          ? (turns) => setState(
              () => _scrub =
                  (_turnFrom +
                          turns *
                              _secondsPerTurn(state.duration) *
                              Duration.millisecondsPerSecond)
                      .clamp(0.0, durationMs),
            )
          : null,
      onTurnEnd: seekable
          ? () {
              final to = _scrub;
              setState(() => _scrub = null);
              if (to != null) {
                unawaited(controller.seek(Duration(milliseconds: to.round())));
              }
            }
          : null,
      onTapRecord: () => unawaited(controller.togglePlay()),
      lyrics: !track.isVideo ? _inlineLyrics(audio, track) : null,
      details: details,
      progress: _progress(context, audio, controller, status),
      transport: _transport(context, audio, longForm),
      destination: destination,
      sheet: _landscapeSheet,
      onSelect: _selectLandscape,
      onCollapse: () => unawaited(Navigator.of(context).maybePop()),
      pane: destination == null
          ? null
          : LayoutBuilder(
              builder: (context, bounds) {
                _landscapeSheetHeight = math.max(bounds.maxHeight, 1);
                return NowPlayingDestinationContent(
                  kind: destination,
                  track: track,
                  lyricsFuture: _lyricsFuture,
                  onDone: _closeLandscape,
                  onOpenSpeed: () => unawaited(showSpeedSheet(context)),
                  onOpenSleep: () => unawaited(showSleepTimerSheet(context)),
                  onOpenFullLyrics: () => unawaited(
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => LyricsScreen(track: track),
                      ),
                    ),
                  ),
                  onAddOfflineLyrics: () => unawaited(
                    pickAndSaveOfflineLyrics(context, track).then((parsed) {
                      if (parsed != null && mounted) {
                        _syncLyricsCache(audio, track);
                      }
                    }),
                  ),
                  onRemoveOfflineLyrics: () => unawaited(
                    runAudioAction(
                      context,
                      () => audio.store.clearAddedLyrics(track.reference),
                      success: 'Removed added offline lyrics.',
                    ),
                  ),
                  sleepSummary: controller.sleepAfterTrack
                      ? 'After track'
                      : controller.sleepAt != null
                      ? durationLabel(timeUntil(controller.sleepAt!))
                      : 'Off',
                  progress: _landscapeSheet,
                  sheetHeight: bounds.maxHeight,
                  onDragBy: _landscapeSheetDrag,
                  onDragEnd: _landscapeSheetDragEnd,
                  showHandle: true,
                  onSwitch: (kind) =>
                      setState(() => _landscapeDestination = kind),
                );
              },
            ),
    );

    return PopScope(
      canPop: destination == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeLandscape();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): () =>
              unawaited(controller.togglePlay()),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              unawaited(controller.seekBy(audio.store.skipForward)),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              unawaited(controller.seekBy(-audio.store.skipBack)),
        },
        child: Focus(
          autofocus: true,
          child: GrowingPlayerCard(
            progress: routeProgress,
            sourceRect: widget.sourceRect,
            child: Stack(
              children: [
                Positioned.fill(
                  child: NowPlayingBackdrop(track: track, palette: chosen),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: colors.surfaceContainerHigh.withValues(
                        alpha:
                            1 -
                            Curves.easeOut.transform(
                              (routeProgress / 0.6).clamp(0.0, 1.0),
                            ),
                      ),
                    ),
                  ),
                ),
                // The record and the backdrop fill the whole window, under the
                // bars and the cutout; the controls keep clear of them.
                Scaffold(backgroundColor: Colors.transparent, body: landscape),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
    double routeProgress,
  ) {
    final controller = audio.controller;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = PortaPalette.of(context);
    final dark = theme.brightness == Brightness.dark;
    // Secondary metadata sits on the artwork wash rather than on the flat
    // surface, so it is tinted from the body colour instead of the muted
    // token, which would drop below 4.5:1 over a bright cover.
    final secondaryStyle = TextStyle(
      fontSize: 13,
      height: 17 / 13,
      color: palette.text.withValues(alpha: 0.84),
    );
    final state = controller.state;
    final status = controller.status;
    final longForm = (track.duration ?? state.duration) >= longFormDuration;
    final favorite = isFavorite(audio, track);

    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 720 && bounds.maxHeight < 700;
        // Tall phones carry far more height than the phone composition needs,
        // so the cover is allowed to grow into it. Without that the extra room
        // collects as one empty band above the bottom section.
        final artSize = wide
            ? (bounds.maxHeight - 80).clamp(120.0, 342.0)
            : math
                  .min(bounds.maxWidth - 48, bounds.maxHeight * 0.5)
                  .clamp(120.0, 446.0);
        final surface = switch (controller.player) {
          final VideoSurfaceSource source => source.surface,
          _ => null,
        };
        final Widget artwork;
        if (track.isVideo) {
          final videoWidth = wide
              ? math.min(bounds.maxWidth * 0.5, 560.0)
              : math.min(bounds.maxWidth - 48, 560.0);
          artwork = FittedBox(
            fit: BoxFit.contain,
            child: GestureDetector(
              onTap: controller.togglePlay,
              child: Semantics(
                label: surface == null
                    ? 'Opening music video'
                    : 'Music video. Tap to play or pause.',
                child: SizedBox(
                  width: videoWidth,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: surface == null
                          ? const ColoredBox(
                              color: Color(0xFF111111),
                              child: Center(
                                child: CircularProgressIndicator(
                                  semanticsLabel: 'Opening music video',
                                ),
                              ),
                            )
                          : Video(
                              controller: surface,
                              controls: NoVideoControls,
                              fit: BoxFit.contain,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          );
        } else {
          final entries = controller.queue.entries;
          final nextIdx = controller.queue.manualNext;
          final prevIdx = controller.queue.manualPrevious;
          final nextTrack = nextIdx != null && nextIdx < entries.length
              ? entries[nextIdx].track
              : null;
          final prevTrack = prevIdx != null && prevIdx < entries.length
              ? entries[prevIdx].track
              : null;
          final immersion = _immersion.value;
          final screenHeight = MediaQuery.sizeOf(context).height;
          // The cover scales to cover its box: the box itself while it is
          // square, the whole screen when the cover is full-bleed.
          artwork = BleedFit(
            size: artSize,
            clip: immersion > 0.001,
            builder: (context, scale, visible) => ArtworkCarousel(
              track: track,
              previousTrack: prevTrack,
              previousIndex: prevIdx,
              nextTrack: nextTrack,
              size: artSize,
              dark: dark,
              clipToCard: wide || widget.embedded,
              controller: controller,
              skipBack: audio.store.skipBack,
              skipForward: audio.store.skipForward,
              radius: 28 * (1 - immersion),
              fade: immersion,
              visibleFraction: visible,
              // Decoded sharply enough for the whole screen while it is shown
              // there (a picture is never decoded larger than it is).
              decodeScale: _immersive
                  ? math.max(1.0, screenHeight * 0.62 / artSize)
                  : 1.0,
              onTap: _canImmerse(track) ? _onCoverTap : null,
            ),
          );
        }

        final metadataBlock = LayoutBuilder(
          builder: (context, constraints) {
            // 0 in the Mini-Player's 42 dp text box, 1 in the full 136 dp
            // block. Every size below follows it, so the title grows and
            // the album line, star and menu arrive instead of switching.
            final k = ((constraints.maxHeight - 42) / 94).clamp(0.0, 1.0);
            // 0 while the block is as wide as the expanded player leaves it,
            // 1 once it has narrowed to the half layout's: where the buttons
            // sit follows the width, so they move with the drag.
            final wideWidth = MediaQuery.sizeOf(context).width - 40;
            final u = ((wideWidth - constraints.maxWidth) / (wideWidth * 0.34))
                .clamp(0.0, 1.0);
            final below = u * u * (3 - 2 * u);
            final boxHeight = constraints.maxHeight.isFinite
                ? constraints.maxHeight.clamp(0.0, 136.0)
                : 136.0;
            final titleStyle = TextStyle.lerp(
              theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
              k,
            );
            final artistStyle = TextStyle(
              // The Mini-Player's dimmer artist colour at the small end.
              color: Color.lerp(colors.onSurfaceVariant, colors.onSurface, k),
              fontSize: ui.lerpDouble(12, 14, k),
              height: ui.lerpDouble(16 / 12, 18 / 14, k),
              fontWeight: FontWeight.w500,
            );
            Widget arrive(
              double factor,
              Widget child, {
              Axis axis = Axis.horizontal,
            }) => ClipRect(
              child: Align(
                alignment: Alignment.topLeft,
                widthFactor: axis == Axis.horizontal ? factor : null,
                heightFactor: axis == Axis.vertical ? factor : null,
                child: IgnorePointer(
                  ignoring: factor < 0.6,
                  child: ExcludeSemantics(
                    excluding: factor < 0.6,
                    child: child,
                  ),
                ),
              ),
            );
            // The block keeps its natural height and the box clips it, so a
            // box that is still short simply shows less of it.
            return ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: SizedBox(
                  width: constraints.maxWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: boxHeight,
                        child: Stack(
                          children: [
                            Padding(
                              padding: EdgeInsets.only(
                                right: 104 * k * (1 - below),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // One line at every size: a long title
                                  // scrolls slowly to show the rest instead of
                                  // wrapping or ending in dots.
                                  Semantics(
                                    header: true,
                                    child: MarqueeText(
                                      controller.title,
                                      textKey: const ValueKey(
                                        'now-playing-title',
                                      ),
                                      style: titleStyle,
                                    ),
                                  ),
                                  if (track.isVideo && k >= 0.6)
                                    const Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: MusicVideoBadge(),
                                      ),
                                    ),
                                  SizedBox(height: ui.lerpDouble(2, 7, k)),
                                  MarqueeText(
                                    controller.artist,
                                    textKey: const ValueKey(
                                      'now-playing-artist',
                                    ),
                                    style: artistStyle,
                                  ),
                                  if (track.tags.album?.trim().isNotEmpty ??
                                      false)
                                    arrive(
                                      k,
                                      // The line fades out well before the box
                                      // closes on it, so it is never seen cut in
                                      // half by the shrinking block.
                                      Opacity(
                                        opacity: ((k - 0.35) / 0.65).clamp(
                                          0.0,
                                          1.0,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            top: 3,
                                          ),
                                          child: MarqueeText(
                                            track.tags.album!.trim(),
                                            style: secondaryStyle,
                                          ),
                                        ),
                                      ),
                                      axis: Axis.vertical,
                                    ),
                                ],
                              ),
                            ),
                            // The star and the menu stay in a row. Beside a wide
                            // block they sit at the right of the title; as the
                            // block narrows (towards the half layout) they glide
                            // down and left to sit below the details, so the
                            // title keeps the width and has room to scroll.
                            Align(
                              alignment: Alignment.lerp(
                                Alignment.topRight,
                                Alignment.bottomLeft,
                                below,
                              )!,
                              // Placed by this Align, so it is not wrapped in the
                              // widthFactor box `arrive` makes, which fills the
                              // height and would pin the row to the top.
                              child: IgnorePointer(
                                ignoring: k < 0.6,
                                child: ExcludeSemantics(
                                  excluding: k < 0.6,
                                  child: Opacity(
                                    opacity: ((k - 0.35) / 0.65).clamp(
                                      0.0,
                                      1.0,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(width: 12 * (1 - below)),
                                        if (canFavorite(track)) ...[
                                          NowPlayingIconAction(
                                            tooltip: favorite
                                                ? 'Remove from Favorites'
                                                : 'Add to Favorites',
                                            selected: favorite,
                                            foreground: favorite
                                                ? colors.primary
                                                : null,
                                            icon: favorite
                                                ? Icons.star_rounded
                                                : Icons.star_outline_rounded,
                                            onPressed: () => setFavorite(
                                              context,
                                              [track],
                                              favorite: !favorite,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                        ],
                                        _moreMenu(context, audio, track),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (k >= 0.6)
                        if (controller.message case final message?)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                message,
                                style: TextStyle(color: colors.error),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            );
          },
        );

        final progressBlock = _progress(context, audio, controller, status);
        final transport = _transport(context, audio, longForm);

        final composition = PlayerCompositionLayout(
          progress: _sheetAnim.value,
          routeProgress: routeProgress,
          // The Mini-Player's rectangle is in screen coordinates; the body
          // starts below the header slot, which is always reserved.
          sourceRect: _bodySourceRect(context),
          artwork: artwork,
          immersion: _immersion.value,
          bleedTop: _bleedTop(context),
          halfProgress: NowPlayingPullUpSheet.halfProgressFor(context),
          metadata: metadataBlock,
          progressBlock: progressBlock,
          transport: transport,
          destination: _activeSheet == null
              ? const SizedBox.shrink()
              // Transparent: the destination sits on the same tinted backdrop as
              // the player above it, not on a separate flat layer.
              : ColoredBox(
                  color: Colors.transparent,
                  // It fades with the sheet, so it neither pops in on opening nor
                  // is cut off by the shrinking space on closing.
                  child: Opacity(
                    opacity: _ease(_sheetAnim.value / 0.5),
                    child: SafeArea(
                      top: false,
                      child: _buildDestinationContent(audio, track),
                    ),
                  ),
                ),
        );

        // The destination selector is part of the expanded player affordance.
        // Once a destination is selected it is replaced by the same destination
        // content inside the shared geometry rather than becoming an overlay.
        return composition;
      },
    );
  }

  /// [context] has to be passed in rather than read from the state: a track
  /// without a cover wraps this screen in the theme that carries its palette,
  /// and the state's own context sits above that wrapper.
  Widget _progress(
    BuildContext context,
    AudioServices audio,
    AudioController controller,
    PlaybackStatus? status,
  ) {
    final colors = Theme.of(context).colorScheme;
    final state = controller.state;
    final duration = state.duration.inMilliseconds.toDouble();
    final seekable = status == PlaybackStatus.ready && duration > 0;
    final position = (_scrub ?? state.position.inMilliseconds.toDouble()).clamp(
      0.0,
      duration > 0 ? duration : 0.0,
    );
    final elapsed = Duration(milliseconds: position.round());
    final remaining = state.duration - elapsed;
    final palette = PortaPalette.of(context);
    final sleepAt = controller.sleepAt;
    final timeStyle = TextStyle(
      fontSize: 12,
      height: 16 / 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.2,
      color: palette.text.withValues(alpha: 0.84),
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );

    // [open] is 0 in the Mini-Player's thin line and 1 in the full slider:
    // the track thickens and the thumb and touch overlay grow out of nothing.
    Widget sliderFor(double open) => SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: ui.lerpDouble(2, 4, open),
        trackShape: const RoundedRectSliderTrackShape(),
        activeTrackColor: colors.primary,
        inactiveTrackColor: NowPlayingPalette.forTrack(controller.track) == null
            ? palette.border
            : colors.primary.withValues(alpha: 0.26),
        secondaryActiveTrackColor: palette.muted.withValues(alpha: 0.42),
        thumbColor: colors.primary,
        overlayColor: colors.primary.withValues(alpha: 0.12),
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: ui.lerpDouble(0, 6, open)!,
          elevation: 0,
          pressedElevation: 0,
        ),
        overlayShape: RoundSliderOverlayShape(
          overlayRadius: ui.lerpDouble(0, 18, open)!,
        ),
        showValueIndicator: ShowValueIndicator.never,
      ),
      child: Semantics(
        label: 'Playback position',
        child: Slider(
          value: position,
          max: duration > 0 ? duration : 1,
          secondaryTrackValue: duration > 0
              ? state.buffer.inMilliseconds.toDouble().clamp(0.0, duration)
              : null,
          onChanged: seekable
              ? (value) => setState(() => _scrub = value)
              : null,
          // One seek when the drag ends, so the engine is not flooded.
          onChangeEnd: seekable
              ? (value) {
                  setState(() => _scrub = null);
                  unawaited(
                    controller.seek(Duration(milliseconds: value.round())),
                  );
                }
              : null,
          semanticFormatterCallback: (value) =>
              durationLabel(Duration(milliseconds: value.round())),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final open = ((h - 4) / 24).clamp(0.0, 1.0);
        final timeK = ((h - 28) / 32).clamp(0.0, 1.0);
        final timeRow = Row(
          children: [
            Text(durationLabel(elapsed), style: timeStyle),
            const Spacer(),
            if (controller.loopA != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(
                  key: const ValueKey('loop-indicator'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.repeat_on,
                      size: 14,
                      color: colors.primary,
                      semanticLabel: controller.looping
                          ? 'A–B repeat on'
                          : 'A–B repeat: start set',
                    ),
                    const SizedBox(width: 4),
                    Text(
                      controller.looping
                          ? '${durationLabel(controller.loopA)}–${durationLabel(controller.loopB)}'
                          : 'A ${durationLabel(controller.loopA)}',
                      style: timeStyle.copyWith(color: colors.primary),
                    ),
                  ],
                ),
              ),
            if (controller.sleepAfterTrack || sleepAt != null)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.bedtime_outlined,
                      size: 14,
                      color: colors.primary,
                      semanticLabel: controller.sleepAfterTrack
                          ? 'Sleep timer: end of track'
                          : 'Sleep timer running',
                    ),
                    const SizedBox(width: 4),
                    DefaultTextStyle.merge(
                      style: timeStyle.copyWith(color: colors.primary),
                      child: controller.sleepAfterTrack
                          ? const Text('Track')
                          : SleepCountdown(until: sleepAt!),
                    ),
                  ],
                ),
              ),
            InkWell(
              onTap: () => setState(() => _remaining = !_remaining),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Text(
                  duration <= 0
                      ? '—'
                      : _remaining
                      ? '-${durationLabel(remaining)}'
                      : durationLabel(state.duration),
                  style: timeStyle,
                  semanticsLabel: _remaining
                      ? 'Remaining ${durationLabel(remaining)}. Tap to show duration.'
                      : 'Duration ${durationLabel(state.duration)}. Tap to show remaining time.',
                ),
              ),
            ),
          ],
        );
        return SizedBox(
          width: constraints.maxWidth,
          height: h,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // The time row is revealed from the top as the block grows.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    heightFactor: timeK,
                    child: IgnorePointer(
                      ignoring: timeK < 0.6,
                      child: ExcludeSemantics(
                        excluding: timeK < 0.6,
                        // The times fade as the block closes (towards the
                        // compact header, which has none), rather than only
                        // being clipped away.
                        child: Opacity(
                          opacity: _ease((timeK - 0.05) / 0.6),
                          child: timeRow,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // The slider centres in a short block and sits under the time
              // row in a tall one, and keeps its full width throughout.
              Positioned(
                left: 0,
                right: 0,
                top: ui.lerpDouble(h / 2, h - 20, timeK)! - 24,
                height: 48,
                child: controller.loading
                    ? const Center(
                        child: LinearProgressIndicator(
                          semanticsLabel: 'Opening audio',
                        ),
                      )
                    : sliderFor(open),
              ),
            ],
          ),
        );
      },
    );
  }

  /// One row that morphs with the width it is given, from the Mini-Player's
  /// three controls to the full transport: the play button grows from a plain
  /// icon into the filled circle, and shuffle, repeat and the skip buttons
  /// grow out of nothing, so no control ever pops in or out.
  Widget _transport(BuildContext context, AudioServices audio, bool longForm) {
    final controller = audio.controller;
    final playing = controller.playing;
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        // Previous, play and next at their Mini-Player size.
        const base = 48.0 * 3;
        // What the full row adds: play 48 -> 72, shuffle and repeat 44 each,
        // and, on long tracks, the two 48 dp skip buttons.
        final growth = 24.0 + 88.0 + (longForm ? 96.0 : 0.0);
        final e = ((width - base) / growth).clamp(0.0, 1.0);
        final natural = base + growth * e;
        final count = longForm ? 7 : 5;
        final gap = e * math.max(0.0, width - natural) / (count + 1);

        Widget grow(double factor, Widget child) => ClipRect(
          child: Align(
            widthFactor: factor,
            child: IgnorePointer(
              ignoring: factor < 0.6,
              child: ExcludeSemantics(
                excluding: factor < 0.6,
                // Grows from a point, so a half-open button is a small whole
                // icon rather than a clipped sliver.
                child: Transform.scale(scale: factor, child: child),
              ),
            ),
          ),
        );
        Widget spacer() => SizedBox(width: gap);

        final playDiameter = ui.lerpDouble(48, 72, e)!;
        final row = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            spacer(),
            grow(
              e,
              TransportToggle(
                tooltip: controller.shuffle ? 'Shuffle on' : 'Shuffle off',
                icon: Icons.shuffle_rounded,
                on: controller.shuffle,
                onPressed: () {
                  unawaited(controller.setShuffle(!controller.shuffle));
                  _announce(controller.shuffle ? 'Shuffle on' : 'Shuffle off');
                },
              ),
            ),
            if (longForm) ...[
              spacer(),
              grow(
                e,
                SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    tooltip: 'Back ${audio.store.skipBack.inSeconds} seconds',
                    icon: const Icon(Icons.replay),
                    onPressed: () => controller.seekBy(-audio.store.skipBack),
                  ),
                ),
              ),
            ],
            spacer(),
            SizedBox.square(
              dimension: 48,
              child: IconButton(
                tooltip: 'Previous',
                iconSize: ui.lerpDouble(24, 26, e),
                color: palette.text,
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: controller.hasPrevious ? controller.previous : null,
              ),
            ),
            spacer(),
            SizedBox.square(
              dimension: playDiameter,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  shape: const CircleBorder(),
                  padding: EdgeInsets.zero,
                  backgroundColor: Color.lerp(
                    colors.primary.withValues(alpha: 0),
                    colors.primary,
                    e,
                  ),
                  foregroundColor: Color.lerp(
                    colors.primary,
                    colors.onPrimary,
                    e,
                  ),
                ),
                onPressed: controller.togglePlay,
                child: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: ui.lerpDouble(32, 34, e),
                  semanticLabel: playing ? 'Pause' : 'Play',
                ),
              ),
            ),
            spacer(),
            SizedBox.square(
              dimension: 48,
              child: IconButton(
                tooltip: 'Next',
                iconSize: ui.lerpDouble(24, 26, e),
                color: palette.text,
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: controller.hasNext ? controller.next : null,
              ),
            ),
            if (longForm) ...[
              spacer(),
              grow(
                e,
                SizedBox.square(
                  dimension: 48,
                  child: IconButton(
                    tooltip:
                        'Forward ${audio.store.skipForward.inSeconds} seconds',
                    icon: const Icon(Icons.forward_30),
                    onPressed: () => controller.seekBy(audio.store.skipForward),
                  ),
                ),
              ),
            ],
            spacer(),
            grow(
              e,
              TransportToggle(
                tooltip: '${controller.repeat.label}. Tap to change.',
                icon: controller.repeat == QueueRepeat.one
                    ? Icons.repeat_one
                    : Icons.repeat,
                on: controller.repeat != QueueRepeat.off,
                onPressed: () {
                  controller.cycleRepeat();
                  _announce(controller.repeat.label);
                },
              ),
            ),
            spacer(),
          ],
        );
        return SizedBox(
          width: width,
          height: height,
          child: Align(
            // Right-aligned like the Mini-Player's controls, centred once the
            // row has the whole width.
            alignment: Alignment.lerp(
              Alignment.centerRight,
              Alignment.center,
              e,
            )!,
            // A box that is narrower than the three controls (only possible
            // for a frame while the layout is being resized) scales the row
            // down rather than overflowing.
            child: FittedBox(fit: BoxFit.scaleDown, child: row),
          ),
        );
      },
    );
  }

  void _announce(String text) {
    showMessage(context, text);
  }

  Widget _moreMenu(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
  ) {
    final palette = PortaPalette.of(context);
    return IconButton(
      tooltip: 'More options',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      iconSize: 23,
      icon: Icon(Icons.more_vert, color: palette.muted),
      onPressed: () => _showMoreSheet(context, audio, track),
    );
  }

  void _showMoreSheet(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      isScrollControlled: true,
      builder: (sheetContext) => MoreOptionsSheet(
        audio: audio,
        track: track,
        host: context,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    );
  }
}
