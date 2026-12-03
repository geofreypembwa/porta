import 'dart:async';
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../app/porta_theme.dart';
import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../../media/play_queue.dart';
import '../../media/playback_session.dart';
import '../data/video_store.dart';
import '../domain/video_item.dart';
import '../playback/video_playback.dart';
import '../video_services.dart';
import 'video_common.dart';
import 'video_sheets.dart';

/// Opens the player for the current video session. Never starts a new one.
Future<void> openVideoPlayer(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const VideoPlayerScreen()));

/// The full player. Portrait, fullscreen and picture-in-picture draw the same
/// session texture, so switching between them never restarts playback.
/// Leaving the player keeps the video playing in PORTA's floating mini player
/// until the viewer pauses or closes it.
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({super.key, this.pickSubtitle = pickSystemFile});

  final Future<SelectedFile?> Function() pickSubtitle;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

enum _Drag { seek, brightness, volume, pan }

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  bool _controls = true;
  Timer? _hide;
  int _menus = 0;
  bool _locked = false;
  bool _showUnlock = false;
  Timer? _unlockTimer;
  bool _fullscreen = false;
  bool _orientationLocked = false;
  VideoFit _fit = VideoFit.fit;
  double? _aspect;
  double _zoom = 1;
  Offset _pan = Offset.zero;
  double? _scrub;
  bool _remaining = false;
  Future<bool>? _pipSupported;

  // Gestures.
  _Drag? _drag;
  Offset _dragStart = Offset.zero;
  double _zoomStart = 1;
  Offset _panStart = Offset.zero;
  Duration _seekBase = Duration.zero;
  Duration? _seekTarget;
  double _valueBase = 0;
  bool _brightnessChanged = false;
  String? _feedback;
  Timer? _feedbackTimer;
  Offset? _tapPosition;
  int _tapSeconds = 0;
  DateTime _lastDoubleTap = DateTime.fromMillisecondsSinceEpoch(0);

  /// Captured here because ancestors must not be looked up in dispose.
  VideoServices? _video;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _video = VideoScope.of(context);
    _pipSupported ??= _video!.platform.pipSupported();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _unlockTimer?.cancel();
    _feedbackTimer?.cancel();
    if (_brightnessChanged) unawaited(_video?.platform.setBrightness(null));
    if (_fullscreen) unawaited(defaultExitNativeFullscreen());
    if (_orientationLocked) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    super.dispose();
  }

  // Controls visibility ----------------------------------------------------

  void _showControls() {
    setState(() => _controls = true);
    _scheduleHide();
  }

  /// Controls hide after the chosen delay while playing, never while a menu
  /// is open, the viewer is seeking, or playback is paused.
  void _scheduleHide() {
    _hide?.cancel();
    _hide = null;
    final video = VideoScope.of(context);
    final timeout = video.store.settings.controlsTimeout;
    if (timeout <= 0 ||
        !video.playback.playing ||
        _menus > 0 ||
        _scrub != null) {
      return;
    }
    _hide = Timer(Duration(seconds: timeout), () {
      if (mounted && _menus == 0 && _scrub == null && video.playback.playing) {
        setState(() => _controls = false);
      }
    });
  }

  Future<void> _menu(Future<void> Function() open) async {
    _menus++;
    _hide?.cancel();
    try {
      await open();
    } finally {
      _menus--;
      if (mounted) _scheduleHide();
    }
  }

  void _say(String text) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = text);
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _feedback = null);
    });
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        text,
        TextDirection.ltr,
      ),
    );
  }

  // Fullscreen and orientation ------------------------------------------------

  Future<void> _toggleFullscreen() async {
    final entering = !_fullscreen;
    setState(() => _fullscreen = entering);
    if (entering) {
      await defaultEnterNativeFullscreen();
    } else {
      await defaultExitNativeFullscreen();
      if (_orientationLocked) {
        _orientationLocked = false;
        await SystemChrome.setPreferredOrientations(const []);
      }
    }
  }

  Future<void> _toggleOrientationLock() async {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    _orientationLocked = !_orientationLocked;
    await SystemChrome.setPreferredOrientations(
      !_orientationLocked
          ? const []
          : landscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
    if (mounted) {
      setState(() {});
      _say(
        _orientationLocked ? 'Rotation locked' : 'Rotation follows the device',
      );
    }
  }

  // Gestures --------------------------------------------------------------------

  void _onTap() {
    if (_locked) {
      setState(() => _showUnlock = true);
      _unlockTimer?.cancel();
      _unlockTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _showUnlock = false);
      });
      return;
    }
    if (_controls) {
      _hide?.cancel();
      setState(() => _controls = false);
    } else {
      _showControls();
    }
  }

  void _onDoubleTap(Size size, VideoPlayback playback, VideoSettings settings) {
    final x = _tapPosition?.dx ?? size.width / 2;
    if (x > size.width / 3 && x < size.width * 2 / 3) {
      unawaited(playback.togglePlay());
      return;
    }
    final forward = x >= size.width * 2 / 3;
    final step = forward ? settings.seekForward : -settings.seekBack;
    final now = DateTime.now();
    // Repeated double taps on the same side add up.
    final continuing =
        now.difference(_lastDoubleTap) < const Duration(milliseconds: 1200) &&
        _tapSeconds.sign == step.sign;
    _tapSeconds = continuing ? _tapSeconds + step : step;
    _lastDoubleTap = now;
    unawaited(playback.seekBy(Duration(seconds: step)));
    _say('${_tapSeconds > 0 ? '+' : '−'}${_tapSeconds.abs()} s');
  }

  void _scaleStart(ScaleStartDetails details, VideoPlayback playback) {
    _drag = null;
    _dragStart = details.localFocalPoint;
    _zoomStart = _zoom;
    _panStart = _pan;
    _seekBase = playback.state.position;
  }

  Future<void> _scaleUpdate(
    ScaleUpdateDetails details,
    Size size,
    VideoServices video,
  ) async {
    final settings = video.store.settings;
    final playback = video.playback;
    if (details.pointerCount >= 2) {
      if (!settings.pinchZoom) return;
      _drag = _Drag.pan;
      setState(() {
        _zoom = (_zoomStart * details.scale).clamp(1.0, 4.0);
        if (_zoom == 1) _pan = Offset.zero;
      });
      return;
    }
    final delta = details.localFocalPoint - _dragStart;
    if (_drag == null) {
      if (delta.distance < 18) return;
      if (_zoom > 1) {
        _drag = _Drag.pan;
      } else if (delta.dx.abs() > delta.dy.abs()) {
        if (!settings.swipeSeek || playback.state.duration <= Duration.zero) {
          return;
        }
        _drag = _Drag.seek;
      } else if (_dragStart.dx < size.width / 2) {
        if (!settings.brightnessGesture || !video.platform.android) return;
        _drag = _Drag.brightness;
        _valueBase = await video.platform.brightness() ?? 0.5;
      } else {
        if (!settings.volumeGesture) return;
        _drag = _Drag.volume;
        _valueBase = playback.volume;
      }
    }
    switch (_drag!) {
      case _Drag.pan:
        setState(() => _pan = _panStart + delta);
      case _Drag.seek:
        // A full-width swipe moves up to 90 seconds. The engine seeks once,
        // when the finger lifts.
        final span = playback.state.duration < const Duration(seconds: 90)
            ? playback.state.duration
            : const Duration(seconds: 90);
        final offset = span * (delta.dx / size.width);
        var target = _seekBase + offset;
        if (target < Duration.zero) target = Duration.zero;
        if (target > playback.state.duration) target = playback.state.duration;
        _seekTarget = target;
        final moved = target - _seekBase;
        _say(
          '${moved.isNegative ? '−' : '+'}${videoTime(moved.abs())}  →  ${videoTime(target)}',
        );
      case _Drag.brightness:
        final value = (_valueBase - delta.dy / size.height).clamp(0.01, 1.0);
        _brightnessChanged = true;
        unawaited(video.platform.setBrightness(value));
        _say('Brightness ${(value * 100).round()}%');
      case _Drag.volume:
        final value = (_valueBase - delta.dy / size.height * 100).clamp(
          0.0,
          100.0,
        );
        unawaited(playback.setVolume(value));
        _say('Volume ${value.round()}%');
    }
  }

  void _scaleEnd(VideoPlayback playback) {
    if (_drag == _Drag.seek && _seekTarget != null) {
      unawaited(playback.seek(_seekTarget!));
    }
    _drag = null;
    _seekTarget = null;
  }

  // Build ----------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final playback = video.playback;
    return PopScope(
      canPop: !_fullscreen && !_locked,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_locked) {
          setState(() => _showUnlock = true);
        } else if (_fullscreen) {
          unawaited(_toggleFullscreen());
        }
      },
      child: CallbackShortcuts(
        bindings: _shortcuts(video),
        child: Focus(
          autofocus: true,
          child: ListenableBuilder(
            listenable: Listenable.merge([playback, video.store]),
            builder: (context, _) {
              final item = playback.item;
              if (item == null) {
                return Scaffold(
                  appBar: AppBar(),
                  body: const Center(child: Text('Nothing is playing.')),
                );
              }
              if (_controls &&
                  playback.playing &&
                  _hide == null &&
                  _menus == 0) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _hide == null) _scheduleHide();
                });
              }
              final surface = _surface(context, video, item);
              if (_fullscreen || playback.inPip) {
                return Scaffold(backgroundColor: Colors.black, body: surface);
              }
              return Scaffold(
                body: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      // Wide windows place details beside the picture.
                      if (bounds.maxWidth > bounds.maxHeight * 1.3) {
                        return Row(
                          children: [
                            Expanded(flex: 3, child: surface),
                            SizedBox(
                              width: (bounds.maxWidth * 0.32).clamp(
                                280.0,
                                420.0,
                              ),
                              child: _details(context, video, item),
                            ),
                          ],
                        );
                      }
                      return Column(
                        children: [
                          AspectRatio(aspectRatio: 16 / 9, child: surface),
                          Expanded(child: _details(context, video, item)),
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Map<ShortcutActivator, VoidCallback> _shortcuts(VideoServices video) {
    final playback = video.playback;
    final settings = video.store.settings;
    void act(VoidCallback action) {
      if (_locked) return;
      action();
      _showControls();
    }

    return {
      const SingleActivator(LogicalKeyboardKey.space): () =>
          act(() => unawaited(playback.togglePlay())),
      const SingleActivator(LogicalKeyboardKey.arrowLeft): () => act(
        () => unawaited(playback.seekBy(Duration(seconds: -settings.seekBack))),
      ),
      const SingleActivator(LogicalKeyboardKey.arrowRight): () => act(
        () =>
            unawaited(playback.seekBy(Duration(seconds: settings.seekForward))),
      ),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
          act(() => unawaited(playback.setVolume(playback.volume + 5))),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
          act(() => unawaited(playback.setVolume(playback.volume - 5))),
      const SingleActivator(LogicalKeyboardKey.keyF): () =>
          act(() => unawaited(_toggleFullscreen())),
      const SingleActivator(LogicalKeyboardKey.keyM): () =>
          act(() => unawaited(playback.toggleMute())),
      const SingleActivator(LogicalKeyboardKey.keyN): () =>
          act(() => unawaited(playback.next())),
      const SingleActivator(LogicalKeyboardKey.keyP): () =>
          act(() => unawaited(playback.previous())),
      const SingleActivator(LogicalKeyboardKey.keyS): () => act(
        () => unawaited(
          _menu(
            () =>
                showSubtitleTracks(context, pickSubtitle: widget.pickSubtitle),
          ),
        ),
      ),
      const SingleActivator(LogicalKeyboardKey.period): () =>
          act(() => unawaited(playback.stepFrame())),
      const SingleActivator(LogicalKeyboardKey.comma): () =>
          act(() => unawaited(playback.stepFrame(back: true))),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (_locked) return;
        if (_fullscreen) {
          unawaited(_toggleFullscreen());
        } else {
          unawaited(Navigator.of(context).maybePop());
        }
      },
    };
  }

  SubtitleViewConfiguration _subtitleView(
    SubtitleStyle style,
    bool controls,
  ) => SubtitleViewConfiguration(
    style: TextStyle(
      fontSize: style.size,
      color: Color(style.color),
      backgroundColor: Color(style.background),
      height: 1.3,
      shadows: style.outline
          ? const [
              Shadow(blurRadius: 3, color: Colors.black),
              Shadow(offset: Offset(1, 1), blurRadius: 2, color: Colors.black),
            ]
          : null,
    ),
    // Subtitles move up while controls are visible so they are never
    // hidden beneath them.
    padding: EdgeInsets.fromLTRB(16, 0, 16, style.bottom + (controls ? 96 : 0)),
  );

  Widget _surface(BuildContext context, VideoServices video, VideoItem item) {
    final playback = video.playback;
    final settings = video.store.settings;
    final controller = playback.session?.surface;
    final pip = playback.inPip;
    final controlsShown = _controls && !_locked && !pip;
    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final size = bounds.biggest;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null &&
                  playback.status != PlaybackStatus.failed)
                ClipRect(
                  child: Transform.translate(
                    offset: _pan,
                    child: Transform.scale(
                      scale: _zoom,
                      child: Video(
                        key: ObjectKey(controller),
                        controller: controller,
                        fit: _fit.boxFit,
                        aspectRatio: _aspect,
                        controls: NoVideoControls,
                        wakelock: settings.keepScreenOn,
                        pauseUponEnteringBackgroundMode: false,
                        resumeUponEnteringForegroundMode: false,
                        subtitleViewConfiguration: _subtitleView(
                          settings.subtitleStyle,
                          controlsShown,
                        ),
                      ),
                    ),
                  ),
                ),
              if (playback.loading)
                const Center(
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    semanticsLabel: 'Opening video',
                  ),
                ),
              if (!pip)
                Positioned.fill(
                  child: Semantics(
                    label: 'Video. Tap to show or hide controls.',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _onTap,
                      onDoubleTapDown: (details) =>
                          _tapPosition = details.localPosition,
                      onDoubleTap: !_locked && settings.doubleTapSeek
                          ? () => _onDoubleTap(size, playback, settings)
                          : null,
                      onScaleStart: _locked
                          ? null
                          : (details) => _scaleStart(details, playback),
                      onScaleUpdate: _locked
                          ? null
                          : (details) => _scaleUpdate(details, size, video),
                      onScaleEnd: _locked ? null : (_) => _scaleEnd(playback),
                    ),
                  ),
                ),
              if (!pip && !_locked)
                IgnorePointer(
                  ignoring: !_controls,
                  child: AnimatedOpacity(
                    opacity: _controls ? 1 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    child: _overlay(context, video, item, size),
                  ),
                ),
              if (_locked && _showUnlock)
                Center(
                  child: FilledButton.icon(
                    onPressed: () => setState(() {
                      _locked = false;
                      _showUnlock = false;
                      _showControls();
                    }),
                    icon: const Icon(Icons.lock_open),
                    label: const Text('Unlock controls'),
                  ),
                ),
              if (_feedback case final text?)
                Center(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xB3000000),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Text(
                          text,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (playback.pendingResume case final position? when !pip)
                Center(child: _resumePrompt(context, playback, position)),
              if (playback.message case final message? when !pip)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 56,
                  child: Semantics(
                    liveRegion: true,
                    child: Material(
                      color: const Color(0xE6000000),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          message,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _resumePrompt(
    BuildContext context,
    VideoPlayback playback,
    Duration position,
  ) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Resume from ${videoTime(position)}?'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: playback.startOver,
                child: const Text('Start over'),
              ),
              FilledButton(
                onPressed: playback.resumeSaved,
                child: const Text('Resume'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _overlay(
    BuildContext context,
    VideoServices video,
    VideoItem item,
    Size size,
  ) {
    final playback = video.playback;
    final settings = video.store.settings;
    final compact = size.height < 260;
    const white = Colors.white;
    final iconSize = compact ? 28.0 : 36.0;
    Widget button(
      IconData icon,
      String tooltip,
      VoidCallback? onPressed, {
      double? size,
    }) => IconButton(
      tooltip: tooltip,
      iconSize: size,
      color: white,
      disabledColor: Colors.white38,
      icon: Icon(icon),
      onPressed: onPressed == null
          ? null
          : () {
              onPressed();
              _scheduleHide();
            },
    );
    final ended = playback.ended;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x99000000),
            Color(0x00000000),
            Color(0x00000000),
            Color(0xB3000000),
          ],
          stops: [0, 0.25, 0.6, 1],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                button(
                  Icons.arrow_back,
                  'Back',
                  () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FutureBuilder<bool>(
                  future: _pipSupported,
                  builder: (context, snapshot) => snapshot.data == true
                      ? button(
                          Icons.picture_in_picture_alt,
                          'Picture-in-picture',
                          () => unawaited(_enterPip(playback)),
                        )
                      : const SizedBox.shrink(),
                ),
                button(
                  Icons.more_vert,
                  'More options',
                  () => _menu(() => _tools(context, video, item)),
                ),
              ],
            ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (playback.queue.length > 1)
                  button(
                    Icons.skip_previous_rounded,
                    'Previous',
                    playback.hasPrevious ? playback.previous : null,
                    size: iconSize,
                  ),
                button(
                  seekBackIcon(settings.seekBack),
                  'Back ${settings.seekBack} seconds',
                  () => unawaited(
                    playback.seekBy(Duration(seconds: -settings.seekBack)),
                  ),
                  size: iconSize,
                ),
                const SizedBox(width: 8),
                SizedBox.square(
                  dimension: compact ? 56 : 68,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: EdgeInsets.zero,
                      backgroundColor: portaEmber,
                      foregroundColor: const Color(0xFF241308),
                    ),
                    onPressed: () {
                      unawaited(playback.togglePlay());
                      _scheduleHide();
                    },
                    child: Icon(
                      ended
                          ? Icons.replay_rounded
                          : playback.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: compact ? 32 : 40,
                      semanticLabel: ended
                          ? 'Replay'
                          : playback.playing
                          ? 'Pause'
                          : 'Play',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                button(
                  seekForwardIcon(settings.seekForward),
                  'Forward ${settings.seekForward} seconds',
                  () => unawaited(
                    playback.seekBy(Duration(seconds: settings.seekForward)),
                  ),
                  size: iconSize,
                ),
                if (playback.queue.length > 1)
                  button(
                    Icons.skip_next_rounded,
                    'Next',
                    playback.hasNext ? playback.next : null,
                    size: iconSize,
                  ),
              ],
            ),
            const Spacer(),
            _timeline(playback),
            Row(
              children: [
                button(Icons.lock_outline, 'Lock controls', () {
                  setState(() {
                    _locked = true;
                    _controls = false;
                  });
                  _say('Controls locked. Tap the video to unlock.');
                }),
                button(
                  Icons.subtitles_outlined,
                  'Subtitles',
                  () => _menu(
                    () => showSubtitleTracks(
                      context,
                      pickSubtitle: widget.pickSubtitle,
                    ),
                  ),
                ),
                button(
                  Icons.audiotrack_outlined,
                  'Audio',
                  () => _menu(() => showAudioTracks(context)),
                ),
                TextButton(
                  onPressed: () => _menu(() => showSpeedSheet(context)),
                  child: Text(
                    speedLabel(playback.rate),
                    semanticsLabel:
                        'Playback speed ${speedLabel(playback.rate)}',
                    style: const TextStyle(color: white),
                  ),
                ),
                const Spacer(),
                button(
                  Icons.aspect_ratio,
                  'Picture size',
                  () => _menu(() => _aspectSheet(context)),
                ),
                if (_fullscreen && Platform.isAndroid)
                  button(
                    _orientationLocked
                        ? Icons.screen_lock_rotation
                        : Icons.screen_rotation,
                    _orientationLocked ? 'Unlock rotation' : 'Lock rotation',
                    () => unawaited(_toggleOrientationLock()),
                  ),
                button(
                  _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                  _fullscreen ? 'Exit fullscreen' : 'Fullscreen',
                  () => unawaited(_toggleFullscreen()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _enterPip(VideoPlayback playback) async {
    if (!await playback.enterPip() && mounted) {
      showVideoMessage(
        context,
        'Picture-in-picture is unavailable on this device.',
      );
    }
  }

  Widget _timeline(VideoPlayback playback) {
    final state = playback.state;
    final total = state.duration.inMilliseconds.toDouble();
    final seekable = playback.status == PlaybackStatus.ready && total > 0;
    final value = (_scrub ?? state.position.inMilliseconds.toDouble()).clamp(
      0.0,
      total > 0 ? total : 0.0,
    );
    final elapsed = Duration(milliseconds: value.round());
    const white = Colors.white;
    double? fraction(Duration? at) => at == null || total <= 0
        ? null
        : (at.inMilliseconds / total).clamp(0.0, 1.0);
    final markers = <(double, Color)>[
      for (final chapter in playback.chapters)
        if (fraction(chapter.start) case final f? when f > 0)
          (f, Colors.white70),
      if (fraction(playback.loopA) case final f?) (f, portaEmber),
      if (fraction(playback.loopB) case final f?) (f, portaEmber),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Text(videoTime(elapsed), style: const TextStyle(color: white)),
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) => Stack(
                alignment: Alignment.center,
                children: [
                  // Markers sit on the slider track, which is inset by the
                  // slider's overlay radius on each side.
                  for (final (f, color) in markers)
                    Positioned(
                      left: 24 + f * (bounds.maxWidth - 48) - 1,
                      child: IgnorePointer(
                        child: Container(width: 2, height: 10, color: color),
                      ),
                    ),
                  Semantics(
                    label: 'Playback position',
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: portaEmber,
                        thumbColor: portaEmber,
                        inactiveTrackColor: Colors.white30,
                        secondaryActiveTrackColor: Colors.white54,
                      ),
                      child: Slider(
                        value: value,
                        max: total > 0 ? total : 1,
                        secondaryTrackValue: total > 0
                            ? state.buffer.inMilliseconds.toDouble().clamp(
                                0.0,
                                total,
                              )
                            : null,
                        onChangeStart: seekable ? (_) => _hide?.cancel() : null,
                        onChanged: seekable
                            ? (next) => setState(() => _scrub = next)
                            : null,
                        // One seek when the drag ends, not one per movement.
                        onChangeEnd: seekable
                            ? (next) {
                                setState(() => _scrub = null);
                                unawaited(
                                  playback.seek(
                                    Duration(milliseconds: next.round()),
                                  ),
                                );
                                _scheduleHide();
                              }
                            : null,
                        semanticFormatterCallback: (next) =>
                            videoTime(Duration(milliseconds: next.round())),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: () => setState(() => _remaining = !_remaining),
            child: Text(
              total <= 0
                  ? '—'
                  : _remaining
                  ? '−${videoTime(state.duration - elapsed)}'
                  : videoTime(state.duration),
              style: const TextStyle(color: white),
              semanticsLabel: _remaining
                  ? 'Remaining time. Tap to show duration.'
                  : 'Duration. Tap to show remaining time.',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _aspectSheet(BuildContext context) => showVideoSheet<void>(
    context,
    title: 'Picture size',
    children: (sheet) => [
      for (final fit in VideoFit.values)
        ListTile(
          leading: Icon(
            fit == _fit
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
          ),
          title: Text(fit.label),
          subtitle: fit == VideoFit.stretch
              ? const Text('Distorts the picture to fill the space.')
              : fit == VideoFit.crop
              ? const Text('Fills the space and cuts off the edges.')
              : null,
          onTap: () {
            setState(() => _fit = fit);
            Navigator.pop(sheet);
          },
        ),
      const Divider(),
      for (final MapEntry(key: label, value: ratio) in aspectOverrides.entries)
        ListTile(
          leading: Icon(
            ratio == _aspect
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
          ),
          title: Text(
            label == 'Original' ? 'Original aspect ratio' : 'Force $label',
          ),
          onTap: () {
            setState(() => _aspect = ratio);
            Navigator.pop(sheet);
          },
        ),
      if (_zoom != 1 || _pan != Offset.zero)
        ListTile(
          leading: const Icon(Icons.zoom_out_map),
          title: Text('Reset zoom (${(_zoom * 100).round()}%)'),
          onTap: () {
            setState(() {
              _zoom = 1;
              _pan = Offset.zero;
            });
            Navigator.pop(sheet);
          },
        ),
    ],
  );

  Future<void> _tools(
    BuildContext context,
    VideoServices video,
    VideoItem item,
  ) {
    final playback = video.playback;
    void open(BuildContext sheet, Future<void> Function() action) {
      Navigator.pop(sheet);
      unawaited(_menu(action));
    }

    return showVideoSheet<void>(
      context,
      title: 'Player options',
      listenable: playback,
      children: (sheet) => [
        if (playback.chapters.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.list_alt),
            title: const Text('Chapters'),
            subtitle: Text(playback.currentChapter?.title ?? ''),
            onTap: () => open(sheet, () => showChapters(context)),
          ),
        ListTile(
          leading: const Icon(Icons.bookmark_border),
          title: const Text('Bookmarks'),
          onTap: () => open(sheet, () => showBookmarks(context, item)),
        ),
        ListTile(
          leading: const Icon(Icons.repeat_on_outlined),
          title: const Text('A–B repeat'),
          subtitle: playback.loopA != null && playback.loopB != null
              ? Text(
                  '${videoTime(playback.loopA)} to ${videoTime(playback.loopB)}',
                )
              : null,
          onTap: () => open(sheet, () => showLoopSheet(context)),
        ),
        ListTile(
          leading: Icon(
            playback.sleepTimerActive ? Icons.bedtime : Icons.bedtime_outlined,
          ),
          title: const Text('Sleep timer'),
          subtitle: playback.sleepAfterVideo
              ? const Text('At the end of this video')
              : playback.sleepAt == null
              ? null
              : Text(
                  'Pauses at ${TimeOfDay.fromDateTime(playback.sleepAt!).format(sheet)}',
                ),
          onTap: () => open(sheet, () => showSleepSheet(context)),
        ),
        ListTile(
          leading: const Icon(Icons.tune),
          title: const Text('Picture adjustments'),
          onTap: () => open(sheet, () => showAdjustments(context)),
        ),
        ListTile(
          leading: const Icon(Icons.skip_next_outlined),
          title: const Text('Frame by frame'),
          subtitle: const Text('Pauses and shows one decoded frame at a time.'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Previous frame',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => playback.stepFrame(back: true),
              ),
              IconButton(
                tooltip: 'Next frame',
                icon: const Icon(Icons.chevron_right),
                onPressed: playback.stepFrame,
              ),
            ],
          ),
        ),
        if (!Platform.isAndroid && !Platform.isIOS)
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Save current frame'),
            subtitle: const Text(
              'The decoded picture only, without subtitles or controls.',
            ),
            onTap: () => open(sheet, () => saveCurrentFrame(context)),
          ),
        ListTile(
          leading: const Icon(Icons.queue_play_next),
          title: const Text('Queue'),
          subtitle: Text(
            '${playback.queue.index + 1} of ${playback.queue.length}',
          ),
          onTap: () => open(sheet, () => showVideoQueue(context)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.playlist_play),
          title: const Text('Play the next video automatically'),
          value: playback.continuous,
          onChanged: playback.setContinuous,
        ),
        ListTile(
          leading: Icon(switch (playback.queue.repeat) {
            QueueRepeat.off => Icons.repeat,
            QueueRepeat.all => Icons.repeat_on,
            QueueRepeat.one => Icons.repeat_one_on,
          }),
          title: Text(playback.queue.repeat.label),
          subtitle: const Text('Tap to change'),
          onTap: playback.cycleRepeat,
        ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('Video information'),
          onTap: () => open(sheet, () => showVideoInfo(context, item)),
        ),
        ListTile(
          leading: const Icon(Icons.monitor_heart_outlined),
          title: const Text('Playback diagnostics'),
          onTap: () => open(sheet, () => showDiagnostics(context)),
        ),
      ],
    );
  }

  Widget _details(BuildContext context, VideoServices video, VideoItem item) {
    final playback = video.playback;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final resolved = video.loadedLibrary?.resolve(item) ?? item;
    final favorite = isVideoFavorite(video, item);
    final facts = [
      ?resolutionName(playback.state.width, playback.state.height),
      ?resolved.format,
      resolved.details.sizeLabel,
    ].join(' · ');
    final upcoming = playback.queue.entries;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Semantics(
          header: true,
          child: Text(
            resolved.title,
            style: theme.textTheme.titleLarge,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(height: 4),
        Text(facts, style: TextStyle(color: colors.onSurfaceVariant)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (isLibraryVideo(item))
              ActionChip(
                avatar: Icon(
                  favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: 18,
                ),
                label: Text(favorite ? 'Favorite' : 'Add to Favorites'),
                onPressed: () =>
                    setVideoFavorite(context, [item], favorite: !favorite),
              ),
            if (isLibraryVideo(item))
              ActionChip(
                avatar: const Icon(Icons.playlist_add, size: 18),
                label: const Text('Playlist'),
                onPressed: () => addVideosToPlaylist(context, [item]),
              ),
            ActionChip(
              avatar: const Icon(Icons.bookmark_border, size: 18),
              label: const Text('Bookmarks'),
              onPressed: () => _menu(() => showBookmarks(context, item)),
            ),
            ActionChip(
              avatar: const Icon(Icons.info_outline, size: 18),
              label: const Text('Information'),
              onPressed: () => _menu(() => showVideoInfo(context, item)),
            ),
            ActionChip(
              avatar: const Icon(Icons.tune, size: 18),
              label: const Text('More'),
              onPressed: () => _menu(() => _tools(context, video, item)),
            ),
          ],
        ),
        if (upcoming.length > 1) ...[
          const SizedBox(height: 20),
          Text('Queue', style: theme.textTheme.titleMedium),
          for (final (index, entry) in upcoming.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              selected: index == playback.queue.index,
              leading: VideoThumbnail(
                item: entry.track,
                width: 96,
                showDuration: false,
              ),
              title: Text(
                (video.loadedLibrary?.resolve(entry.track) ?? entry.track)
                    .title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (index == playback.queue.index) 'Playing',
                  if (playback.unavailable(entry.id)) 'Unavailable',
                  videoTime(entry.track.duration),
                ].where((part) => part.isNotEmpty).join(' · '),
              ),
              onTap: () => playback.jumpTo(index),
            ),
        ],
      ],
    );
  }
}

/// The playing queue, with reordering, removal and saving as a playlist.
Future<void> showVideoQueue(BuildContext context) {
  final video = VideoScope.of(context);
  final playback = video.playback;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(sheet).height * 0.75,
        child: ListenableBuilder(
          listenable: playback,
          builder: (sheet, _) {
            final entries = playback.queue.entries;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Queue · ${plural(entries.length, 'video')}',
                          style: Theme.of(sheet).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: playback.queue.shuffled
                            ? 'Restore original order'
                            : 'Shuffle queue',
                        isSelected: playback.queue.shuffled,
                        icon: const Icon(Icons.shuffle),
                        selectedIcon: const Icon(Icons.shuffle_on_outlined),
                        onPressed: () =>
                            playback.setShuffle(!playback.queue.shuffled),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Queue options',
                        onSelected: (value) async {
                          if (value == 'upcoming') {
                            playback.clearUpcoming();
                            return;
                          }
                          final name = await askVideoText(
                            sheet,
                            title: 'Save queue as playlist',
                            label: 'Playlist name',
                            action: 'Save',
                          );
                          if (name == null || !sheet.mounted) return;
                          await runVideoAction(
                            sheet,
                            () => video.store.createPlaylist(
                              name,
                              files: [
                                for (final entry in entries)
                                  if (isLibraryVideo(entry.track))
                                    entry.track.libraryFile,
                              ],
                            ),
                            success: 'Playlist saved.',
                          );
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'save',
                            child: Text('Save as playlist'),
                          ),
                          PopupMenuItem(
                            value: 'upcoming',
                            child: Text('Clear upcoming videos'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: entries.length,
                    onReorderItem: playback.move,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final current = index == playback.queue.index;
                      return ListTile(
                        key: ValueKey(entry.id),
                        selected: current,
                        leading: VideoThumbnail(
                          item: entry.track,
                          width: 88,
                          showDuration: false,
                        ),
                        title: Text(
                          (video.loadedLibrary?.resolve(entry.track) ??
                                  entry.track)
                              .title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            if (current) 'Playing',
                            if (playback.unavailable(entry.id)) 'Unavailable',
                          ].join(' · '),
                        ),
                        onTap: () => playback.jumpTo(index),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Remove from queue',
                              icon: const Icon(Icons.close),
                              onPressed: () => playback.removeAt(index),
                            ),
                            ReorderableDragStartListener(
                              index: index,
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: Icon(
                                  Icons.drag_handle,
                                  semanticLabel: 'Reorder',
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// The skip-back icon for [seconds], showing the number where Material has
/// one (5, 10 or 30) and a plain arrow otherwise.
@visibleForTesting
IconData seekBackIcon(int seconds) => switch (seconds) {
  5 => Icons.replay_5,
  10 => Icons.replay_10,
  30 => Icons.replay_30,
  _ => Icons.replay,
};

/// The skip-forward icon for [seconds]; see [seekBackIcon].
@visibleForTesting
IconData seekForwardIcon(int seconds) => switch (seconds) {
  5 => Icons.forward_5,
  10 => Icons.forward_10,
  30 => Icons.forward_30,
  _ => Icons.fast_forward_rounded,
};
