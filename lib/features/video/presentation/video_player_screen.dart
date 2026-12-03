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
import 'video_player_chrome.dart';
import 'video_sheets.dart';

/// Opens the player for the current video session. Never starts a new one.
Future<void> openVideoPlayer(BuildContext context) => Navigator.of(context)
    .push<void>(MaterialPageRoute(builder: (_) => const VideoPlayerScreen()));

/// The full player. The picture fills the screen in every orientation with
/// the controls over it; menus slide in as panels over the picture.
/// Fullscreen and picture-in-picture draw the same session texture, so
/// switching between them never restarts playback. Leaving the player keeps
/// the video playing in PORTA's floating mini player until the viewer pauses
/// or closes it.
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({super.key, this.pickSubtitle = pickSystemFile});

  final Future<SelectedFile?> Function() pickSubtitle;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

enum _Drag { seek, brightness, volume, pan }

enum _Panel { speed, picture, queue, more }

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
  bool _pipAvailable = false;
  bool _pictureLoaded = false;

  // Panels and quick actions.
  _Panel? _panel;
  bool _quickExpanded = false;
  bool _night = false;
  bool _mirror = false;
  double? _brightnessNow;
  (int, int)? _volumeNow;

  // Gestures.
  _Drag? _drag;
  Offset _dragStart = Offset.zero;
  double _zoomStart = 1;
  Offset _panStart = Offset.zero;
  Duration _seekBase = Duration.zero;
  Duration? _seekTarget;
  bool _seekShown = false;
  double _valueBase = 0;
  bool _valueReady = false;
  int _volumeSteps = 0;
  int? _lastVolume;
  bool _brightnessChanged = false;
  ({_Drag kind, double level, String label})? _hud;
  bool _hudShown = false;
  Timer? _hudTimer;
  bool _boosting = false;
  double _boostFrom = 1;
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
    if (_pipSupported == null) {
      _pipSupported = _video!.platform.pipSupported();
      unawaited(
        _pipSupported!.then((supported) {
          if (mounted && supported) setState(() => _pipAvailable = true);
        }),
      );
    }
    if (!_pictureLoaded) {
      _pictureLoaded = true;
      final settings = _video!.store.settings;
      if (settings.rememberPicture) {
        _fit = VideoFit.values.asNameMap()[settings.pictureFit] ?? VideoFit.fit;
        _aspect = settings.pictureAspect;
      }
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _unlockTimer?.cancel();
    _feedbackTimer?.cancel();
    _hudTimer?.cancel();
    if (_boosting) {
      unawaited(_video?.playback.setRate(_boostFrom, remember: false));
    }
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
  /// or panel is open, the viewer is seeking, or playback is paused.
  void _scheduleHide() {
    _hide?.cancel();
    _hide = null;
    final video = VideoScope.of(context);
    final timeout = video.store.settings.controlsTimeout;
    if (timeout <= 0 ||
        !video.playback.playing ||
        _menus > 0 ||
        _panel != null ||
        _scrub != null) {
      return;
    }
    _hide = Timer(Duration(seconds: timeout), () {
      if (mounted &&
          _menus == 0 &&
          _panel == null &&
          _scrub == null &&
          video.playback.playing) {
        setState(() {
          _controls = false;
          _quickExpanded = false;
        });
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

  void _openPanel(_Panel panel) {
    _hide?.cancel();
    setState(() => _panel = panel);
    if (panel == _Panel.more) unawaited(_readLevels());
  }

  void _closePanel() {
    if (_panel == null) return;
    setState(() => _panel = null);
    _showControls();
  }

  /// Closes the panel, then opens a sheet once the panel has slid away.
  void _fromPanel(Future<void> Function() open) {
    _closePanel();
    unawaited(_menu(open));
  }

  Future<void> _readLevels() async {
    final platform = VideoScope.of(context).platform;
    final brightness = await platform.brightness();
    final volume = await platform.mediaVolume();
    if (!mounted) return;
    setState(() {
      _brightnessNow = brightness;
      _volumeNow = volume;
    });
  }

  void _say(String text) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = text);
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _feedback = null);
    });
    _announce(text);
  }

  void _announce(String text) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      text,
      TextDirection.ltr,
    ),
  );

  // Fullscreen, orientation and picture -----------------------------------------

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

  void _setPicture(VideoServices video, {VideoFit? fit, double? aspect}) {
    setState(() {
      _fit = fit ?? _fit;
      _aspect = aspect;
    });
    final settings = video.store.settings;
    if (settings.rememberPicture) {
      unawaited(
        video.store.updateSettings({
          'pictureFit': _fit.name,
          'pictureAspect': _aspect,
        }),
      );
    }
  }

  void _toggleNight() {
    setState(() => _night = !_night);
    _say(_night ? 'Night mode on' : 'Night mode off');
  }

  void _toggleMirror() {
    setState(() => _mirror = !_mirror);
    _say(_mirror ? 'Mirrored' : 'Mirror off');
  }

  void _toggleBackground(VideoServices video) {
    final on = !video.store.settings.backgroundPlay;
    unawaited(video.store.updateSettings({'backgroundPlay': on}));
    _say(on ? 'Background play on' : 'Background play off');
  }

  void _toggleMute(VideoPlayback playback) {
    final muting = !playback.muted;
    unawaited(playback.toggleMute());
    _say(muting ? 'Muted' : 'Sound on');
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
      setState(() {
        _controls = false;
        _quickExpanded = false;
      });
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

  /// Holding the picture plays faster until the finger lifts.
  void _startBoost(VideoPlayback playback, VideoSettings settings) {
    if (_boosting || !playback.playing) return;
    _boostFrom = playback.rate;
    _boosting = true;
    unawaited(playback.setRate(settings.longPressSpeed, remember: false));
    if (settings.longPressVibrate) unawaited(HapticFeedback.mediumImpact());
    setState(() {});
    _announce('Playing at ${speedLabel(settings.longPressSpeed)}');
  }

  void _endBoost(VideoPlayback playback) {
    if (!_boosting) return;
    _boosting = false;
    unawaited(playback.setRate(_boostFrom, remember: false));
    setState(() {});
  }

  void _scaleStart(ScaleStartDetails details, VideoPlayback playback) {
    _drag = null;
    _dragStart = details.localFocalPoint;
    _zoomStart = _zoom;
    _panStart = _pan;
    _seekBase = playback.state.position;
  }

  void _showHud(_Drag kind, double level, String label) {
    _hudTimer?.cancel();
    setState(() {
      _hud = (kind: kind, level: level, label: label);
      _hudShown = true;
    });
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
        // Sideways: right moves forward, left moves back.
        if (!settings.swipeSeek || playback.state.duration <= Duration.zero) {
          return;
        }
        _drag = _Drag.seek;
        _hide?.cancel();
      } else if (_dragStart.dx < size.width / 2) {
        // Left half, up and down: volume.
        if (!settings.volumeGesture) return;
        _drag = _Drag.volume;
        _valueReady = false;
        if (playback.muted) unawaited(playback.toggleMute());
        final system = await video.platform.mediaVolume();
        _volumeSteps = system?.$2 ?? 0;
        _lastVolume = system?.$1;
        _valueBase = system?.$1.toDouble() ?? playback.volume;
        _valueReady = true;
      } else {
        // Right half, up and down: brightness.
        if (!settings.brightnessGesture || !video.platform.android) return;
        _drag = _Drag.brightness;
        _valueReady = false;
        _valueBase = await video.platform.brightness() ?? 0.5;
        _valueReady = true;
      }
    }
    // The finger may have lifted while the current level was being read.
    final drag = _drag;
    if (!mounted || drag == null) return;
    // A finger travelling three quarters of the height covers the full range.
    final travel = -delta.dy / (size.height * 0.75);
    switch (drag) {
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
        setState(() {
          _seekTarget = target;
          _seekShown = true;
        });
      case _Drag.brightness:
        if (!_valueReady) return;
        final value = (_valueBase + travel).clamp(0.01, 1.0);
        _brightnessChanged = true;
        _brightnessNow = value;
        unawaited(video.platform.setBrightness(value));
        _showHud(
          _Drag.brightness,
          value,
          'Brightness : ${(value * 100).round()}%',
        );
      case _Drag.volume:
        if (!_valueReady) return;
        if (_volumeSteps > 0) {
          final value = (_valueBase + travel * _volumeSteps).round().clamp(
            0,
            _volumeSteps,
          );
          if (value != _lastVolume) {
            _lastVolume = value;
            _volumeNow = (value, _volumeSteps);
            unawaited(video.platform.setMediaVolume(value));
          }
          _showHud(_Drag.volume, value / _volumeSteps, 'Volume : $value');
        } else {
          final value = (_valueBase + travel * 100).clamp(0.0, 100.0);
          unawaited(playback.setVolume(value));
          _showHud(_Drag.volume, value / 100, 'Volume : ${value.round()}');
        }
    }
  }

  void _scaleEnd(VideoPlayback playback) {
    final drag = _drag;
    _drag = null;
    if (drag == _Drag.seek) {
      final target = _seekTarget;
      if (target != null) {
        unawaited(playback.seek(target));
        _announce('Moved to ${videoTime(target)}');
      }
      setState(() => _seekShown = false);
      _scheduleHide();
    } else if (drag == _Drag.volume || drag == _Drag.brightness) {
      if (_hud case final hud?) _announce(hud.label);
      _hudTimer?.cancel();
      _hudTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _hudShown = false);
      });
    }
  }

  // Build ----------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final playback = video.playback;
    return PopScope(
      canPop: !_fullscreen && !_locked && _panel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_locked) {
          setState(() => _showUnlock = true);
        } else if (_panel != null) {
          _closePanel();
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
                  _menus == 0 &&
                  _panel == null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _hide == null) _scheduleHide();
                });
              }
              // The picture fills the screen in every orientation, with the
              // controls drawn over it.
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle.light,
                child: Scaffold(
                  backgroundColor: Colors.black,
                  body: Theme(
                    data: videoOverlayTheme,
                    child: _surface(context, video, item),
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
        if (_panel != null) {
          _closePanel();
        } else if (_fullscreen) {
          unawaited(_toggleFullscreen());
        } else {
          unawaited(Navigator.of(context).maybePop());
        }
      },
    };
  }

  SubtitleViewConfiguration _subtitleView(SubtitleStyle style, bool controls) =>
      SubtitleViewConfiguration(
        style: TextStyle(
          fontSize: style.size,
          color: Color(style.color),
          backgroundColor: Color(style.background),
          height: 1.3,
          shadows: style.outline
              ? const [
                  Shadow(blurRadius: 3, color: Colors.black),
                  Shadow(
                    offset: Offset(1, 1),
                    blurRadius: 2,
                    color: Colors.black,
                  ),
                ]
              : null,
        ),
        // Subtitles move up while controls are visible so they are never
        // hidden beneath them.
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          style.bottom + (controls ? 128 : 0),
        ),
      );

  Widget _surface(BuildContext context, VideoServices video, VideoItem item) {
    final playback = video.playback;
    final settings = video.store.settings;
    final controller = playback.session?.surface;
    final pip = playback.inPip;
    final controlsShown = _controls && !_locked && !pip && _panel == null;
    final motion = overlayMotion(context);
    final insets = MediaQuery.paddingOf(context);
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
                      // Mirror turns the picture over smoothly.
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: _mirror ? -1 : 1),
                        duration: motion,
                        curve: Curves.easeInOutCubic,
                        builder: (context, x, child) =>
                            Transform.scale(scaleX: x, child: child),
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
                ),
              // Night mode dims the picture, not the controls.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _night ? 1 : 0,
                  duration: motion,
                  child: const ColoredBox(color: Color(0x80000000)),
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
                      onLongPressStart: !_locked && settings.longPressSpeedUp
                          ? (_) => _startBoost(playback, settings)
                          : null,
                      onLongPressEnd: !_locked && settings.longPressSpeedUp
                          ? (_) => _endBoost(playback)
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
                  ignoring: !controlsShown,
                  child: AnimatedOpacity(
                    opacity: controlsShown ? 1 : 0,
                    duration: overlayMotion(context, 220),
                    child: _overlay(context, video, item, size),
                  ),
                ),
              // Swipe feedback: level bars at the edges and the value in the
              // middle; seeking shows the target time and the change.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _hudShown ? 1 : 0,
                  duration: overlayMotion(context, 180),
                  child: _levelHud(insets),
                ),
              ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _seekShown ? 1 : 0,
                  duration: overlayMotion(context, 160),
                  child: Align(
                    alignment: const Alignment(0, -0.4),
                    child: _seekPreview(playback),
                  ),
                ),
              ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _boosting ? 1 : 0,
                  duration: overlayMotion(context, 180),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: insets.top + 64),
                      child: HudPill(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              speedLabel(settings.longPressSpeed),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.fast_forward_rounded,
                              color: portaEmber,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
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
                    child: HudPill(
                      child: Text(text, style: const TextStyle(fontSize: 18)),
                    ),
                  ),
                ),
              if (playback.pendingResume case final position? when !pip)
                Center(child: _resumePrompt(context, playback, position)),
              if (playback.message case final message? when !pip)
                Positioned(
                  left: 12,
                  right: 12,
                  top: insets.top + 56,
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
              if (!pip) _panelLayer(context, video, item, size),
            ],
          );
        },
      ),
    );
  }

  Widget _levelHud(EdgeInsets insets) {
    final hud = _hud;
    if (hud == null) return const SizedBox.shrink();
    final volume = hud.kind == _Drag.volume;
    final icon = volume
        ? hud.level <= 0
              ? Icons.volume_off_rounded
              : hud.level < 0.5
              ? Icons.volume_down_rounded
              : Icons.volume_up_rounded
        : hud.level < 0.35
        ? Icons.brightness_low_rounded
        : Icons.brightness_high_rounded;
    return Stack(
      children: [
        Align(
          // Volume on the left, brightness on the right: where the finger is.
          alignment: volume ? Alignment.centerLeft : Alignment.centerRight,
          child: Padding(
            padding: EdgeInsets.only(
              left: insets.left + 20,
              right: insets.right + 20,
            ),
            child: LevelBar(icon: icon, level: hud.level),
          ),
        ),
        Align(
          alignment: const Alignment(0, -0.4),
          child: HudPill(
            child: Text(
              hud.label,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _seekPreview(VideoPlayback playback) {
    final target = _seekTarget ?? Duration.zero;
    final moved = target - _seekBase;
    final total = playback.state.duration.inMilliseconds;
    return HudPill(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: videoTime(target),
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                TextSpan(
                  text:
                      '  [${moved.isNegative ? '−' : '+'}${videoTime(moved.abs())}]',
                  style: const TextStyle(
                    fontSize: 17,
                    color: portaEmber,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: 180,
            child: LinearProgressIndicator(
              value: total > 0 ? target.inMilliseconds / total : 0,
              minHeight: 3,
              borderRadius: BorderRadius.circular(2),
              color: portaEmber,
              backgroundColor: Colors.white24,
            ),
          ),
        ],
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

  Widget _overlay(
    BuildContext context,
    VideoServices video,
    VideoItem item,
    Size size,
  ) {
    final playback = video.playback;
    final settings = video.store.settings;
    final wide = size.width >= 520;
    final desktop = !Platform.isAndroid && !Platform.isIOS;
    const white = Colors.white;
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
    // The shade never takes touches, so taps and swipes between the controls
    // reach the picture.
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xA6000000),
                  Color(0x00000000),
                  Color(0x00000000),
                  Color(0xBF000000),
                ],
                stops: [0, 0.26, 0.62, 1],
              ),
            ),
          ),
        ),
        SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  button(
                    Icons.closed_caption_outlined,
                    'Subtitles',
                    () => _menu(
                      () => showSubtitleTracks(
                        context,
                        pickSubtitle: widget.pickSubtitle,
                      ),
                    ),
                  ),
                  button(
                    Icons.playlist_play_rounded,
                    'Queue',
                    () => _openPanel(_Panel.queue),
                  ),
                  button(
                    Icons.more_vert,
                    'More options',
                    () => _openPanel(_Panel.more),
                  ),
                ],
              ),
              _quickActions(context, video),
              Expanded(
                child: desktop
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: IconButton(
                            tooltip: 'Save current frame',
                            style: IconButton.styleFrom(
                              backgroundColor: const Color(0x59000000),
                              foregroundColor: white,
                            ),
                            icon: const Icon(Icons.photo_camera_outlined),
                            onPressed: () =>
                                _menu(() => saveCurrentFrame(context)),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              _timeline(playback),
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: button(Icons.lock_outline, 'Lock controls', () {
                        setState(() {
                          _locked = true;
                          _controls = false;
                          _quickExpanded = false;
                        });
                        _say('Controls locked. Tap the video to unlock.');
                      }),
                    ),
                  ),
                  if (playback.queue.length > 1)
                    button(
                      Icons.skip_previous_rounded,
                      'Previous',
                      playback.hasPrevious ? playback.previous : null,
                      size: 32,
                    ),
                  if (wide)
                    button(
                      seekBackIcon(settings.seekBack),
                      'Back ${settings.seekBack} seconds',
                      () => unawaited(
                        playback.seekBy(Duration(seconds: -settings.seekBack)),
                      ),
                      size: 30,
                    ),
                  const SizedBox(width: 6),
                  SizedBox.square(
                    dimension: 58,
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
                      child: AnimatedSwitcher(
                        duration: overlayMotion(context, 180),
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(
                              scale: animation,
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            ),
                        child: Icon(
                          ended
                              ? Icons.replay_rounded
                              : playback.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          key: ValueKey((ended, playback.playing)),
                          size: 34,
                          semanticLabel: ended
                              ? 'Replay'
                              : playback.playing
                              ? 'Pause'
                              : 'Play',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (wide)
                    button(
                      seekForwardIcon(settings.seekForward),
                      'Forward ${settings.seekForward} seconds',
                      () => unawaited(
                        playback.seekBy(
                          Duration(seconds: settings.seekForward),
                        ),
                      ),
                      size: 30,
                    ),
                  if (playback.queue.length > 1)
                    button(
                      Icons.skip_next_rounded,
                      'Next',
                      playback.hasNext ? playback.next : null,
                      size: 32,
                    ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        button(
                          Icons.aspect_ratio_rounded,
                          'Picture size',
                          () => _openPanel(_Panel.picture),
                        ),
                        button(
                          _fullscreen
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          _fullscreen ? 'Exit fullscreen' : 'Fullscreen',
                          () => unawaited(_toggleFullscreen()),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The row under the title: a few one-tap actions, and an arrow that opens
  /// a longer, labelled toolbar.
  Widget _quickActions(BuildContext context, VideoServices video) {
    final playback = video.playback;
    final settings = video.store.settings;
    final motion = overlayMotion(context);
    final rotation = Platform.isAndroid;
    const dim = Color(0x59000000);
    final glow = portaEmber.withValues(alpha: 0.26);
    void act(VoidCallback action) {
      action();
      _scheduleHide();
    }

    Widget chip(
      IconData icon,
      String tooltip,
      VoidCallback onPressed, {
      bool selected = false,
    }) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: IconButton(
        tooltip: tooltip,
        iconSize: 20,
        style: IconButton.styleFrom(
          backgroundColor: selected ? glow : dim,
          foregroundColor: selected ? portaEmber : Colors.white,
          minimumSize: const Size(40, 40),
        ),
        icon: Icon(icon),
        onPressed: () => act(onPressed),
      ),
    );

    Widget labelled(
      IconData icon,
      String label,
      VoidCallback onPressed, {
      bool? selected,
    }) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Semantics(
        toggled: selected,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            backgroundColor: selected == true ? glow : dim,
            foregroundColor: selected == true ? portaEmber : Colors.white,
            shape: const StadiumBorder(),
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
          ),
          onPressed: () => act(onPressed),
          icon: Icon(icon, size: 18),
          label: Text(label),
        ),
      ),
    );

    final speed = Padding(
      padding: const EdgeInsets.only(right: 4),
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: playback.rate == 1 ? dim : glow,
          foregroundColor: playback.rate == 1 ? Colors.white : portaEmber,
          shape: const StadiumBorder(),
          minimumSize: const Size(52, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: () => _openPanel(_Panel.speed),
        child: Text(
          speedLabel(playback.rate),
          semanticsLabel: 'Playback speed ${speedLabel(playback.rate)}',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );

    final compact = Row(
      key: const ValueKey('compact'),
      children: [
        if (rotation)
          chip(
            _orientationLocked
                ? Icons.screen_lock_rotation_rounded
                : Icons.screen_rotation_rounded,
            _orientationLocked ? 'Unlock rotation' : 'Lock rotation',
            () => unawaited(_toggleOrientationLock()),
            selected: _orientationLocked,
          ),
        chip(
          playback.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          playback.muted ? 'Unmute' : 'Mute',
          () => _toggleMute(playback),
          selected: playback.muted,
        ),
        chip(
          Icons.headphones_rounded,
          settings.backgroundPlay
              ? 'Background play on'
              : 'Background play off',
          () => _toggleBackground(video),
          selected: settings.backgroundPlay,
        ),
        speed,
        chip(
          Icons.chevron_right_rounded,
          'More quick actions',
          () => setState(() => _quickExpanded = true),
        ),
      ],
    );

    final expanded = SingleChildScrollView(
      key: const ValueKey('expanded'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          chip(
            Icons.chevron_left_rounded,
            'Fewer quick actions',
            () => setState(() => _quickExpanded = false),
          ),
          labelled(
            Icons.nightlight_round,
            'Night mode',
            _toggleNight,
            selected: _night,
          ),
          labelled(
            Icons.repeat_rounded,
            'A–B repeat',
            () => unawaited(_menu(() => showLoopSheet(context))),
            selected: playback.loopA != null && playback.loopB != null,
          ),
          if (_pipAvailable)
            labelled(
              Icons.picture_in_picture_alt_rounded,
              'Pop-up play',
              () => unawaited(_enterPip(playback)),
            ),
          labelled(
            Icons.flip_rounded,
            'Mirror',
            _toggleMirror,
            selected: _mirror,
          ),
          if (rotation)
            labelled(
              Icons.screen_rotation_rounded,
              'Auto rotate',
              () => unawaited(_toggleOrientationLock()),
              selected: !_orientationLocked,
            ),
          labelled(
            playback.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            'Mute',
            () => _toggleMute(playback),
            selected: playback.muted,
          ),
          labelled(
            Icons.headphones_rounded,
            'Background play',
            () => _toggleBackground(video),
            selected: settings.backgroundPlay,
          ),
          labelled(
            Icons.speed_rounded,
            'Speed',
            () => _openPanel(_Panel.speed),
          ),
          labelled(
            playback.sleepTimerActive
                ? Icons.bedtime_rounded
                : Icons.bedtime_outlined,
            'Sleep timer',
            () => unawaited(_menu(() => showSleepSheet(context))),
            selected: playback.sleepTimerActive,
          ),
        ],
      ),
    );

    return SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: AnimatedSwitcher(
          duration: motion,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(-0.06, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.centerLeft,
            children: [...previous, ?current],
          ),
          child: _quickExpanded ? expanded : compact,
        ),
      ),
    );
  }

  Future<void> _enterPip(VideoPlayback playback) async {
    setState(() {
      _panel = null;
      _quickExpanded = false;
    });
    if (!await playback.enterPip() && mounted) {
      showVideoMessage(
        context,
        'Picture-in-picture is unavailable on this device.',
      );
    }
  }

  // Panels -------------------------------------------------------------------------

  /// Panels slide in from the right in landscape and up from the bottom in
  /// portrait, over a dimmed picture; tapping the picture closes them.
  Widget _panelLayer(
    BuildContext context,
    VideoServices video,
    VideoItem item,
    Size size,
  ) {
    final landscape = size.width > size.height;
    final open = _panel;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          ignoring: open == null,
          child: AnimatedOpacity(
            opacity: open == null ? 0 : 1,
            duration: overlayMotion(context),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closePanel,
              child: const ColoredBox(color: Color(0x66000000)),
            ),
          ),
        ),
        Align(
          alignment: landscape ? Alignment.centerRight : Alignment.bottomCenter,
          child: AnimatedSwitcher(
            duration: overlayMotion(context, 300),
            reverseDuration: overlayMotion(context, 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween(
                begin: landscape ? const Offset(1, 0) : const Offset(0, 1),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
            layoutBuilder: (current, previous) => Stack(
              alignment: landscape
                  ? Alignment.centerRight
                  : Alignment.bottomCenter,
              children: [...previous, ?current],
            ),
            child: open == null
                ? const SizedBox.shrink()
                : KeyedSubtree(
                    key: ValueKey(open),
                    child: switch (open) {
                      _Panel.speed => _speedPanel(video, size, landscape),
                      _Panel.picture => _picturePanel(video, size, landscape),
                      _Panel.queue => _queuePanel(
                        context,
                        video,
                        size,
                        landscape,
                      ),
                      _Panel.more => _morePanel(
                        context,
                        video,
                        item,
                        size,
                        landscape,
                      ),
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _chips(List<Widget> chips) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Wrap(spacing: 8, runSpacing: 8, children: chips),
  );

  Widget _speedPanel(VideoServices video, Size size, bool landscape) {
    final playback = video.playback;
    final store = video.store;
    final settings = store.settings;
    final rate = playback.rate;
    // Speeds move in steps of 0.05.
    void set(double value) =>
        unawaited(playback.setRate((value * 20).round() / 20));
    return PlayerPanel(
      title: 'Playback speed',
      landscape: landscape,
      size: size,
      onClose: _closePanel,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Slower',
                icon: const Icon(Icons.remove_rounded),
                onPressed: rate > minVideoSpeed ? () => set(rate - 0.05) : null,
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      speedLabel(rate),
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Text(
                      'Pitch is preserved.',
                      style: TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ],
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'Faster',
                icon: const Icon(Icons.add_rounded),
                onPressed: rate < maxVideoSpeed ? () => set(rate + 0.05) : null,
              ),
            ],
          ),
        ),
        Semantics(
          label: 'Playback speed',
          child: Slider(
            value: rate.clamp(minVideoSpeed, maxVideoSpeed),
            min: minVideoSpeed,
            max: maxVideoSpeed,
            divisions: 155,
            label: speedLabel(rate),
            onChanged: set,
            semanticFormatterCallback: speedLabel,
          ),
        ),
        _chips([
          for (final speed in videoSpeeds)
            ChoiceChip(
              label: Text(speedLabel(speed)),
              selected: (rate - speed).abs() < 0.001,
              onSelected: (_) => set(speed),
            ),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 8, top: 4),
            child: TextButton(
              onPressed: rate == 1 ? null : () => set(1),
              child: const Text('Reset to normal speed'),
            ),
          ),
        ),
        const PanelHeading('Advanced'),
        SwitchListTile(
          title: const Text('Remember speed'),
          subtitle: const Text('Later videos start at this speed.'),
          value: settings.rememberSpeed,
          onChanged: (on) => store.updateSettings({
            'rememberSpeed': on,
            if (on) 'speed': rate,
          }),
        ),
        SwitchListTile(
          title: const Text('Hold to speed up'),
          subtitle: const Text(
            'Touch and hold the picture to play faster until you let go.',
          ),
          value: settings.longPressSpeedUp,
          onChanged: (on) => store.updateSettings({'longPressSpeedUp': on}),
        ),
        AnimatedSize(
          duration: overlayMotion(context, 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !settings.longPressSpeedUp
              ? const SizedBox(width: double.infinity)
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text('Speed while holding'),
                    ),
                    _chips([
                      for (final speed in const [1.5, 2.0, 3.0, 4.0])
                        ChoiceChip(
                          label: Text(speedLabel(speed)),
                          selected: settings.longPressSpeed == speed,
                          onSelected: (_) =>
                              store.updateSettings({'longPressSpeed': speed}),
                        ),
                    ]),
                    SwitchListTile(
                      title: const Text('Vibrate when speeding up'),
                      value: settings.longPressVibrate,
                      onChanged: (on) =>
                          store.updateSettings({'longPressVibrate': on}),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _picturePanel(VideoServices video, Size size, bool landscape) {
    final store = video.store;
    final settings = store.settings;
    ChoiceChip ratio(String label, double? value) => ChoiceChip(
      label: Text(label),
      selected: _aspect == value,
      onSelected: (_) => _setPicture(video, aspect: value),
    );
    return PlayerPanel(
      title: 'Picture size',
      landscape: landscape,
      size: size,
      onClose: _closePanel,
      children: [
        const PanelHeading('Fill'),
        _chips([
          for (final fit in VideoFit.values)
            ChoiceChip(
              label: Text(fit.label),
              selected: _fit == fit,
              onSelected: (_) => _setPicture(video, fit: fit, aspect: _aspect),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: AnimatedSwitcher(
            duration: overlayMotion(context, 180),
            child: Text(
              _fit.description,
              key: ValueKey(_fit),
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ),
        ),
        const PanelHeading('Standard'),
        _chips([
          ratio('Original', null),
          for (final MapEntry(key: label, value: value)
              in standardRatios.entries)
            ratio(label, value),
        ]),
        const PanelHeading('Cinema'),
        _chips([
          for (final MapEntry(key: label, value: value) in cinemaRatios.entries)
            ratio(label, value),
        ]),
        const SizedBox(height: 8),
        SwitchListTile(
          title: const Text('Remember picture size'),
          subtitle: const Text('Later videos open with this fill and shape.'),
          value: settings.rememberPicture,
          onChanged: (on) => store.updateSettings({
            'rememberPicture': on,
            'pictureFit': _fit.name,
            'pictureAspect': _aspect,
          }),
        ),
        if (_zoom != 1 || _pan != Offset.zero)
          ListTile(
            leading: const Icon(Icons.zoom_out_map),
            title: Text('Reset zoom (${(_zoom * 100).round()}%)'),
            onTap: () => setState(() {
              _zoom = 1;
              _pan = Offset.zero;
            }),
          ),
      ],
    );
  }

  Widget _queuePanel(
    BuildContext context,
    VideoServices video,
    Size size,
    bool landscape,
  ) {
    final playback = video.playback;
    final entries = playback.queue.entries;
    return PlayerPanel(
      title: 'Queue · ${plural(entries.length, 'video')}',
      landscape: landscape,
      size: size,
      onClose: _closePanel,
      actions: [
        IconButton(
          tooltip: playback.queue.shuffled
              ? 'Restore original order'
              : 'Shuffle queue',
          isSelected: playback.queue.shuffled,
          icon: const Icon(Icons.shuffle),
          selectedIcon: const Icon(Icons.shuffle_on_outlined),
          onPressed: () => playback.setShuffle(!playback.queue.shuffled),
        ),
        IconButton(
          tooltip: 'Edit queue',
          icon: const Icon(Icons.edit_note_rounded),
          onPressed: () => _fromPanel(() => showVideoQueue(context)),
        ),
      ],
      header: [
        SwitchListTile(
          secondary: const Icon(Icons.playlist_play_rounded),
          title: const Text('Play the next video automatically'),
          value: playback.continuous,
          onChanged: playback.setContinuous,
        ),
        const Divider(height: 1),
      ],
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final current = index == playback.queue.index;
        final details = [
          if (current) 'Playing',
          if (playback.unavailable(entry.id)) 'Unavailable',
        ].join(' · ');
        return ListTile(
          selected: current,
          selectedColor: portaEmber,
          leading: VideoThumbnail(item: entry.track, width: 104),
          title: Text(
            (video.loadedLibrary?.resolve(entry.track) ?? entry.track).title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: details.isEmpty ? null : Text(details),
          onTap: () => playback.jumpTo(index),
        );
      },
    );
  }

  Widget _morePanel(
    BuildContext context,
    VideoServices video,
    VideoItem item,
    Size size,
    bool landscape,
  ) {
    final playback = video.playback;
    final store = video.store;
    final settings = store.settings;
    final platform = video.platform;
    final resolved = video.loadedLibrary?.resolve(item) ?? item;
    final favorite = isVideoFavorite(video, item);
    final library = isLibraryVideo(item);
    final desktop = !Platform.isAndroid && !Platform.isIOS;
    final facts = [
      ?resolutionName(playback.state.width, playback.state.height),
      ?resolved.format,
      resolved.details.sizeLabel,
    ].join(' · ');
    Widget level(
      IconData icon,
      String label,
      double value,
      double max,
      ValueChanged<double> onChanged,
      String Function(double) format, {
      int? divisions,
    }) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
      child: Row(
        children: [
          Icon(icon, size: 22),
          Expanded(
            child: Semantics(
              label: label,
              child: Slider(
                value: value.clamp(0, max),
                max: max,
                divisions: divisions,
                onChanged: onChanged,
                semanticFormatterCallback: format,
              ),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(format(value), textAlign: TextAlign.end),
          ),
        ],
      ),
    );

    return PlayerPanel(
      title: 'More',
      landscape: landscape,
      size: size,
      onClose: _closePanel,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
          child: Text(
            resolved.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            facts,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ),
        PanelGrid(
          children: [
            PanelAction(
              icon: Icons.audiotrack_outlined,
              label: 'Audio track',
              onTap: () => _fromPanel(() => showAudioTracks(context)),
            ),
            PanelAction(
              icon: Icons.closed_caption_outlined,
              label: 'Subtitles',
              onTap: () => _fromPanel(
                () => showSubtitleTracks(
                  context,
                  pickSubtitle: widget.pickSubtitle,
                ),
              ),
            ),
            PanelAction(
              icon: Icons.headphones_rounded,
              label: 'Background play',
              selected: settings.backgroundPlay,
              toggle: true,
              onTap: () => _toggleBackground(video),
            ),
            if (_pipAvailable)
              PanelAction(
                icon: Icons.picture_in_picture_alt_rounded,
                label: 'Pop-up play',
                onTap: () => unawaited(_enterPip(playback)),
              ),
            PanelAction(
              icon: Icons.bookmark_border_rounded,
              label: 'Bookmarks',
              onTap: () => _fromPanel(() => showBookmarks(context, item)),
            ),
            if (library)
              PanelAction(
                icon: favorite
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                label: 'Favorite',
                selected: favorite,
                toggle: true,
                onTap: () => unawaited(
                  setVideoFavorite(context, [item], favorite: !favorite),
                ),
              ),
            if (library)
              PanelAction(
                icon: Icons.playlist_add_rounded,
                label: 'Add to playlist',
                onTap: () =>
                    _fromPanel(() => addVideosToPlaylist(context, [item])),
              ),
            PanelAction(
              icon: Icons.info_outline_rounded,
              label: 'Information',
              onTap: () => _fromPanel(() => showVideoInfo(context, item)),
            ),
          ],
        ),
        const PanelHeading('Play'),
        PanelGrid(
          children: [
            PanelAction(
              icon: Icons.repeat_rounded,
              label: 'A–B repeat',
              selected: playback.loopA != null && playback.loopB != null,
              onTap: () => _fromPanel(() => showLoopSheet(context)),
            ),
            PanelAction(
              icon: playback.sleepTimerActive
                  ? Icons.bedtime_rounded
                  : Icons.bedtime_outlined,
              label: 'Sleep timer',
              selected: playback.sleepTimerActive,
              onTap: () => _fromPanel(() => showSleepSheet(context)),
            ),
            PanelAction(
              icon: Icons.tune_rounded,
              label: 'Adjust picture',
              onTap: () => _fromPanel(() => showAdjustments(context)),
            ),
            if (playback.chapters.isNotEmpty)
              PanelAction(
                icon: Icons.list_alt_rounded,
                label: 'Chapters',
                onTap: () => _fromPanel(() => showChapters(context)),
              ),
            PanelAction(
              icon: Icons.nightlight_round,
              label: 'Night mode',
              selected: _night,
              toggle: true,
              onTap: _toggleNight,
            ),
            PanelAction(
              icon: Icons.flip_rounded,
              label: 'Mirror',
              selected: _mirror,
              toggle: true,
              onTap: _toggleMirror,
            ),
            PanelAction(
              icon: Icons.chevron_left_rounded,
              label: 'Previous frame',
              onTap: () => unawaited(playback.stepFrame(back: true)),
            ),
            PanelAction(
              icon: Icons.chevron_right_rounded,
              label: 'Next frame',
              onTap: () => unawaited(playback.stepFrame()),
            ),
            if (desktop)
              PanelAction(
                icon: Icons.photo_camera_outlined,
                label: 'Save frame',
                onTap: () => _fromPanel(() => saveCurrentFrame(context)),
              ),
            PanelAction(
              icon: Icons.monitor_heart_outlined,
              label: 'Diagnostics',
              onTap: () => _fromPanel(() => showDiagnostics(context)),
            ),
          ],
        ),
        const PanelHeading('Repeat'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<QueueRepeat>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: QueueRepeat.off,
                icon: Icon(Icons.repeat_rounded),
                label: Text('Off'),
              ),
              ButtonSegment(
                value: QueueRepeat.all,
                icon: Icon(Icons.repeat_on_rounded),
                label: Text('All'),
              ),
              ButtonSegment(
                value: QueueRepeat.one,
                icon: Icon(Icons.repeat_one_rounded),
                label: Text('One'),
              ),
            ],
            selected: {playback.queue.repeat},
            onSelectionChanged: (choice) => playback.setRepeat(choice.first),
          ),
        ),
        const PanelHeading('Brightness and volume'),
        if (platform.android)
          level(
            Icons.brightness_6_rounded,
            'Brightness',
            _brightnessNow ?? 0.5,
            1,
            (value) {
              final level = value.clamp(0.01, 1.0);
              setState(() => _brightnessNow = level);
              _brightnessChanged = true;
              unawaited(platform.setBrightness(level));
            },
            (value) => '${(value * 100).round()}%',
          ),
        if (_volumeNow case (final value, final max))
          level(
            Icons.volume_up_rounded,
            'Volume',
            value.toDouble(),
            max.toDouble(),
            (next) {
              setState(() => _volumeNow = (next.round(), max));
              unawaited(platform.setMediaVolume(next.round()));
            },
            (value) => '${value.round()}',
            divisions: max,
          )
        else
          level(
            Icons.volume_up_rounded,
            'Volume',
            playback.volume,
            100,
            (next) => unawaited(playback.setVolume(next)),
            (value) => '${value.round()}%',
          ),
        const PanelHeading('Decoder'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<DecoderMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: DecoderMode.automatic,
                label: Text('Auto'),
                tooltip: 'Automatic',
              ),
              ButtonSegment(
                value: DecoderMode.hardware,
                label: Text('HW'),
                tooltip: 'Prefer hardware',
              ),
              ButtonSegment(
                value: DecoderMode.software,
                label: Text('SW'),
                tooltip: 'Software only',
              ),
            ],
            selected: {settings.decoder},
            onSelectionChanged: (choice) =>
                store.updateSettings({'decoder': choice.first.name}),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(
            '${settings.decoder.label}. Used from the next video.',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ),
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
