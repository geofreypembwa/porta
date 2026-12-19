import 'dart:async';
import 'dart:io' show Platform;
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
import 'now_playing_pull_up_bar.dart';
import 'artwork_carousel.dart';
import 'lyrics_screen.dart';
import 'more_options_sheet.dart';
import 'now_playing_controls.dart';
import 'now_playing_route.dart';
import 'now_playing_sheets.dart';
import 'player_composition.dart';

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
    with SingleTickerProviderStateMixin {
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
  NowPlayingSheetKind? _activeSheet;
  double _dragAccumulatedPx = 0;
  bool _sheetDragging = false;

  Uri? _lyricsTrackUri;
  String? _lyricsRevision;
  Future<Lyrics?>? _lyricsFuture;

  final ScrollController _scrollController = ScrollController();
  NowPlayingRoute? _dismissRoute;
  bool _draggingDismiss = false;

  bool get _isPhone => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    // A music video is still an audio-player destination here. Keep the
    // unified player in portrait while it is open; the standalone video
    // player owns rotation separately through its explicit rotate action.
    if (_isPhone && !widget.embedded) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
    }
  }

  @override
  void dispose() {
    if (_isPhone && !widget.embedded) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    _scrollController.dispose();
    _sheetAnim.dispose();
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
    final addedText = audio.store.addedLyricsFor(track.reference)?.text;
    if (_lyricsTrackUri == track.reference && _lyricsRevision == addedText) {
      return;
    }
    _lyricsTrackUri = track.reference;
    _lyricsRevision = addedText;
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

  /// Detent a sheet opens to. Queue rests half open so the dimmed Now Playing
  /// cover keeps peeking above its rounded top; Equalizer and Lyrics open
  /// fully.
  double _restingProgress(NowPlayingSheetKind kind) =>
      kind == NowPlayingSheetKind.queue
      ? NowPlayingPullUpSheet.halfProgressFor(context)
      : 1.0;

  void _openSheet(NowPlayingSheetKind kind) {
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

  /// Lets go of a drag that pulled [kind] up: the sheet runs on from where the
  /// finger left it to its resting height. (Choosing a destination while one is
  /// already open goes through [_openSheet], which deliberately does not move
  /// the sheet, so the height and the transition carry on undisturbed.)
  void _settleOpen(NowPlayingSheetKind kind) {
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
    _sheetAnim.stop();
    _sheetDragging = false;
    setState(() {
      _activeSheet = kind;
      _dragAccumulatedPx = 0;
    });
  }

  double _sheetTravelDistance(NowPlayingSheetKind kind) =>
      kind == NowPlayingSheetKind.queue
      ? NowPlayingPullUpSheet.maxHeightFor(context, kind)
      : math.max(
          260.0,
          NowPlayingPullUpSheet.maxHeightFor(context, kind) * 0.94,
        );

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
      _settleOpen(kind);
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
    if (kind == NowPlayingSheetKind.queue) {
      _settleQueueSheet(velocityDy);
      return;
    }
    if (_sheetAnim.value < 0.85 || velocityDy > 220) {
      _closeSheet();
    } else {
      _openSheet(kind);
    }
  }

  /// Release speed (logical px/s) above which a swipe is a flick: it then steps
  /// to the next detent in its direction instead of settling on the nearest one.
  static const double _queueFlingVelocity = 240;

  /// Settles the Queue sheet on a detent (closed, half, full). A flick moves one
  /// detent the way it was thrown, so a short upward swipe still reaches full
  /// and a short downward swipe closes from half; anything slower rests on the
  /// nearest detent to where the finger let go.
  void _settleQueueSheet(double velocityDy) {
    if (_activeSheet != NowPlayingSheetKind.queue) return;
    final half = NowPlayingPullUpSheet.halfProgressFor(context);
    final detents = <double>[0.0, half, 1.0];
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
      eqActive: audio.store.effects.changesSound,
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
        // A track without a cover has no colour of its own, so it borrows one
        // from the curated set. The choice is derived from the track, so it
        // holds for as long as that track is on screen and only a different
        // track picks another.
        final chosen = NowPlayingPalette.forTrack(track);
        final base = Theme.of(context);
        final colors = chosen?.colorsFor(base.brightness);
        // Keep one Theme node regardless of whether the track carries a cover
        // or borrows a palette so track switches never remount the player tree.
        final themedData = colors == null
            ? base
            : base.copyWith(
                colorScheme: base.colorScheme.copyWith(
                  primary: colors.accent,
                  onPrimary: colors.onAccent,
                  primaryContainer: colors.container,
                  onPrimaryContainer: colors.onContainer,
                ),
                chipTheme: base.chipTheme.copyWith(
                  selectedColor: colors.container,
                ),
                // The app theme pins these to the fixed ember accent, so they are
                // restated here or the seek bar and the Equalizer faders would stay
                // orange on a tinted screen.
                sliderTheme: base.sliderTheme.copyWith(
                  activeTrackColor: colors.accent,
                  thumbColor: colors.accent,
                  overlayColor: colors.accent.withValues(alpha: 0.16),
                  inactiveTrackColor: colors.accent.withValues(alpha: 0.26),
                ),
                progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
                  color: colors.accent,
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
        if (!didPop && _activeSheet != null) _closeSheet();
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
                  bottomNavigationBar: ClipRect(
                    key: const ValueKey('now-playing-bar'),
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: track != null && routeProgress >= 1.0
                          ? (1 - _sheetAnim.value).clamp(0.0, 1.0)
                          : 0.0,
                      child: track != null && routeProgress >= 1.0
                          ? Offstage(
                              offstage: (1 - _sheetAnim.value) <= 0.001,
                              child: _buildPullUpBar(audio, track),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  body: Builder(
                    builder: (context) {
                      final fold = (1 - _sheetAnim.value).clamp(0.0, 1.0);
                      final chrome = routeProgress >= 1.0;
                      return Column(
                        children: [
                          // The three slots always exist, so the body keeps its
                          // element (and its recognizers) as the chrome comes
                          // and goes; only their size changes.
                          ClipRect(
                            key: const ValueKey('now-playing-header'),
                            child: Align(
                              // The toolbar folds away but the status bar's own
                              // height stays, so the compact header never runs
                              // under the clock and the status icons.
                              alignment: Alignment.topCenter,
                              heightFactor: chrome
                                  ? (inset.top + kToolbarHeight * fold) /
                                        (inset.top + kToolbarHeight)
                                  : 0.0,
                              // Out of hit testing and semantics once folded
                              // away, but still mounted.
                              child: chrome
                                  ? IgnorePointer(
                                      ignoring: fold <= 0.001,
                                      child: ExcludeSemantics(
                                        excluding: fold <= 0.001,
                                        child: _buildHeader(context, inset.top),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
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
                                  bottom: chrome && track != null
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
          artwork = GestureDetector(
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
          artwork = ArtworkCarousel(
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
          );
        }

        final metadataBlock = LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 220 || constraints.maxHeight < 90;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              controller.title,
                              key: const ValueKey('now-playing-title'),
                              maxLines: compact ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: compact
                                  ? theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    )
                                  : theme.textTheme.headlineSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                            ),
                          ),
                          if (track.isVideo && !compact)
                            const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: MusicVideoBadge(),
                              ),
                            ),
                          SizedBox(height: compact ? 2 : 7),
                          Text(
                            controller.artist,
                            key: const ValueKey('now-playing-artist'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 12 : 14,
                              height: compact ? 16 / 12 : 18 / 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (!compact &&
                              (track.tags.album?.trim().isNotEmpty ??
                                  false)) ...[
                            const SizedBox(height: 3),
                            Text(
                              track.tags.album!.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: secondaryStyle,
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(width: 12),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          if (canFavorite(track)) ...[
                            NowPlayingIconAction(
                              tooltip: favorite
                                  ? 'Remove from Favorites'
                                  : 'Add to Favorites',
                              selected: favorite,
                              foreground: favorite ? colors.primary : null,
                              icon: favorite
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              onPressed: () => setFavorite(context, [
                                track,
                              ], favorite: !favorite),
                            ),
                            const SizedBox(width: 4),
                          ],
                          _moreMenu(context, audio, track),
                        ],
                      ),
                    ],
                  ],
                ),
                if (!compact)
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
            );
          },
        );

        final progressBlock = _progress(context, audio, controller, status);
        final transport = _transport(context, audio, longForm);

        final composition = PlayerCompositionLayout(
          progress: _sheetAnim.value,
          routeProgress: routeProgress,
          sourceRect: widget.sourceRect,
          artwork: FittedBox(fit: BoxFit.contain, child: artwork),
          metadata: metadataBlock,
          progressBlock: progressBlock,
          transport: transport,
          destination: _activeSheet == null
              ? const SizedBox.shrink()
              : ColoredBox(
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                    top: false,
                    child: _buildDestinationContent(audio, track),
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

    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 4,
        trackShape: const RoundedRectSliderTrackShape(),
        activeTrackColor: colors.primary,
        inactiveTrackColor: NowPlayingPalette.forTrack(controller.track) == null
            ? palette.border
            : colors.primary.withValues(alpha: 0.26),
        secondaryActiveTrackColor: palette.muted.withValues(alpha: 0.42),
        thumbColor: colors.primary,
        overlayColor: colors.primary.withValues(alpha: 0.12),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 6,
          elevation: 0,
          pressedElevation: 0,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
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
        // Only the compact header block is shorter than the full time row,
        // gap and slider.
        final compact = constraints.maxHeight < expandedProgressHeight;
        final progressWidget = compact
            // The slider keeps its full width in the short header strip. A
            // FittedBox would have scaled the width down with the height.
            ? SizedBox(
                height: constraints.maxHeight,
                width: constraints.maxWidth,
                child: OverflowBox(
                  minHeight: 48,
                  maxHeight: 48,
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: constraints.maxWidth,
                    height: 48,
                    child: slider,
                  ),
                ),
              )
            : slider;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact)
              Row(
                children: [
                  Text(durationLabel(elapsed), style: timeStyle),
                  const Spacer(),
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 2,
                      ),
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
              ),
            if (!compact) const SizedBox(height: 4),
            if (controller.loading)
              Padding(
                padding: compact
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(vertical: 14),
                child: const LinearProgressIndicator(
                  semanticsLabel: 'Opening audio',
                ),
              )
            else
              progressWidget,
          ],
        );
      },
    );
  }

  Widget _transport(BuildContext context, AudioServices audio, bool longForm) {
    final controller = audio.controller;
    final playing = controller.playing;
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    final previous = SizedBox.square(
      dimension: 48,
      child: IconButton(
        tooltip: 'Previous',
        iconSize: 26,
        color: palette.text,
        icon: const Icon(Icons.skip_previous_rounded),
        onPressed: controller.hasPrevious ? controller.previous : null,
      ),
    );
    final playPause = SizedBox.square(
      dimension: 72,
      child: FilledButton(
        style: FilledButton.styleFrom(
          shape: const CircleBorder(),
          padding: EdgeInsets.zero,
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
        ),
        onPressed: controller.togglePlay,
        child: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 34,
          semanticLabel: playing ? 'Pause' : 'Play',
        ),
      ),
    );
    final next = SizedBox.square(
      dimension: 48,
      child: IconButton(
        tooltip: 'Next',
        iconSize: 26,
        color: palette.text,
        icon: const Icon(Icons.skip_next_rounded),
        onPressed: controller.hasNext ? controller.next : null,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.contain,
        alignment: Alignment.centerRight,
        child: SizedBox(
          // Lay the row out at its natural minimum and let the FittedBox
          // scale it into narrower boxes. Long-form tracks add two 48 dp skip
          // buttons: 2 x 44 + 2 x 48 + 72 + 2 x 48 = 352 dp.
          width: math.max(longForm ? 352 : 320, constraints.maxWidth),
          height: 72,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TransportToggle(
                tooltip: controller.shuffle ? 'Shuffle on' : 'Shuffle off',
                icon: Icons.shuffle_rounded,
                on: controller.shuffle,
                onPressed: () {
                  unawaited(controller.setShuffle(!controller.shuffle));
                  _announce(controller.shuffle ? 'Shuffle on' : 'Shuffle off');
                },
              ),
              if (longForm)
                IconButton(
                  tooltip: 'Back ${audio.store.skipBack.inSeconds} seconds',
                  icon: const Icon(Icons.replay),
                  onPressed: () => controller.seekBy(-audio.store.skipBack),
                ),
              previous,
              playPause,
              next,
              if (longForm)
                IconButton(
                  tooltip:
                      'Forward ${audio.store.skipForward.inSeconds} seconds',
                  icon: const Icon(Icons.forward_30),
                  onPressed: () => controller.seekBy(audio.store.skipForward),
                ),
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
            ],
          ),
        ),
      ),
    );
  }

  void _announce(String text) {
    showAudioMessage(context, text);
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
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    );
  }
}
