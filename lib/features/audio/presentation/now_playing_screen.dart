import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../media/playback_session.dart';
import '../../media/video_surface.dart';
import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../../../app/porta_theme.dart';
import '../../../shared/porta_page_route.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../../media/play_queue.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import 'equalizer_screen.dart';
import 'now_playing_backdrop.dart';
import 'now_playing_palette.dart';
import 'now_playing_pull_up_bar.dart';

/// Opens Now Playing for the current session. Never starts a new session.
Future<void> openNowPlaying(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const NowPlayingScreen()));

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key, this.embedded = false});

  /// True when shown as a pane beside other content on wide screens.
  final bool embedded;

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

  Uri? _lyricsTrackUri;
  String? _lyricsRevision;
  Future<Lyrics?>? _lyricsFuture;

  @override
  void dispose() {
    _sheetAnim.dispose();
    super.dispose();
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

  void _openSheet(NowPlayingSheetKind kind) {
    setState(() => _activeSheet = kind);
    unawaited(
      _sheetAnim.animateTo(
        1.0,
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
    setState(() {
      _activeSheet = kind;
      _dragAccumulatedPx = 0;
    });
  }

  void _onZoneDragUpdate(DragUpdateDetails details) {
    if (_activeSheet == null) return;
    _dragAccumulatedPx -= details.delta.dy;
    final sheetHeight = math.max(
      260.0,
      MediaQuery.sizeOf(context).height * 0.72,
    );
    _sheetAnim.value = (_dragAccumulatedPx / sheetHeight).clamp(0.0, 1.0);
  }

  void _onZoneDragEnd(DragEndDetails details) {
    final kind = _activeSheet;
    if (kind == null) return;
    final upwardVelocity = -(details.primaryVelocity ?? 0);
    if (_dragAccumulatedPx > 22 || upwardVelocity > 180) {
      HapticFeedback.lightImpact();
      _openSheet(kind);
    } else if (_dragAccumulatedPx.abs() < 4 && upwardVelocity.abs() < 40) {
      _openSheet(kind);
    } else {
      _closeSheet();
    }
  }

  void _onDismissDragUpdate(DragUpdateDetails details) {
    if (_activeSheet == null) return;
    final sheetHeight = math.max(
      260.0,
      MediaQuery.sizeOf(context).height * 0.72,
    );
    final next = _sheetAnim.value - (details.delta.dy / sheetHeight);
    _sheetAnim.value = next.clamp(0.0, 1.0);
  }

  void _onDismissDragEnd(DragEndDetails details) {
    if (_activeSheet == null) return;
    final downwardVelocity = details.primaryVelocity ?? 0;
    if (_sheetAnim.value < 0.85 || downwardVelocity > 220) {
      _closeSheet();
    } else if (_activeSheet case final sheet?) {
      _openSheet(sheet);
    }
  }

  Widget _buildPullUpBar(AudioServices audio) {
    return NowPlayingPullUpBar(
      eqActive: audio.store.effects.changesSound,
      onTapZone: _openSheet,
      onDragStart: _onZoneDragStart,
      onDragUpdate: _onZoneDragUpdate,
      onDragEnd: _onZoneDragEnd,
    );
  }

  Widget _buildSheetOverlay(AudioServices audio, AudioTrack track) {
    final controller = audio.controller;
    return NowPlayingPullUpSheet(
      kind: _activeSheet!,
      progress: _sheetAnim.value,
      track: track,
      lyricsFuture: _lyricsFuture,
      onDismiss: _closeSheet,
      onDismissDragUpdate: _onDismissDragUpdate,
      onDismissDragEnd: _onDismissDragEnd,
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
          ? durationLabel(_until(controller.sleepAt!))
          : 'Off',
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        audio.store,
        ?audio.localLibrary,
      ]),
      builder: (context, _) {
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
          // reaches the transport, the seek bar, the favourite chip and the
          // artwork placeholder without threading it through each widget.
          child: Builder(
            builder: (themed) =>
                _buildScreen(themed, audio, controller, track, chosen),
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
  ) {
    final mediaSize = MediaQuery.sizeOf(context);
    final wideViewport = mediaSize.width >= 720 && mediaSize.height < 700;
    final body = track == null
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nothing is playing. Choose a track in Audio.'),
            ),
          )
        : _content(context, audio, track);
    if (widget.embedded) {
      return Stack(
        children: [
          Positioned.fill(
            child: NowPlayingBackdrop(track: track, palette: chosen),
          ),
          body,
          if (track != null && _activeSheet != null && _sheetAnim.value > 0)
            _buildSheetOverlay(audio, track),
        ],
      );
    }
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
          child: Stack(
            children: [
              Positioned.fill(
                child: NowPlayingBackdrop(track: track, palette: chosen),
              ),
              Scaffold(
                // The backdrop sits behind the whole screen, including the
                // header and the bottom section.
                backgroundColor: Colors.transparent,
                appBar: AppBar(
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
                body: SafeArea(top: false, child: body),
                bottomNavigationBar: track == null || wideViewport
                    ? null
                    : _buildPullUpBar(audio),
              ),
              if (track != null && _activeSheet != null && _sheetAnim.value > 0)
                _buildSheetOverlay(audio, track),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, AudioServices audio, AudioTrack track) {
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
          artwork = GestureDetector(
            onTap: () => _enlarge(context, track),
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity < -400) unawaited(controller.next());
              if (velocity > 400) unawaited(controller.previous());
            },
            child: Semantics(
              label: 'Album artwork. Tap to enlarge, swipe to change track.',
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  // A neutral contact shadow; the cover carries its own depth
                  // instead of glowing in the accent colour.
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.62 : 0.28),
                      blurRadius: 30,
                      offset: const Offset(0, 16),
                      spreadRadius: -12,
                    ),
                  ],
                ),
                child: AudioArtwork(track: track, size: artSize, radius: 28),
              ),
            ),
          );
        }

        final metadataBlock = Column(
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
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (track.isVideo)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: MusicVideoBadge(),
                          ),
                        ),
                      const SizedBox(height: 7),
                      Text(
                        controller.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 18 / 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (track.tags.album?.trim().isNotEmpty ?? false) ...[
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
                if (canFavorite(track))
                  Padding(
                    padding: const EdgeInsets.only(left: 12, right: 8),
                    child: _IconAction(
                      tooltip: favorite
                          ? 'Remove from Favorites'
                          : 'Add to Favorites',
                      selected: favorite,
                      background: colors.primaryContainer,
                      foreground: colors.onPrimaryContainer,
                      icon: favorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      onPressed: () =>
                          setFavorite(context, [track], favorite: !favorite),
                    ),
                  )
                else
                  const SizedBox(width: 12),
                _moreMenu(context, audio, track),
              ],
            ),
            if (controller.message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(message, style: TextStyle(color: colors.error)),
                ),
              ),
          ],
        );

        final progressBlock = _progress(context, audio, controller, status);
        final transport = _transport(context, audio, longForm);

        if (wide || widget.embedded) {
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: wide ? 900 : 480),
                child: wide
                    ? Row(
                        children: [
                          artwork,
                          const SizedBox(width: 32),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                metadataBlock,
                                const SizedBox(height: 22),
                                progressBlock,
                                const SizedBox(height: 24),
                                transport,
                                const SizedBox(height: 12),
                                _buildPullUpBar(audio),
                              ],
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: artwork),
                          const SizedBox(height: 28),
                          metadataBlock,
                          const SizedBox(height: 22),
                          progressBlock,
                          const SizedBox(height: 24),
                          transport,
                          const SizedBox(height: 12),
                          _buildPullUpBar(audio),
                        ],
                      ),
              ),
            ),
          );
        }

        // A tall phone has more height than the composition needs. The cover
        // grows into it and whatever is left becomes even air above and below
        // the block, instead of one empty band trapped under the transport.
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 480,
                minHeight: math.max(0, bounds.maxHeight - 36),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: artwork),
                  const SizedBox(height: 26),
                  metadataBlock,
                  const SizedBox(height: 30),
                  progressBlock,
                  const SizedBox(height: 22),
                  transport,
                ],
              ),
            ),
          ),
        );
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

    return Column(
      children: [
        Row(
          children: [
            Text(durationLabel(elapsed), style: timeStyle),
            const Spacer(),
            // Only surfaces itself while a sleep timer is armed.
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
                          : _Countdown(until: sleepAt!),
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
        ),
        const SizedBox(height: 4),
        if (controller.loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: LinearProgressIndicator(semanticsLabel: 'Opening audio'),
          )
        else
          SliderTheme(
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
                    ? state.buffer.inMilliseconds.toDouble().clamp(
                        0.0,
                        duration,
                      )
                    : null,
                onChanged: seekable
                    ? (value) => setState(() => _scrub = value)
                    : null,
                // One seek when the drag ends, so the engine is not flooded.
                onChangeEnd: seekable
                    ? (value) {
                        setState(() => _scrub = null);
                        unawaited(
                          controller.seek(
                            Duration(milliseconds: value.round()),
                          ),
                        );
                      }
                    : null,
                semanticFormatterCallback: (value) =>
                    durationLabel(Duration(milliseconds: value.round())),
              ),
            ),
          ),
      ],
    );
  }

  Widget _transport(BuildContext context, AudioServices audio, bool longForm) {
    final controller = audio.controller;
    final playing = controller.playing;
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _TransportToggle(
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
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: 'Previous',
            iconSize: 26,
            color: palette.text,
            icon: const Icon(Icons.skip_previous_rounded),
            onPressed: controller.hasPrevious ? controller.previous : null,
          ),
        ),
        SizedBox.square(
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
        ),
        SizedBox.square(
          dimension: 48,
          child: IconButton(
            tooltip: 'Next',
            iconSize: 26,
            color: palette.text,
            icon: const Icon(Icons.skip_next_rounded),
            onPressed: controller.hasNext ? controller.next : null,
          ),
        ),
        if (longForm)
          IconButton(
            tooltip: 'Forward ${audio.store.skipForward.inSeconds} seconds',
            icon: const Icon(Icons.forward_30),
            onPressed: () => controller.seekBy(audio.store.skipForward),
          ),
        _TransportToggle(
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
    );
  }

  void _announce(String text) {
    showAudioMessage(context, text);
  }

  Future<void> _enlarge(BuildContext context, AudioTrack track) =>
      showDialog<void>(
        context: context,
        builder: (dialog) => Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: Stack(
            children: [
              InteractiveViewer(
                maxScale: 4,
                child: LayoutBuilder(
                  builder: (context, bounds) => AudioArtwork(
                    track: track,
                    size: math.min(bounds.maxWidth, 640),
                    radius: 16,
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton.filledTonal(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(dialog),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _moreMenu(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
  ) => PopupMenuButton<String>(
    tooltip: 'More options',
    padding: EdgeInsets.zero,
    iconSize: 22,
    icon: Icon(Icons.more_vert, color: PortaPalette.of(context).muted),
    onSelected: (value) {
      switch (value) {
        case 'bookmarks':
          unawaited(showBookmarksSheet(context, track));
        case 'speed':
          unawaited(showSpeedSheet(context));
        case 'sleep':
          unawaited(showSleepTimerSheet(context));
        case 'eq':
          unawaited(openEqualizer(context));
        case 'info':
          unawaited(showTrackInfo(context, track));
        case 'playlist':
          unawaited(addToPlaylist(context, [track]));
        case 'stop':
          unawaited(audio.controller.stop());
          Navigator.maybePop(context);
      }
    },
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'bookmarks', child: Text('Bookmarks')),
      const PopupMenuItem(value: 'speed', child: Text('Playback speed')),
      const PopupMenuItem(value: 'sleep', child: Text('Sleep timer')),
      const PopupMenuItem(value: 'eq', child: Text('Full equalizer')),
      const PopupMenuItem(value: 'info', child: Text('File information')),
      if (canFavorite(track))
        const PopupMenuItem(value: 'playlist', child: Text('Add to playlist')),
      const PopupMenuItem(value: 'stop', child: Text('Stop and close player')),
    ],
  );
}

/// A transport toggle whose on-state is a tonal field plus the accent glyph,
/// so the state reads by shape as well as colour. The tooltip and the spoken
/// announcement after each press carry it too.
class _TransportToggle extends StatelessWidget {
  const _TransportToggle({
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
            color: on ? colors.primaryContainer : Colors.transparent,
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

/// A 44px square icon action. Toggles carry a tonal field; secondary actions
/// stay bare so nothing competes with the primary play control.
class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.background,
    this.foreground,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool selected;
  final Color? background;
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
            color: background ?? Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Icon(icon, size: 21, color: foreground ?? palette.muted),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sleep-timer countdown that ticks once a second on its own timer, so it
/// does not depend on playback updates.
class _Countdown extends StatefulWidget {
  const _Countdown({required this.until});

  final DateTime until;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(durationLabel(_until(widget.until)));
}

String _speed(double rate) =>
    rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate';

Duration _until(DateTime time) {
  final left = time.difference(DateTime.now());
  return left.isNegative ? Duration.zero : left;
}

// Playback speed -------------------------------------------------------------

Future<void> showSpeedSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.controller,
      builder: (sheet, _) {
        final controller = audio.controller;
        final rate = controller.rate;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Playback speed',
                  style: Theme.of(sheet).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '${_speed(rate)}× · Pitch is preserved.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
                Slider(
                  value: rate.clamp(0.5, 3.0),
                  min: 0.5,
                  max: 3,
                  divisions: 50,
                  label: '${_speed(rate)}×',
                  onChanged: controller.setRate,
                  semanticFormatterCallback: (value) =>
                      '${value.toStringAsFixed(2)} times',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final speed in playbackSpeeds)
                      ChoiceChip(
                        label: Text('${_speed(speed)}×'),
                        selected: (rate - speed).abs() < 0.001,
                        onSelected: (_) => controller.setRate(speed),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => controller.setRate(1),
                    child: const Text('Reset to normal speed'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Sleep timer ----------------------------------------------------------------

Future<void> showSleepTimerSheet(BuildContext context) async {
  final controller = AudioScope.of(context).controller;
  const custom = Duration(days: 1);
  const afterTrack = Duration(days: 2);
  final choice = await showModalBottomSheet<Duration?>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Sleep timer',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
              subtitle: const Text('Playback pauses when the timer ends.'),
            ),
            for (final minutes in [5, 10, 15, 30, 45, 60])
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('$minutes minutes'),
                onTap: () => Navigator.pop(sheet, Duration(minutes: minutes)),
              ),
            ListTile(
              leading: const Icon(Icons.music_off_outlined),
              title: const Text('End of current track'),
              onTap: () => Navigator.pop(sheet, afterTrack),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Custom duration'),
              onTap: () => Navigator.pop(sheet, custom),
            ),
            if (controller.sleepTimerActive)
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Turn off sleep timer'),
                onTap: () => Navigator.pop(sheet, Duration.zero),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == Duration.zero) {
    controller.cancelSleepTimer();
  } else if (choice == afterTrack) {
    controller.sleepAfterCurrentTrack();
  } else if (choice == custom) {
    final text = await askForText(
      context,
      title: 'Custom sleep timer',
      label: 'Minutes (1 to 720)',
      action: 'Start',
      maxLength: 3,
    );
    final minutes = int.tryParse(text?.trim() ?? '');
    if (minutes == null || minutes < 1 || minutes > 720) {
      if (text != null && context.mounted) {
        showAudioMessage(context, 'Enter a number of minutes from 1 to 720.');
      }
      return;
    }
    controller.setSleepTimer(Duration(minutes: minutes));
  } else {
    controller.setSleepTimer(choice);
  }
}

// Bookmarks ------------------------------------------------------------------

Future<void> showBookmarksSheet(
  BuildContext context,
  AudioTrack track,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.store,
      builder: (sheet, _) {
        final marks = audio.store.bookmarks(track.reference);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    'Bookmarks',
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                  subtitle: Text(track.title, maxLines: 1),
                ),
                if (canFavorite(track))
                  ListTile(
                    leading: const Icon(Icons.bookmark_add_outlined),
                    title: Text(
                      'Add bookmark at ${durationLabel(audio.controller.state.position)}',
                    ),
                    onTap: () => runAudioAction(
                      sheet,
                      () => audio.store.addBookmark(
                        track.reference,
                        Bookmark(audio.controller.state.position),
                      ),
                    ),
                  )
                else
                  const ListTile(
                    title: Text(
                      'Bookmarks are available for files in your library.',
                    ),
                  ),
                if (marks.isEmpty && canFavorite(track))
                  const ListTile(title: Text('No bookmarks yet.')),
                for (final (index, mark) in marks.indexed)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(durationLabel(mark.position)),
                    subtitle: mark.label.isEmpty ? null : Text(mark.label),
                    onTap: () {
                      Navigator.pop(sheet);
                      unawaited(audio.controller.seek(mark.position));
                    },
                    trailing: IconButton(
                      tooltip: 'Remove bookmark',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => runAudioAction(
                        sheet,
                        () =>
                            audio.store.removeBookmark(track.reference, index),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Track information ----------------------------------------------------------

/// Shows the facts PORTA knows about [track]. Missing values are omitted
/// rather than invented.
Future<void> showTrackInfo(BuildContext context, AudioTrack track) {
  final audio = AudioScope.of(context);
  final resolved = audio.loadedLibrary?.resolve(track) ?? track;
  final controller = audio.controller;
  final current = controller.track?.reference == track.reference;
  final state = controller.state;
  final params = state.audioParams;
  final tags = resolved.tags;
  final location = resolved.reference.scheme == 'file'
      ? resolved.reference.toFilePath()
      : null;
  final facts = <(String, String)>[
    ('Title', resolved.title),
    ('Filename', resolved.filename),
    if (tags.artist case final value?) ('Artist', value),
    if (tags.album case final value?) ('Album', value),
    if (tags.albumArtist case final value?) ('Album artist', value),
    if (tags.composer case final value?) ('Composer', value),
    if (tags.genre case final value?) ('Genre', value),
    if (tags.year case final value?) ('Year', '$value'),
    if (tags.track case final value?) ('Track number', '$value'),
    if (tags.disc case final value?) ('Disc number', '$value'),
    if (resolved.duration ?? (current ? state.duration : null) case final value?
        when value > Duration.zero)
      ('Duration', durationLabel(value)),
    if (resolved.format case final value?) ('Format', value),
    if (current)
      if (state.track.audio.codec case final codec? when codec.isNotEmpty)
        ('Codec', codec),
    if (current)
      if (state.audioBitrate case final bitrate?
          when bitrate.isFinite && bitrate > 0)
        ('Bitrate', '${(bitrate / 1000).round()} kb/s'),
    if (current)
      if (params.sampleRate case final rate?) ('Sample rate', '$rate Hz'),
    if (current)
      if (params.channelCount case final channels?)
        (
          'Channels',
          channels == 1
              ? 'Mono'
              : channels == 2
              ? 'Stereo'
              : '$channels',
        ),
    ('File size', resolved.details.sizeLabel),
    if (resolved.volume case final value?) ('Storage', value),
    if (location != null) ('Location', location),
    if (resolved.modified case final value?) ('Modified', dateLabel(value)),
  ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              'File information',
              style: Theme.of(sheet).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final (label, value) in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Semantics(
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 120,
                        child: Text(
                          label,
                          style: TextStyle(
                            color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(child: SelectableText(value)),
                    ],
                  ),
                ),
              ),
            if (!current)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Codec, bitrate and sample rate appear while this track plays.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy information'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: [
                          for (final (label, value) in facts) '$label: $value',
                        ].join('\n'),
                      ),
                    );
                    if (sheet.mounted) showAudioMessage(sheet, 'Copied.');
                  },
                ),
                if (canFavorite(track))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Add to playlist'),
                    onPressed: () {
                      Navigator.pop(sheet);
                      addToPlaylist(context, [track]);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

// Lyrics ---------------------------------------------------------------------

/// Picks an offline `.lrc` or text lyrics file, validates it, and persists
/// it in [AudioStore] for [track] without altering the audio file.
Future<Lyrics?> pickAndSaveOfflineLyrics(
  BuildContext context,
  AudioTrack track, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
}) async {
  final file = await pickFile();
  if (file == null) return null;
  try {
    final bytes = await file.access.readAll(maxBytes: 512 * 1024);
    final text = utf8.decode(bytes, allowMalformed: true);
    final parsed = parseLyrics(text);
    if (!context.mounted) return null;
    if (parsed.isEmpty) {
      showAudioMessage(context, 'That file has no lyrics PORTA can read.');
      return null;
    }
    final store = AudioScope.of(context).store;
    final saved = await runAudioAction(
      context,
      () => store.setAddedLyrics(
        track.reference,
        text,
        sourceName: file.details.name,
      ),
      success: 'Added offline lyrics for ${track.title}.',
    );
    return saved ? parsed : null;
  } on FileReadException {
    if (context.mounted) {
      showAudioMessage(
        context,
        'Lyrics files must be 512 KiB or smaller and readable.',
      );
    }
    return null;
  } finally {
    await file.releaseSelection?.call();
  }
}

/// Offline lyrics from a matching `.lrc` file, embedded tags, or a lyrics file
/// the listener opens. PORTA never downloads lyrics and never changes them.
///
/// Opened for the playing track, the screen follows track changes. Results
/// of a lookup that finishes after the track changed are ignored.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({
    super.key,
    required this.track,
    this.pickFile = pickSystemFile,
  });

  final AudioTrack track;
  final Future<SelectedFile?> Function() pickFile;

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  late AudioServices _audio;
  late AudioTrack _track = widget.track;
  late bool _following;
  Future<Lyrics?>? _lyrics;
  bool _follow = true;
  int _line = -1;
  Map<int, GlobalKey> _keys = {};
  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lyrics != null) return;
    _audio = AudioScope.of(context);
    _following = _audio.controller.track == widget.track;
    _audio.controller.current.addListener(_trackChanged);
    _load(widget.track);
  }

  @override
  void dispose() {
    _audio.controller.current.removeListener(_trackChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _load(AudioTrack track) {
    _track = track;
    _line = -1;
    _follow = true;
    // New keys for a new set of lines; old line widgets are discarded.
    _keys = {};
    final library = _audio.loadedLibrary;
    _lyrics = library?.lyrics(track) ?? Future.value(null);
  }

  void _trackChanged() {
    final current = _audio.controller.track;
    if (!_following || current == null || current == _track || !mounted) {
      return;
    }
    setState(() => _load(current));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _openFile() async {
    final track = _track;
    final parsed = await pickAndSaveOfflineLyrics(
      context,
      track,
      pickFile: widget.pickFile,
    );
    if (!mounted || track != _track || parsed == null) return;
    setState(() {
      _keys = {};
      _line = -1;
      _lyrics = Future.value(parsed);
    });
  }

  Future<void> _removeAdded() async {
    final track = _track;
    final removed = await runAudioAction(
      context,
      () => _audio.store.clearAddedLyrics(track.reference),
      success: 'Removed added offline lyrics.',
    );
    if (!mounted || !removed || track != _track) return;
    setState(() => _load(track));
  }

  void _followLine(int line) {
    if (line == _line) return;
    _line = line;
    if (!_follow || line < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _keys[line]?.currentContext;
      if (target == null || !mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.4,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final audio = _audio;
    final store = audio.store;
    final colors = Theme.of(context).colorScheme;
    final scale = store.lyricsScale;
    final centered = store.lyricsCentered;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_track.tags.artist case final artist?)
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Smaller text',
            icon: const Icon(Icons.text_decrease),
            onPressed: scale <= 0.8
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale - 0.1),
                  ),
          ),
          IconButton(
            tooltip: 'Larger text',
            icon: const Icon(Icons.text_increase),
            onPressed: scale >= 2.0
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale + 0.1),
                  ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Lyrics options',
            onSelected: (value) {
              switch (value) {
                case 'align':
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsStyle(centered: !centered),
                    ),
                  );
                case 'open':
                  unawaited(_openFile());
                case 'removeAdded':
                  unawaited(_removeAdded());
                case 'earlier' || 'later' || 'reset':
                  final current = store.lyricsOffset(_track.reference);
                  final next = switch (value) {
                    'earlier' => current - const Duration(milliseconds: 500),
                    'later' => current + const Duration(milliseconds: 500),
                    _ => Duration.zero,
                  };
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsOffset(_track.reference, next),
                      success: next == Duration.zero
                          ? 'Lyrics timing reset.'
                          : 'Lyrics timing ${_offsetLabel(next)}.',
                    ),
                  );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'align',
                child: Text(centered ? 'Align left' : 'Centre lines'),
              ),
              const PopupMenuItem(
                value: 'earlier',
                child: Text('Show lines 0.5 s earlier'),
              ),
              const PopupMenuItem(
                value: 'later',
                child: Text('Show lines 0.5 s later'),
              ),
              if (store.lyricsOffset(_track.reference) != Duration.zero)
                PopupMenuItem(
                  value: 'reset',
                  child: Text(
                    'Reset timing (${_offsetLabel(store.lyricsOffset(_track.reference))})',
                  ),
                ),
              const PopupMenuItem(
                value: 'open',
                child: Text('Open lyrics file'),
              ),
              if (store.hasAddedLyrics(_track.reference))
                const PopupMenuItem(
                  value: 'removeAdded',
                  child: Text('Remove added lyrics'),
                ),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => FutureBuilder<Lyrics?>(
          future: _lyrics,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final lyrics = snapshot.data;
            if (lyrics == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'No lyrics found for this track.\n\nPORTA reads offline lyrics added here, embedded lyrics in the file, or a .lrc file with the same name in the same folder.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: _openFile,
                      ),
                    ],
                  ),
                ),
              );
            }
            return NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                if (lyrics.synced && _follow) setState(() => _follow = false);
                return false;
              },
              child: ListenableBuilder(
                listenable: audio.controller,
                builder: (context, _) {
                  final playingThis = audio.controller.track == _track;
                  final line = playingThis
                      ? lyrics.lineAt(
                          audio.controller.state.position -
                              store.lyricsOffset(_track.reference),
                        )
                      : -1;
                  _followLine(line);
                  final base = Theme.of(context).textTheme.titleMedium!;
                  return Stack(
                    children: [
                      ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
                        itemCount: lyrics.lines.length,
                        itemBuilder: (context, index) {
                          final entry = lyrics.lines[index];
                          final current = index == line;
                          final text = Text(
                            entry.text,
                            textAlign: centered
                                ? TextAlign.center
                                : TextAlign.start,
                            style: base.copyWith(
                              fontSize: (base.fontSize ?? 16) * scale,
                              height: 1.4,
                              fontWeight: current
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: !lyrics.synced || current
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                          );
                          return Padding(
                            key: _keys.putIfAbsent(index, GlobalKey.new),
                            padding: EdgeInsets.symmetric(
                              vertical: entry.text.isEmpty ? 10 : 6,
                            ),
                            // Synchronized lines can be tapped to play from
                            // their real timestamp. Plain lyrics have no
                            // timestamps, so they never seek.
                            child: lyrics.synced && playingThis
                                ? InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () {
                                      setState(() => _follow = true);
                                      unawaited(
                                        audio.controller.seek(
                                          entry.time! +
                                              store.lyricsOffset(
                                                _track.reference,
                                              ),
                                        ),
                                      );
                                    },
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: text,
                                    ),
                                  )
                                : SizedBox(width: double.infinity, child: text),
                          );
                        },
                      ),
                      if (lyrics.synced && !_follow && playingThis)
                        Positioned(
                          bottom: 24,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: FilledButton.tonalIcon(
                              icon: const Icon(Icons.my_location),
                              label: const Text('Return to current line'),
                              onPressed: () {
                                setState(() => _follow = true);
                                _line = -2;
                              },
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: _LyricsControls(controller: audio.controller),
    );
  }
}

/// Compact playback controls so the listener can pause without leaving
/// Lyrics.
class _LyricsControls extends StatelessWidget {
  const _LyricsControls({required this.controller});

  final AudioController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (!controller.active) return const SizedBox.shrink();
      final state = controller.state;
      final total = state.duration.inMilliseconds;
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.surfaceContainerHigh,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 2,
                  value: total <= 0
                      ? 0
                      : (state.position.inMilliseconds / total).clamp(0.0, 1.0),
                ),
              ),
              Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      controller.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous',
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: controller.previous,
                  ),
                  IconButton(
                    tooltip: controller.playing ? 'Pause' : 'Play',
                    iconSize: 32,
                    icon: Icon(
                      controller.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: colors.primary,
                    ),
                    onPressed: controller.togglePlay,
                  ),
                  IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: controller.hasNext ? controller.next : null,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// "0.5 s later" or "1.5 s earlier" for a lyrics timing offset.
String _offsetLabel(Duration offset) {
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative ? '$seconds s earlier' : '$seconds s later';
}
