import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' show SubtitleTrack;
import 'package:media_kit_video/media_kit_video.dart';

import '../../../app/porta_theme.dart';
import '../../files/file_access.dart';
import '../../files/file_sharing.dart';
import '../../files/system_file_picker.dart';
import '../../home_network/cast_session.dart';
import '../../home_network/presentation/cast_screen.dart';
import '../../media/play_queue.dart';
import '../../media/playback_session.dart';
import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../data/video_store.dart';
import '../domain/video_item.dart';
import '../playback/video_playback.dart';
import '../video_services.dart';
import 'trim_sheet.dart';
import 'video_common.dart';
import 'video_player_chrome.dart';
import 'video_sheets.dart';
import '../../../shared/messages.dart';

/// Opens the player for the current video session. Never starts a new one.
Future<void> openVideoPlayer(BuildContext context) {
  // A video that has finished would show black, so opening it plays it again.
  final playback = VideoScope.of(context).playback;
  if (playback.ended && playback.upNext == null) unawaited(playback.play());
  return Navigator.of(context).push<void>(videoPlayerRoute());
}

Route<void> videoPlayerRoute() =>
    MaterialPageRoute(builder: (_) => const VideoPlayerScreen());

/// The full player. The picture fills the screen in every orientation with
/// the controls over it; menus slide in as panels over the picture. On a
/// phone the system bars show only with the controls. Picture-in-picture
/// draws the same session texture, so switching never restarts playback.
/// Leaving the player keeps the video playing in PORTA's floating mini
/// player until the viewer pauses or closes it.
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({super.key, this.pickSubtitle = pickSystemFile});

  final Future<SelectedFile?> Function() pickSubtitle;

  static final _open = <State<VideoPlayerScreen>>{};

  /// Whether a player screen is open, on top or under another screen.
  static bool get isOpen => _open.isNotEmpty;

  /// Whether [route] shows the player, on its own or inside a file's screen.
  static bool isOn(Route<dynamic>? route) =>
      route != null &&
      _open.any((state) => ModalRoute.of(state.context) == route);

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

enum _Drag { seek, brightness, volume, pan }

/// Panels and their pages. A page with a parent returns to it on Back.
enum _Panel {
  speed('Speed'),
  speedAdvanced('Advanced settings', speed),
  holdSpeed('Long-press speed', speedAdvanced),
  ratio('Ratio'),
  queue('Queue'),
  more('More'),
  subtitles('Subtitle'),
  subtitleTracks('Current subtitle', subtitles);

  const _Panel(this.title, [this.parent]);
  final String title;
  final _Panel? parent;

  _Panel get root => parent?.root ?? this;
}

/// How the queue continues, as one choice.
enum _PlayMode {
  order('Order', Icons.format_list_numbered_rounded),
  one('Repeat one', Icons.repeat_one_rounded),
  shuffle('Shuffle', Icons.shuffle_rounded),
  all('Repeat all', Icons.repeat_rounded),
  once('Play once', Icons.looks_one_outlined);

  const _PlayMode(this.label, this.icon);
  final String label;
  final IconData icon;

  static _PlayMode of(VideoPlayback playback) => switch (playback) {
    _ when playback.queue.repeat == QueueRepeat.one => one,
    _ when playback.queue.shuffled => shuffle,
    _ when playback.queue.repeat == QueueRepeat.all => all,
    _ when playback.continuous => order,
    _ => once,
  };

  void apply(VideoPlayback playback) {
    playback.setShuffle(this == shuffle);
    playback.setRepeat(switch (this) {
      one => QueueRepeat.one,
      all => QueueRepeat.all,
      _ => QueueRepeat.off,
    });
    playback.setContinuous(this != once);
  }
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  static final _phone = Platform.isAndroid || Platform.isIOS;

  bool _controls = true;
  Timer? _hide;
  int _menus = 0;
  bool _locked = false;

  /// The subtitle style being dragged into place, or null.
  SubtitleStyle? _placing;
  double _placeStartSize = 32;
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
  bool? _barsShown;
  EdgeInsets _insets = EdgeInsets.zero;
  Orientation? _insetsFor;

  // Panels and quick actions.
  _Panel? _panel;
  bool _quickExpanded = false;
  bool _night = false;
  bool _mirror = false;
  double? _brightnessNow;
  (int, int)? _volumeNow;
  String? _toast;
  Timer? _toastTimer;

  // Gestures.
  _Drag? _drag;
  Offset _dragStart = Offset.zero;
  double _zoomStart = 1;
  Offset _panStart = Offset.zero;
  Duration _seekBase = Duration.zero;
  Duration? _seekTarget;
  bool _seekShown = false;
  // The frame at the seek target, read one request at a time.
  Uint8List? _seekFrame;
  Duration? _frameFor;
  bool _frameLoading = false;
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
    if (_video == null) VideoScope.of(context).playback.countdownViewers++;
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
  void initState() {
    super.initState();
    VideoPlayerScreen._open.add(this);
  }

  @override
  void dispose() {
    VideoPlayerScreen._open.remove(this);
    if (_video != null) {
      _video!.playback.countdownViewers--;
      if (_video!.playback.countdownViewers == 0) {
        // Leaving the player calls the next video off. After this frame: the
        // tree cannot rebuild while it is being taken apart.
        final playback = _video!.playback;
        scheduleMicrotask(playback.cancelCountdown);
      }
    }
    _hide?.cancel();
    _unlockTimer?.cancel();
    _feedbackTimer?.cancel();
    _hudTimer?.cancel();
    _toastTimer?.cancel();
    if (_boosting) {
      unawaited(_video?.playback.setRate(_boostFrom, remember: false));
    }
    if (_brightnessChanged) unawaited(_video?.platform.setBrightness(null));
    unawaited(_video?.platform.releasePreview());
    if (_fullscreen) {
      unawaited(
        defaultExitNativeFullscreen().whenComplete(
          () => SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
        ),
      );
    } else if (_phone && _barsShown != null) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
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

  void _hideControls() {
    _hide?.cancel();
    setState(() {
      _controls = false;
      _quickExpanded = false;
    });
  }

  /// Controls hide after the chosen delay while playing, never while a menu,
  /// panel or the tool tray is open, the viewer is seeking, or playback is
  /// paused.
  void _scheduleHide() {
    _hide?.cancel();
    _hide = null;
    final video = VideoScope.of(context);
    final timeout = video.store.settings.controlsTimeout;
    if (timeout <= 0 ||
        !video.playback.playing ||
        _menus > 0 ||
        _panel != null ||
        _quickExpanded ||
        _scrub != null) {
      return;
    }
    _hide = Timer(Duration(seconds: timeout), () {
      if (mounted &&
          _menus == 0 &&
          _panel == null &&
          _scrub == null &&
          video.playback.playing) {
        _hideControls();
      }
    });
  }

  /// On a phone the status and navigation bars show with the controls and
  /// hide with them, so the picture has the whole screen.
  void _syncSystemBars(bool shown) {
    if (!_phone || _barsShown == shown) return;
    _barsShown = shown;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _barsShown != shown) return;
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          shown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
        ),
      );
    });
  }

  /// Insets stay at the largest seen for this orientation, so the controls
  /// do not jump when the system bars come and go.
  EdgeInsets _stableInsets(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final now = MediaQuery.paddingOf(context);
    if (_insetsFor != orientation) {
      _insetsFor = orientation;
      _insets = now;
    } else {
      _insets = EdgeInsets.fromLTRB(
        math.max(_insets.left, now.left),
        math.max(_insets.top, now.top),
        math.max(_insets.right, now.right),
        math.max(_insets.bottom, now.bottom),
      );
    }
    return _insets;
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
    setState(() {
      _panel = panel;
      _quickExpanded = false;
    });
    if (panel == _Panel.more) unawaited(_readLevels());
  }

  /// Closes the panel; like tapping the picture, it leaves the controls
  /// hidden.
  void _closePanel() {
    if (_panel == null) return;
    setState(() {
      _panel = null;
      _controls = false;
    });
  }

  /// The panel's back arrow: the page that opened this one, or closed.
  void _panelBack() {
    final parent = _panel?.parent;
    if (parent == null) {
      _closePanel();
    } else {
      setState(() => _panel = parent);
    }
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

  /// A large value in the middle of the picture, such as "+10 s".
  void _say(String text) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = text);
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _feedback = null);
    });
    _announce(text);
  }

  /// A short confirmation near the bottom, such as "Muted".
  void _notice(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _toast = null);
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

  /// Desktop only: a phone player is always full screen.
  Future<void> _toggleFullscreen() async {
    final entering = !_fullscreen;
    setState(() => _fullscreen = entering);
    if (entering) {
      await defaultEnterNativeFullscreen();
    } else {
      await defaultExitNativeFullscreen();
      if (Platform.isAndroid || Platform.isIOS) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    }
  }

  /// Turns the screen to the other orientation and keeps it there.
  Future<void> _rotate() async {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    _orientationLocked = true;
    await SystemChrome.setPreferredOrientations(
      landscape
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    );
    if (mounted) {
      setState(() {});
      _notice(landscape ? 'Portrait' : 'Landscape');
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
    _notice(_night ? 'Night mode on' : 'Night mode off');
  }

  void _toggleMirror() {
    setState(() => _mirror = !_mirror);
    _notice(_mirror ? 'Mirror on' : 'Mirror off');
  }

  void _toggleBackground(VideoServices video) {
    final on = !video.store.settings.backgroundPlay;
    unawaited(video.store.updateSettings({'backgroundPlay': on}));
    _notice(on ? 'Background play on' : 'Background play off');
  }

  void _toggleMute(VideoPlayback playback) {
    final muting = !playback.muted;
    unawaited(playback.toggleMute());
    _notice(muting ? 'Muted' : 'Sound on');
  }

  /// Saves the picture now on screen, without subtitles or controls: to
  /// Pictures/PORTA on Android, through the save dialog on desktop.
  Future<void> _screenshot(VideoServices video) async {
    final playback = video.playback;
    if (!video.platform.android) {
      await _menu(() => saveCurrentFrame(context));
      return;
    }
    final bytes = await playback.captureFrame();
    final item = playback.item;
    if (bytes == null || item == null) {
      if (mounted) _notice('PORTA couldn’t capture this picture.');
      return;
    }
    final at = videoTime(playback.state.position).replaceAll(':', '-');
    final base = item.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final saved = await video.platform.saveImage(bytes, '$base $at.png');
    if (mounted) {
      _notice(
        saved
            ? 'Screenshot saved to Pictures/PORTA'
            : 'PORTA couldn’t save the screenshot.',
      );
    }
  }

  Future<void> _usePoster(VideoServices video) async {
    final item = video.playback.item;
    final bytes = await video.playback.captureFrame();
    var kept = false;
    if (item != null && bytes != null) {
      try {
        kept = await video.store.setPoster(item.reference, bytes);
      } on Exception {
        kept = false;
      }
    }
    if (mounted) {
      _notice(
        kept
            ? 'This picture is now its poster'
            : 'PORTA couldn’t capture this picture.',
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
    if (_controls && _quickExpanded) {
      // The first tap beside the tool tray only puts the tray away.
      setState(() => _quickExpanded = false);
      _scheduleHide();
    } else if (_controls) {
      _hideControls();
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
    if (settings.doubleTapNext) {
      if (forward ? playback.hasNext : playback.hasPrevious) {
        unawaited(forward ? playback.next() : playback.previous());
      }
      return;
    }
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
    _announce('${speedShort(settings.longPressSpeed)} speed playing');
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
    _seekFrame = null;
    _frameFor = null;
  }

  /// Asks for the frame at the seek target. Only one request runs at a time;
  /// when it answers and the finger has moved on, the next one is asked for.
  void _requestFrame(VideoServices video, VideoPlayback playback) {
    final item = playback.item;
    final target = _seekTarget;
    if (_frameLoading || item == null || target == null) return;
    if (target == _frameFor) return;
    _frameLoading = true;
    _frameFor = target;
    unawaited(
      video.platform.previewFrame(item.reference, target).then((bytes) {
        _frameLoading = false;
        if (!mounted || _drag != _Drag.seek) return;
        if (bytes != null) setState(() => _seekFrame = bytes);
        _requestFrame(video, playback);
      }),
    );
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
        // Sideways: right moves forward, left moves back. The controls give
        // way to the seek bar.
        if (!settings.swipeSeek || playback.state.duration <= Duration.zero) {
          return;
        }
        _drag = _Drag.seek;
        _hideControls();
      } else if ((_dragStart.dx < size.width / 2) !=
          settings.swapGestureSides) {
        // Left half (or right, when swapped), up and down: volume.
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
    final travel =
        -delta.dy / (size.height * 0.75) * settings.gestureSensitivity;
    switch (drag) {
      case _Drag.pan:
        setState(() => _pan = _panStart + delta);
      case _Drag.seek:
        // A full-width swipe moves up to two minutes. The engine seeks once,
        // when the finger lifts.
        final span = playback.state.duration < const Duration(minutes: 2)
            ? playback.state.duration
            : const Duration(minutes: 2);
        final offset =
            span * (delta.dx / size.width * settings.gestureSensitivity);
        var target = _seekBase + offset;
        if (target < Duration.zero) target = Duration.zero;
        if (target > playback.state.duration) target = playback.state.duration;
        setState(() {
          _seekTarget = target;
          _seekShown = true;
        });
        _requestFrame(video, playback);
      case _Drag.brightness:
        if (!_valueReady) return;
        final value = (_valueBase + travel).clamp(0.01, 1.0);
        _brightnessChanged = true;
        _brightnessNow = value;
        unawaited(video.platform.setBrightness(value));
        _showHud(
          _Drag.brightness,
          value,
          'Brightness :  ${(value * 100).round()}%',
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
          _showHud(_Drag.volume, value / _volumeSteps, 'Volume :  $value');
        } else {
          final value = (_valueBase + travel * 100).clamp(0.0, 100.0);
          unawaited(playback.setVolume(value));
          _showHud(_Drag.volume, value / 100, 'Volume :  ${value.round()}');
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
      unawaited(_video?.platform.releasePreview());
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
          _panelBack();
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
              _syncSystemBars(
                !playback.inPip && ((_controls && !_locked) || _panel != null),
              );
              // The picture fills the screen in every orientation, with the
              // controls drawn over it.
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: portaSystemBars(Brightness.dark),
                child: Scaffold(
                  backgroundColor: Colors.black,
                  body: Theme(
                    data: portaDarkOf(context),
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
          fontFamily: style.font.isEmpty ? null : style.font,
          fontWeight: style.bold ? FontWeight.w700 : null,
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

  GlobalKey<VideoState>? _videoKey;
  Object? _videoKeyOwner;

  /// One key for each engine surface, to reach its subtitle view.
  GlobalKey<VideoState> _videoKeyFor(Object controller) {
    if (!identical(_videoKeyOwner, controller)) {
      _videoKeyOwner = controller;
      _videoKey = GlobalKey<VideoState>();
    }
    return _videoKey!;
  }

  /// media_kit reads the subtitle padding only once, so a change (the controls
  /// showing, a new height) has to be handed to it.
  void _liftSubtitles(EdgeInsets padding) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _videoKey?.currentState?.setSubtitleViewPadding(padding);
      });

  /// A sample line to drag up and down and pinch, over the picture.
  Widget _placer(VideoServices video, SubtitleStyle style) {
    final view = _subtitleView(style, false);
    void finish({required bool keep}) {
      setState(() => _placing = null);
      if (keep) {
        unawaited(
          runVideoAction(context, () => video.store.setSubtitleStyle(style)),
        );
      }
      _showControls();
    }

    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (_) => _placeStartSize = _placing!.size,
        onScaleUpdate: (details) => setState(() {
          final now = _placing!;
          _placing = now.copyWith(
            bottom: (now.bottom - details.focalPointDelta.dy).clamp(0, 600),
            size: (_placeStartSize * details.scale).clamp(16, 72),
          );
        }),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: view.padding,
              child: Align(
                alignment: Alignment.bottomCenter,
                // Drawn at the size subtitles will have: media_kit scales
                // them by the picture area against 1920 by 1080.
                child: Builder(
                  builder: (context) {
                    final screen = MediaQuery.sizeOf(context);
                    return Text(
                      'Drag up or down. Pinch to resize.',
                      textAlign: TextAlign.center,
                      style: view.style,
                      textScaler: TextScaler.linear(
                        math.sqrt(
                          (screen.width * screen.height / (1920 * 1080)).clamp(
                            0.0,
                            1.0,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Wrap(
                  spacing: 12,
                  children: [
                    FilledButton.tonal(
                      onPressed: () => finish(keep: false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => finish(keep: true),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _surface(BuildContext context, VideoServices video, VideoItem item) {
    final playback = video.playback;
    final settings = video.store.settings;
    final controller = playback.session?.surface;
    final pip = playback.inPip;
    final controlsShown = _controls && !_locked && !pip && _panel == null;
    _liftSubtitles(
      _subtitleView(video.store.settings.subtitleStyle, controlsShown).padding,
    );
    final motion = overlayMotion(context);
    final insets = _stableInsets(context);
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
                          key: _videoKeyFor(controller),
                          controller: controller,
                          fit: _fit.boxFit,
                          aspectRatio: _aspect,
                          controls: NoVideoControls,
                          wakelock: settings.keepScreenOn,
                          pauseUponEnteringBackgroundMode: false,
                          resumeUponEnteringForegroundMode: false,
                          // While placing, the sample stands for them.
                          subtitleViewConfiguration: _placing != null
                              ? const SubtitleViewConfiguration(visible: false)
                              : _subtitleView(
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
                    child: _overlay(context, video, item, size, insets),
                  ),
                ),
              // Swipe feedback: a level bar on the edge away from the finger
              // and the value in the middle.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _hudShown ? 1 : 0,
                  duration: overlayMotion(context, 180),
                  child: _levelHud(insets),
                ),
              ),
              // Seeking shows the seek bar with the target over its thumb.
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _seekShown ? 1 : 0,
                  duration: overlayMotion(context, 160),
                  child: _seekStrip(playback, insets),
                ),
              ),
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _boosting ? 1 : 0,
                  duration: overlayMotion(context, 180),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.only(top: insets.top + 12),
                      child: HudPill(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              speedShort(settings.longPressSpeed).toUpperCase(),
                              style: TextStyle(
                                color: portaAccentOnDark(context),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Text(' speed playing'),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (!pip)
                if (_placing case final style?) _placer(video, style),
              if (!pip && !_locked && _panel == null && _placing == null)
                if (playback.introEnd case final end?)
                  Positioned(
                    right: insets.right + 16,
                    bottom: insets.bottom + 150,
                    child: FilledButton.icon(
                      onPressed: () => unawaited(playback.seek(end)),
                      icon: const Icon(Icons.fast_forward_rounded),
                      label: const Text('Skip intro'),
                    ),
                  ),
              if (!pip && playback.upNext != null)
                Positioned(
                  right: insets.right + 16,
                  bottom: insets.bottom + 150,
                  left: insets.left + 16,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _UpNextCard(
                      playback: playback,
                      // Replay and the rest, not a black screen.
                      onCancel: () {
                        playback.cancelCountdown();
                        if (!_locked) _showControls();
                      },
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
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _toast == null ? 0 : 1,
                  duration: overlayMotion(context, 200),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        0,
                        24,
                        insets.bottom + (controlsShown ? 132 : 40),
                      ),
                      child: _toast == null
                          ? const SizedBox.shrink()
                          : PlayerToast(text: _toast!),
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
          // The bar shows on the edge away from the finger, so the finger
          // never covers it: volume (left finger) on the right, brightness
          // (right finger) on the left.
          alignment: volume
              ? const Alignment(1, 0.1)
              : const Alignment(-1, 0.1),
          child: Padding(
            padding: EdgeInsets.only(
              left: insets.left + 16,
              right: insets.right + 16,
            ),
            child: LevelBar(icon: icon, level: hud.level),
          ),
        ),
        Center(
          child: HudPill(
            child: Text(
              hud.label,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ],
    );
  }

  /// The seek bar shown while swiping sideways: elapsed and total times, the
  /// thumb at the target, and "19:20 [+00:14]" above the thumb.
  Widget _seekStrip(VideoPlayback playback, EdgeInsets insets) {
    final target = _seekTarget ?? playback.state.position;
    final moved = target - _seekBase;
    final total = playback.state.duration;
    final fraction = total.inMilliseconds <= 0
        ? 0.0
        : (target.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    const tabular = [FontFeature.tabularFigures()];
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          insets.left + 16,
          0,
          insets.right + 16,
          insets.bottom + 10,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              videoTime(target),
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: tabular,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final frame = _seekFrame;
                  final label = frame == null ? 150.0 : 200.0;
                  final x = fraction * bounds.maxWidth;
                  return SizedBox(
                    height: frame == null ? 64 : 166,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: (x - label / 2).clamp(
                            0.0,
                            math.max(0.0, bounds.maxWidth - label),
                          ),
                          bottom: 22,
                          width: label,
                          child: Center(
                            child: HudPill(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // The frame at the target, as X Player
                                  // shows it, where Android can read it.
                                  if (frame != null)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(6),
                                        child: Image.memory(
                                          frame,
                                          width: 160,
                                          height: 90,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                          excludeFromSemantics: true,
                                        ),
                                      ),
                                    ),
                                  Text(
                                    '${videoTime(target)} '
                                    '[${moved.isNegative ? '−' : '+'}'
                                    '${videoTime(moved.abs())}]',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: tabular,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 6,
                          child: Container(height: 3, color: Colors.white38),
                        ),
                        Positioned(
                          left: 0,
                          width: x,
                          bottom: 6,
                          child: Container(
                            height: 3,
                            color: portaAccentOnDark(context),
                          ),
                        ),
                        Positioned(
                          left: x - 7,
                          bottom: 0,
                          child: Container(
                            width: 14,
                            height: 14,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 12),
            Text(
              videoTime(total),
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: tabular,
              ),
            ),
          ],
        ),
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
      if (fraction(playback.loopA) case final f?)
        (f, portaAccentOnDark(context)),
      if (fraction(playback.loopB) case final f?)
        (f, portaAccentOnDark(context)),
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
                        activeTrackColor: portaAccentOnDark(context),
                        thumbColor: portaAccentOnDark(context),
                        inactiveTrackColor: Colors.white30,
                        secondaryActiveTrackColor: Colors.white54,
                        trackHeight: 2,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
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
    EdgeInsets insets,
  ) {
    final playback = video.playback;
    final settings = video.store.settings;
    final landscape = size.width > size.height;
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
    final hasQueue = playback.queue.length > 1;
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
                stops: [0, 0.3, 0.62, 1],
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            insets.left + 8,
            insets.top + 6,
            insets.right + 8,
            insets.bottom + 4,
          ),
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
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: white,
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  button(
                    Icons.closed_caption_outlined,
                    'Subtitles',
                    () => _openPanel(_Panel.subtitles),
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
              const SizedBox(height: 4),
              _quickActions(context, video),
              Expanded(
                child: settings.screenshotButton
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          tooltip: 'Screenshot',
                          color: white,
                          icon: const Icon(Icons.photo_camera_outlined),
                          onPressed: () => unawaited(_screenshot(video)),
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
                  if (landscape)
                    button(
                      seekBackIcon(settings.seekBack),
                      'Back ${settings.seekBack} seconds',
                      () => unawaited(
                        playback.seekBy(Duration(seconds: -settings.seekBack)),
                      ),
                      size: 28,
                    ),
                  button(
                    Icons.skip_previous_rounded,
                    'Previous',
                    hasQueue && playback.hasPrevious ? playback.previous : null,
                    size: 32,
                  ),
                  const SizedBox(width: 4),
                  SizedBox.square(
                    dimension: 56,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: EdgeInsets.zero,
                        backgroundColor: portaAccentOnDark(context),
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
                          size: 32,
                          semanticLabel: ended
                              ? 'Replay'
                              : playback.playing
                              ? 'Pause'
                              : 'Play',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  button(
                    Icons.skip_next_rounded,
                    'Next',
                    hasQueue && playback.hasNext ? playback.next : null,
                    size: 32,
                  ),
                  if (landscape)
                    button(
                      seekForwardIcon(settings.seekForward),
                      'Forward ${settings.seekForward} seconds',
                      () => unawaited(
                        playback.seekBy(
                          Duration(seconds: settings.seekForward),
                        ),
                      ),
                      size: 28,
                    ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (landscape)
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: white),
                            onPressed: () => _openPanel(_Panel.speed),
                            child: const Text('Speed'),
                          ),
                        button(
                          Icons.aspect_ratio_rounded,
                          'Ratio',
                          () => _openPanel(_Panel.ratio),
                        ),
                        if (!_phone)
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

  /// The row under the title: four one-tap actions, and an arrow that slides
  /// out a longer, labelled toolbar. It stays until a tap beside it.
  Widget _quickActions(BuildContext context, VideoServices video) {
    final playback = video.playback;
    final settings = video.store.settings;
    final motion = overlayMotion(context);
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    const dim = Color(0x66000000);
    void act(VoidCallback action) {
      action();
      _scheduleHide();
    }

    Widget chip(
      String tooltip,
      VoidCallback onPressed, {
      IconData? icon,
      String? text,
      bool selected = false,
      bool bare = false,
    }) => Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          toggled: text == null && tooltip != 'More quick actions'
              ? selected
              : null,
          child: Material(
            color: selected
                ? portaAccentOnDark(context)
                : bare
                ? Colors.transparent
                : dim,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => act(onPressed),
              child: SizedBox.square(
                dimension: 40,
                child: Center(
                  child: icon != null
                      ? Icon(
                          icon,
                          size: 20,
                          color: selected
                              ? const Color(0xFF241308)
                              : Colors.white,
                        )
                      : Text(
                          text!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final rotation = landscape ? 'Landscape' : 'Portrait';
    final speed = speedShort(playback.rate).toUpperCase();
    final compact = Row(
      key: const ValueKey('compact'),
      children: [
        if (_phone)
          chip(
            landscape ? 'Switch to portrait' : 'Switch to landscape',
            () => unawaited(_rotate()),
            icon: Icons.screen_rotation_rounded,
          ),
        if (landscape)
          chip(
            playback.muted ? 'Unmute' : 'Mute',
            () => _toggleMute(playback),
            icon: playback.muted
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            selected: playback.muted,
          ),
        if (landscape)
          chip(
            settings.backgroundPlay
                ? 'Background play on'
                : 'Background play off',
            () => _toggleBackground(video),
            icon: Icons.headphones_rounded,
            selected: settings.backgroundPlay,
          ),
        chip(
          'Playback speed $speed',
          () => _openPanel(_Panel.speed),
          text: speed,
        ),
        chip(
          'More quick actions',
          () => setState(() => _quickExpanded = true),
          icon: Icons.chevron_right_rounded,
          bare: true,
        ),
      ],
    );

    Widget tool(
      String label,
      VoidCallback onTap, {
      IconData? icon,
      String? text,
      bool? selected,
    }) => SizedBox(
      width: panelLabelWidth(context, label),
      child: PanelAction(
        icon: icon,
        text: text,
        label: label,
        diameter: 40,
        selected: selected ?? false,
        toggle: selected != null,
        onTap: () => act(onTap),
      ),
    );

    final expanded = SingleChildScrollView(
      key: const ValueKey('expanded'),
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tool(
            'Night mode',
            _toggleNight,
            icon: Icons.nightlight_round,
            selected: _night,
          ),
          tool(
            'A–B repeat',
            () => unawaited(_menu(() => showLoopSheet(context))),
            icon: Icons.repeat_rounded,
          ),
          if (_pipAvailable)
            tool(
              'Pop-up play',
              () => unawaited(_enterPip(playback)),
              icon: Icons.picture_in_picture_alt_rounded,
            ),
          tool(
            'Mirror',
            _toggleMirror,
            icon: Icons.flip_rounded,
            selected: _mirror,
          ),
          if (_phone)
            tool(
              rotation,
              () => unawaited(_rotate()),
              icon: Icons.screen_rotation_rounded,
            ),
          tool(
            'Mute',
            () => _toggleMute(playback),
            icon: playback.muted
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            selected: playback.muted,
          ),
          tool(
            'Background play',
            () => _toggleBackground(video),
            icon: Icons.headphones_rounded,
            selected: settings.backgroundPlay,
          ),
          tool('Speed', () => _openPanel(_Panel.speed), text: speed),
        ],
      ),
    );

    return AnimatedSize(
      duration: motion,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: AnimatedSwitcher(
        duration: motion,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        // The tray stretches out to the right, its tools coming in from the
        // left edge; the short row only fades.
        transitionBuilder: (child, animation) =>
            child.key == const ValueKey(true)
            ? SizeTransition(
                sizeFactor: animation,
                axis: Axis.horizontal,
                alignment: Alignment.centerRight,
                child: child,
              )
            : FadeTransition(opacity: animation, child: child),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topLeft,
          children: [...previous, ?current],
        ),
        child: Padding(
          key: ValueKey(_quickExpanded),
          padding: const EdgeInsets.only(left: 8),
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
      showMessage(context, 'Picture-in-picture is unavailable on this device.');
    }
  }

  // Panels -------------------------------------------------------------------------

  /// Panels slide in from the right in landscape and up from the bottom in
  /// portrait, over the picture; tapping the picture closes them. Pages of
  /// one panel replace each other inside it.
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
        if (open != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _closePanel,
            child: const SizedBox.expand(),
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
                    key: ValueKey(open.root),
                    child: _panelPage(
                      context,
                      video,
                      item,
                      open,
                      size,
                      landscape,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _panelPage(
    BuildContext context,
    VideoServices video,
    VideoItem item,
    _Panel page,
    Size size,
    bool landscape,
  ) {
    PlayerPanel panel({
      List<Widget> children = const [],
      Widget? body,
      List<Widget> actions = const [],
      bool header = true,
      String? title,
    }) => PlayerPanel(
      title: title ?? page.title,
      landscape: landscape,
      size: size,
      onBack: _panelBack,
      backTooltip: page.parent == null
          ? 'Close'
          : 'Back to ${page.parent!.title}',
      showHeader: header,
      actions: actions,
      body: body,
      children: children,
    );
    final playback = video.playback;
    final store = video.store;
    final settings = store.settings;
    switch (page) {
      case _Panel.speed:
        return panel(children: _speedPage(video));
      case _Panel.speedAdvanced:
        return panel(
          children: [
            SwitchListTile(
              title: const Text('Remember speed'),
              subtitle: const Text('Remember speed for all videos.'),
              value: settings.rememberSpeed,
              onChanged: (on) => store.updateSettings({
                'rememberSpeed': on,
                if (on) 'speed': playback.rate,
              }),
            ),
            const Divider(indent: 20, endIndent: 20),
            SwitchListTile(
              title: const Text('Long press to speed up'),
              value: settings.longPressSpeedUp,
              onChanged: (on) => store.updateSettings({'longPressSpeedUp': on}),
            ),
            PanelLink(
              title: 'Long-press speed',
              value: speedShort(settings.longPressSpeed),
              onTap: () => setState(() => _panel = _Panel.holdSpeed),
            ),
            SwitchListTile(
              title: const Text('Long press vibration'),
              value: settings.longPressVibrate,
              onChanged: (on) => store.updateSettings({'longPressVibrate': on}),
            ),
          ],
        );
      case _Panel.holdSpeed:
        return panel(
          children: [
            RadioGroup<double>(
              groupValue: settings.longPressSpeed,
              onChanged: (speed) {
                if (speed != null) {
                  unawaited(store.updateSettings({'longPressSpeed': speed}));
                }
              },
              child: Column(
                children: [
                  for (final speed in holdSpeeds)
                    RadioListTile<double>(
                      value: speed,
                      title: Text(speedShort(speed)),
                    ),
                ],
              ),
            ),
          ],
        );
      case _Panel.ratio:
        return panel(children: _ratioPage(video));
      case _Panel.queue:
        final mode = _PlayMode.of(playback);
        return panel(
          title: 'Queue (${playback.queue.length})',
          actions: [
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              iconAlignment: IconAlignment.end,
              onPressed: () {
                final next = _PlayMode
                    .values[(mode.index + 1) % _PlayMode.values.length];
                next.apply(playback);
                _notice(next.label);
              },
              icon: Icon(mode.icon, size: 20),
              label: Text(mode.label),
            ),
          ],
          body: _queueList(video),
        );
      case _Panel.more:
        return panel(header: false, children: _morePage(context, video, item));
      case _Panel.subtitles:
        final state = playback.state;
        final current = state.track.subtitle;
        final tracks = _subtitleTracks(playback);
        final on = current.id != 'no' && tracks.isNotEmpty;
        return panel(
          actions: [
            Semantics(
              label: 'Show subtitles',
              child: Switch(
                value: on,
                onChanged: tracks.isEmpty
                    ? null
                    : (show) => unawaited(
                        playback.selectSubtitleTrack(
                          show ? tracks.first : SubtitleTrack.no(),
                        ),
                      ),
              ),
            ),
          ],
          children: [
            PanelLink(
              title: 'Current subtitle',
              // The subtitle's own name when it has one, as the reference
              // shows it; the full description is on the next page.
              value: !on
                  ? 'Off'
                  : (current.title ?? '').isNotEmpty
                  ? current.title!
                  : trackLabel(
                      current.id,
                      current.title,
                      current.language,
                      codec: current.codec,
                    ),
              onTap: () => setState(() => _panel = _Panel.subtitleTracks),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('Open file'),
              subtitle: const Text('SRT, WebVTT, ASS or SSA, up to 1 MB'),
              onTap: () {
                _closePanel();
                unawaited(_loadSubtitle(playback));
              },
            ),
            const Divider(indent: 20, endIndent: 20),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('Second subtitle'),
              subtitle: Text(playback.secondSubtitle ?? 'Off'),
              onTap: () => _fromPanel(
                () => showSecondSubtitle(
                  context,
                  pickSubtitle: widget.pickSubtitle,
                ),
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('Move and resize by touch'),
              onTap: () {
                _closePanel();
                _hideControls();
                setState(() => _placing = video.store.settings.subtitleStyle);
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('Subtitle style'),
              onTap: () => _fromPanel(() => showSubtitleStyleSheet(context)),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              title: const Text('Subtitle delay'),
              subtitle: Text(
                delayLabel(
                  playback.subtitleDelay,
                  later: 'later',
                  earlier: 'earlier',
                ),
              ),
              onTap: () =>
                  _fromPanel(() => showDelaySheet(context, audio: false)),
            ),
          ],
        );
      case _Panel.subtitleTracks:
        final tracks = _subtitleTracks(playback);
        return panel(
          children: [
            RadioGroup<String>(
              groupValue: playback.state.track.subtitle.id,
              onChanged: (id) {
                final track = [
                  SubtitleTrack.no(),
                  ...tracks,
                ].where((track) => track.id == id).firstOrNull;
                if (track != null) {
                  unawaited(playback.selectSubtitleTrack(track));
                }
              },
              child: Column(
                children: [
                  const RadioListTile<String>(value: 'no', title: Text('Off')),
                  for (final track in tracks)
                    RadioListTile<String>(
                      value: track.id,
                      title: Text(
                        trackLabel(
                          track.id,
                          track.title,
                          track.language,
                          codec: track.codec,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
    }
  }

  List<SubtitleTrack> _subtitleTracks(VideoPlayback playback) => [
    for (final track in playback.state.tracks.subtitle)
      if (track.id != 'auto' && track.id != 'no') track,
  ];

  Future<void> _loadSubtitle(VideoPlayback playback) async {
    final file = await widget.pickSubtitle();
    if (file == null) return;
    try {
      await playback.loadSubtitle(file);
      final error = playback.session?.error;
      if (error != null && mounted) showMessage(context, error);
    } finally {
      await file.releaseSelection?.call();
    }
  }

  List<Widget> _speedPage(VideoServices video) {
    final playback = video.playback;
    final rate = playback.rate;
    // Speeds move in steps of 0.05.
    void set(double value) =>
        unawaited(playback.setRate((value * 20).round() / 20));
    const range = TextStyle(fontSize: 12, color: Colors.white60);
    return [
      Center(
        child: Text(
          '${rate.toStringAsFixed(2)}x',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ),
      Semantics(
        label: 'Playback speed',
        child: Slider(
          value: rate.clamp(minVideoSpeed, maxVideoSpeed),
          min: minVideoSpeed,
          max: maxVideoSpeed,
          divisions: 155,
          label: speedShort(rate),
          onChanged: set,
          semanticFormatterCallback: speedShort,
        ),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('0.25', style: range),
            Text('8.0', style: range),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 2,
          children: [
            for (final speed in videoSpeeds)
              _pill(
                speedShort(speed),
                selected: (rate - speed).abs() < 0.001,
                onTap: () => set(speed),
              ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      PanelLink(
        title: 'Advanced settings',
        onTap: () => setState(() => _panel = _Panel.speedAdvanced),
      ),
    ];
  }

  /// A rounded choice that fills with the accent colour when chosen.
  Widget _pill(
    String text, {
    required bool selected,
    required VoidCallback onTap,
  }) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      color: selected
          ? portaAccentOnDark(context)
          : Colors.white.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Center(
          child: Text(
            text,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: selected ? const Color(0xFF241308) : Colors.white,
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _ratioPage(VideoServices video) {
    final store = video.store;
    final settings = store.settings;
    const screens = {
      VideoFit.fit: Icons.fit_screen_outlined,
      VideoFit.crop: Icons.fullscreen_rounded,
      VideoFit.original: Icons.center_focus_strong_outlined,
      VideoFit.stretch: Icons.aspect_ratio_rounded,
    };
    Widget ratio(String label, double value) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: PanelAction(
        text: label,
        diameter: 48,
        selected: _aspect == value,
        semanticsLabel: 'Ratio $label',
        onTap: () {
          _setPicture(video, fit: VideoFit.fit, aspect: value);
          _notice('Switched to $label aspect ratio.');
        },
      ),
    );
    Widget row(Map<String, double> ratios) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          for (final MapEntry(key: label, value: value) in ratios.entries)
            ratio(label, value),
        ],
      ),
    );
    return [
      const PanelHeading('Screen'),
      PanelGrid(
        children: [
          for (final MapEntry(key: fit, value: icon) in screens.entries)
            PanelAction(
              icon: icon,
              label: fit.label,
              selected: _aspect == null && _fit == fit,
              onTap: () {
                _setPicture(video, fit: fit);
                _notice('Switched to ${fit.label}.');
              },
            ),
        ],
      ),
      const PanelHeading('Standard'),
      row(standardRatios),
      const PanelHeading('Cinema'),
      row(cinemaRatios),
      const Divider(indent: 20, endIndent: 20, height: 28),
      SwitchListTile(
        title: const Text('Remember ratio'),
        subtitle: const Text('Remember ratio for all videos.'),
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
    ];
  }

  /// The queue with drag handles, thumbnails and remove buttons; the
  /// playing video is highlighted.
  Widget _queueList(VideoServices video) {
    final playback = video.playback;
    final entries = playback.queue.entries;
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(bottom: 16),
      itemCount: entries.length,
      onReorderItem: playback.move,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final current = index == playback.queue.index;
        // The library's copy carries the duration shown on the thumbnail.
        final track = video.loadedLibrary?.resolve(entry.track) ?? entry.track;
        final title = track.title;
        return Material(
          key: ValueKey(entry.id),
          color: current ? Colors.white12 : Colors.transparent,
          child: InkWell(
            onTap: () => playback.jumpTo(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(
                        Icons.drag_handle,
                        color: Colors.white70,
                        semanticLabel: 'Reorder',
                      ),
                    ),
                  ),
                  VideoThumbnail(item: track, width: 96),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: current ? Colors.white : Colors.white70,
                        fontWeight: current ? FontWeight.w600 : null,
                      ),
                      semanticsLabel: [
                        title,
                        if (current) 'playing',
                        if (playback.unavailable(entry.id)) 'unavailable',
                      ].join(', '),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove from queue',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: entries.length > 1
                        ? () => playback.removeAt(index)
                        : null,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> _morePage(
    BuildContext context,
    VideoServices video,
    VideoItem item,
  ) {
    final playback = video.playback;
    final store = video.store;
    final settings = store.settings;
    final platform = video.platform;
    final favorite = isVideoFavorite(video, item);
    final library = isLibraryVideo(item);
    final mode = _PlayMode.of(playback);
    Widget level(
      String title,
      IconData icon,
      double value,
      double max,
      ValueChanged<double> onChanged,
      String Function(double) format, {
      int? divisions,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text(title),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
          child: Row(
            children: [
              Icon(icon, size: 22, color: Colors.white70),
              Expanded(
                child: Semantics(
                  label: title,
                  // Steps without tick marks: a plain line, as the
                  // reference shows it.
                  child: SliderTheme(
                    data: SliderTheme.of(
                      context,
                    ).copyWith(tickMarkShape: SliderTickMarkShape.noTickMark),
                    child: Slider(
                      value: value.clamp(0, max),
                      max: max,
                      divisions: divisions,
                      onChanged: onChanged,
                      semanticFormatterCallback: format,
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 36,
                child: Text(format(value), textAlign: TextAlign.end),
              ),
            ],
          ),
        ),
      ],
    );

    return [
      PanelGrid(
        children: [
          PanelAction(
            icon: Icons.music_note_outlined,
            label: 'Audio track',
            onTap: () => _fromPanel(() => showAudioTracks(context)),
          ),
          PanelAction(
            icon: Icons.closed_caption_outlined,
            label: 'Subtitle',
            onTap: () => setState(() => _panel = _Panel.subtitles),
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
          if (platform.android)
            PanelAction(
              icon: Icons.cast_rounded,
              label: 'Cast screen',
              onTap: () => unawaited(
                platform.openCastSettings().then((opened) {
                  if (!opened && mounted) {
                    _notice('This phone has no screen casting settings.');
                  }
                }),
              ),
            ),
          // Nothing from Haven leaves the device.
          if (OnlineFeature.homeNetwork.built &&
              OnlineScope.read(context) != null &&
              !playback.private &&
              castType(item.filename) != null)
            PanelAction(
              icon: Icons.tv_rounded,
              label: 'Cast to TV',
              onTap: () => _fromPanel(() {
                final from = playback.state.position;
                unawaited(playback.pause());
                return openCast(
                  context,
                  reference: item.reference,
                  details: item.details,
                  title: item.title,
                  from: from,
                );
              }),
            ),
          PanelAction(
            icon: Icons.bookmark_border_rounded,
            label: 'Bookmark',
            onTap: () => _fromPanel(() => showBookmarks(context, item)),
          ),
          if (library)
            PanelAction(
              icon: favorite ? Icons.star_rounded : Icons.star_outline_rounded,
              label: 'Favorites',
              selected: favorite,
              toggle: true,
              onTap: () => unawaited(
                setVideoFavorite(context, [item], favorite: !favorite),
              ),
            ),
          if (library)
            PanelAction(
              icon: Icons.playlist_add_rounded,
              label: 'Playlist',
              onTap: () =>
                  _fromPanel(() => addVideosToPlaylist(context, [item])),
            ),
          if (platform.android &&
              item.reference.scheme == 'file' &&
              item.duration != null)
            PanelAction(
              icon: Icons.content_cut,
              label: 'Trim',
              onTap: () => _fromPanel(() => showTrimSheet(context, item)),
            ),
          PanelAction(
            icon: Icons.info_outline_rounded,
            label: 'Information',
            onTap: () => _fromPanel(() => showVideoInfo(context, item)),
          ),
        ],
      ),
      const Divider(indent: 20, endIndent: 20, height: 24),
      const PanelHeading('Play option'),
      PanelGrid(
        children: [
          PanelAction(
            icon: Icons.repeat_rounded,
            label: 'A–B repeat',
            selected: playback.loopA != null && playback.loopB != null,
            onTap: () => _fromPanel(() => showLoopSheet(context)),
          ),
          PanelAction(
            icon: Icons.timer_outlined,
            label: 'Timer',
            selected: playback.sleepTimerActive,
            onTap: () => _fromPanel(() => showSleepSheet(context)),
          ),
          PanelAction(
            icon: Icons.tune_rounded,
            label: 'Adjust picture',
            onTap: () => _fromPanel(() => showAdjustments(context)),
          ),
          if (playback.introSeason case final season?) ...[
            PanelAction(
              icon: Icons.start_rounded,
              label: 'Intro starts here',
              onTap: () {
                unawaited(
                  runVideoAction(
                    context,
                    () =>
                        store.markIntro(season, start: playback.state.position),
                  ),
                );
                _say('Intro start marked for this season');
              },
            ),
            PanelAction(
              icon: Icons.last_page_rounded,
              label: 'Intro ends here',
              onTap: () {
                unawaited(
                  runVideoAction(
                    context,
                    () => store.markIntro(season, end: playback.state.position),
                  ),
                );
                _say('Intro end marked for this season');
              },
            ),
          ],
          if (video.platform.android &&
              playback.item?.reference.scheme == 'file')
            PanelAction(
              icon: Icons.photo_outlined,
              label: 'Use picture as poster',
              onTap: () => unawaited(_usePoster(video)),
            ),
          PanelAction(
            icon: Icons.equalizer_rounded,
            label: 'Equalizer',
            onTap: () => _fromPanel(() => showVideoEqualizer(context)),
          ),
          if (playback.chapters.isNotEmpty)
            PanelAction(
              icon: Icons.list_alt_rounded,
              label: 'Chapters',
              onTap: () => _fromPanel(() => showChapters(context)),
            ),
        ],
      ),
      const Divider(indent: 20, endIndent: 20, height: 24),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
        child: Row(
          children: [
            const Expanded(child: Text('Repeat mode')),
            AnimatedSwitcher(
              duration: overlayMotion(context, 180),
              child: Text(
                mode.label,
                key: ValueKey(mode),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            children: [
              for (final option in _PlayMode.values)
                Expanded(
                  child: Tooltip(
                    message: option.label,
                    child: Semantics(
                      button: true,
                      selected: option == mode,
                      label: option.label,
                      excludeSemantics: true,
                      child: GestureDetector(
                        onTap: () => option.apply(playback),
                        child: AnimatedContainer(
                          duration: overlayMotion(context, 200),
                          height: 44,
                          decoration: BoxDecoration(
                            color: option == mode
                                ? portaAccentOnDark(context)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: Icon(
                            option.icon,
                            size: 22,
                            color: option == mode
                                ? const Color(0xFF241308)
                                : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      const Divider(indent: 20, endIndent: 20, height: 28),
      if (platform.android)
        level(
          'Brightness',
          Icons.brightness_6_outlined,
          _brightnessNow ?? 0.5,
          1,
          (value) {
            final next = value.clamp(0.01, 1.0);
            setState(() => _brightnessNow = next);
            _brightnessChanged = true;
            unawaited(platform.setBrightness(next));
          },
          (value) => '${(value * 100).round()}',
        ),
      if (_volumeNow case (final value, final max))
        level(
          'Volume',
          Icons.volume_up_outlined,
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
          'Volume',
          Icons.volume_up_outlined,
          playback.volume,
          100,
          (next) => unawaited(playback.setVolume(next)),
          (value) => '${value.round()}',
        ),
      const Divider(indent: 20, endIndent: 20, height: 28),
      const PanelHeading('Decoder'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 10,
          children: [
            for (final (label, hardware) in const [
              ('HW decoder', true),
              ('SW decoder', false),
            ])
              SizedBox(
                width: 120,
                height: 40,
                child: _pill(
                  label,
                  selected:
                      (settings.decoder != DecoderMode.software) == hardware,
                  onTap: () => store.updateSettings({
                    'decoder': hardware
                        ? (settings.decoder == DecoderMode.software
                              ? DecoderMode.automatic.name
                              : settings.decoder.name)
                        : DecoderMode.software.name,
                  }),
                ),
              ),
          ],
        ),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: Text(
          'Used from the next video.',
          style: TextStyle(fontSize: 12, color: Colors.white60),
        ),
      ),
      const PanelHeading('Custom'),
      CheckboxListTile(
        controlAffinity: ListTileControlAffinity.leading,
        title: const Text('Screenshot'),
        subtitle: const Text('Show the screenshot button on the player.'),
        value: settings.screenshotButton,
        onChanged: (on) =>
            store.updateSettings({'screenshotButton': on ?? true}),
      ),
      const Divider(indent: 20, endIndent: 20, height: 24),
      PanelGrid(
        children: [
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
          if (canShareFiles)
            PanelAction(
              icon: Icons.share_outlined,
              label: 'Share',
              onTap: () async {
                _closePanel();
                if (!await shareFiles([item.reference]) && mounted) {
                  _notice('This video could not be shared.');
                }
              },
            ),
          PanelAction(
            icon: Icons.monitor_heart_outlined,
            label: 'Diagnostics',
            onTap: () => _fromPanel(() => showDiagnostics(context)),
          ),
        ],
      ),
    ];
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

/// Says what plays next and when, with a way to stop it.
class _UpNextCard extends StatelessWidget {
  const _UpNextCard({required this.playback, required this.onCancel});

  final VideoPlayback playback;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 320),
    child: Card(
      color: const Color(0xE6202020),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Next in ${playback.countdown} s',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
            Text(
              playback.upNext!.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                TextButton(onPressed: onCancel, child: const Text('Cancel')),
                TextButton(
                  onPressed: () => unawaited(playback.playUpNext()),
                  child: const Text('Play now'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
