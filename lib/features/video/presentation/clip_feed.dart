import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../files/file_action_list.dart';
import '../../files/file_actions.dart' show shareOrSay;
import '../../files/file_operations.dart';
import '../../files/file_sharing.dart';
import '../../media/playback_session.dart' show PlaybackStatus;
import '../data/video_store.dart';
import '../domain/video_item.dart';
import '../playback/video_playback.dart';
import '../video_services.dart';
import 'clip_cover.dart';
import 'video_common.dart';
import 'video_list_view.dart';
import 'video_player_screen.dart';
import 'video_sheets.dart' show speedShort;
import '../../../shared/messages.dart';
import '../../../shared/porta_motion.dart';

/// Opens [clips] full screen at [index].
Future<void> openClips(
  BuildContext context,
  List<VideoItem> clips,
  int index,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => ClipFeedScreen(clips: clips, index: index),
  ),
);

/// Clips one swipe apart, each repeating until the next. PORTA's one video
/// player shows them all, so a clip's thumbnail stands in until its first
/// frame is ready.
class ClipFeedScreen extends StatefulWidget {
  const ClipFeedScreen({super.key, required this.clips, this.index = 0});

  final List<VideoItem> clips;
  final int index;

  @override
  State<ClipFeedScreen> createState() => _ClipFeedScreenState();
}

class _ClipFeedScreenState extends State<ClipFeedScreen> {
  late final _clips = [...widget.clips];
  late int _index = widget.index;
  late final _pages = PageController(initialPage: _index);
  late VideoPlayback _playback;

  /// The clip this screen started last.
  Uri? _started;
  double? _dragging;
  double? _rateBefore;

  VideoItem get _clip => _clips[_index];
  bool get _mine => _started != null && _playback.item?.reference == _started;

  /// Whether the clip in view is the one playing. Not so during a swipe: the
  /// old one plays on until the new page has come to rest.
  bool get _here => _mine && _started == _clip.reference;

  /// Set once the clip in view has ended and the feed has moved on.
  bool _passed = false;
  VideoStore? _store;

  VideoSettings get _settings => _store!.settings;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _playback.useClipSound(
        muted: _settings.clipMuted,
        speed: _settings.clipSpeed,
      );
      if (mounted) _start();
    });
  }

  /// The clip last opened ahead, so each is asked for once.
  Uri? _ahead;

  /// The way the feed was last moved: 1 onwards, -1 back.
  int _towards = 1;

  /// Once the clip in view plays, its neighbour that way is opened behind it,
  /// or the other one at an end of the feed.
  void _openAhead() {
    var next = _index + _towards;
    if (next < 0 || next >= _clips.length) next = _index - _towards;
    if (!_here ||
        _playback.status != PlaybackStatus.ready ||
        next < 0 ||
        next >= _clips.length ||
        _ahead == _clips[next].reference) {
      return;
    }
    _ahead = _clips[next].reference;
    unawaited(_playback.prepare(_clips[next]));
  }

  /// With auto-advance, a clip that ends goes on to the next one.
  void _followEnd() {
    _openAhead();
    if (!_here || !_playback.ended) {
      _passed = false;
    } else if (!_passed && _settings.clipAutoNext) {
      _passed = true;
      _step(1);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final video = VideoScope.of(context);
    if (_store == null) video.playback.addListener(_followEnd);
    _playback = video.playback;
    _store = video.store;
  }

  @override
  void dispose() {
    _endFast();
    _playback.removeListener(_followEnd);
    _stop();
    final playback = _playback;
    // After this frame, like the stop: restoring tells listeners.
    scheduleMicrotask(() => unawaited(playback.leaveClips()));
    _pages.dispose();
    super.dispose();
  }

  void _start() {
    if (_here) return;
    _started = _clip.reference;
    unawaited(
      _playback.playItems(
        [_clip],
        startAt: Duration.zero,
        casual: true,
        loop: !_settings.clipAutoNext,
      ),
    );
  }

  /// Runs after this frame: stopping tells listeners, which may be building.
  void _stop() {
    if (!_mine) return;
    final playback = _playback;
    final reference = _started;
    scheduleMicrotask(() {
      if (playback.item?.reference == reference) unawaited(playback.stop());
    });
  }

  void _show(int index) {
    _endFast();
    if (index != _index) _towards = index > _index ? 1 : -1;
    setState(() {
      _index = index;
      _dragging = null;
    });
  }

  /// Opening a video takes a moment, which would show as a stutter in the
  /// swipe, so it waits until the page is at rest. The clip opened ahead
  /// costs nothing to start, so it starts once the page is nearly there and
  /// no finger is holding it: the last of the glide is long.
  bool _onScroll(ScrollNotification scroll) {
    if (scroll.depth != 0) return false;
    if (scroll is ScrollEndNotification) {
      _start();
    } else if (scroll is ScrollUpdateNotification &&
        scroll.dragDetails == null &&
        _ahead == _clip.reference) {
      final page = _pages.page;
      if (page != null && (page - _index).abs() < 0.1) _start();
    }
    return false;
  }

  void _step(int by) {
    final next = _index + by;
    if (next < 0 || next >= _clips.length) return;
    unawaited(
      _pages.animateToPage(
        next,
        duration: PortaMotion.standard,
        curve: PortaMotion.enter,
      ),
    );
  }

  /// Goes on without a clip that was deleted, moved or taken out of Clips.
  void _leave(VideoItem clip) {
    if (!mounted) return;
    if (_clips.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _clips.remove(clip);
      if (_index >= _clips.length) _index = _clips.length - 1;
    });
    _start();
  }

  void _toggle() {
    if (_here) {
      unawaited(_playback.togglePlay());
    } else {
      _started = null;
      _start();
    }
  }

  // Holding plays faster, as in the player ------------------------------------

  void _fast() {
    final settings = VideoScope.of(context).store.settings;
    if (!_here || !_playback.playing || !settings.longPressSpeedUp) return;
    if (settings.longPressVibrate) unawaited(HapticFeedback.mediumImpact());
    setState(() => _rateBefore = _playback.rate);
    unawaited(_playback.setRate(settings.longPressSpeed, remember: false));
  }

  void _endFast() {
    final before = _rateBefore;
    if (before == null) return;
    _rateBefore = null;
    final playback = _playback;
    scheduleMicrotask(
      () => unawaited(playback.setRate(before, remember: false)),
    );
  }

  // Actions ---------------------------------------------------------------------

  /// The file actions that have no button of their own beside the clip.
  FileActions _fileActions(VideoItem clip) {
    final actions = videoFileActions(context, [
      clip,
    ], onMoved: (from, to) => _moved(clip, to.reference));
    for (final shown in const [
      FileAction.favorite,
      FileAction.unfavorite,
      FileAction.share,
      FileAction.delete,
    ]) {
      actions.remove(shown);
    }
    if (actions[FileAction.haven] case final move?) {
      actions[FileAction.haven] = () async {
        final moved = await move();
        if (moved) _leave(clip);
        return moved;
      };
    }
    return actions;
  }

  /// The clip has a new name or folder and plays on. PORTA's player already
  /// knows it by its new place.
  void _moved(VideoItem clip, Uri to) {
    final at = _clips.indexOf(clip);
    if (!mounted || at < 0) return;
    setState(() {
      _clips[at] = clip.movedTo(to);
      if (_started == clip.reference) _started = to;
    });
  }

  Future<void> _delete(VideoItem clip) async {
    if (await deleteVideos(context, [clip])) _leave(clip);
  }

  void _more(VideoItem clip) {
    final video = VideoScope.of(context);
    unawaited(
      showVideoSheet<void>(
        context,
        title: clip.title,
        children: (sheet) {
          Widget row(IconData icon, String title, VoidCallback action) =>
              ListTile(
                leading: Icon(icon),
                title: Text(title),
                onTap: () {
                  Navigator.pop(sheet);
                  action();
                },
              );
          return [
            row(Icons.open_in_full, 'Open in player', () {
              unawaited(_playback.watchFully());
              unawaited(openVideoPlayer(context));
            }),
            row(
              _playback.muted ? Icons.volume_up : Icons.volume_off,
              _playback.muted ? 'Sound on' : 'Mute',
              () {
                final muted = !_playback.muted;
                unawaited(_playback.toggleMute());
                _remember({'clipMuted': muted});
              },
            ),
            row(Icons.speed, 'Speed ${speedShort(_settings.clipSpeed)}', () {
              const speeds = [1.0, 1.25, 1.5, 2.0];
              final next =
                  speeds[(speeds.indexOf(_settings.clipSpeed) + 1) %
                      speeds.length];
              unawaited(_playback.setRate(next, remember: false));
              _remember({'clipSpeed': next});
            }),
            row(
              _settings.clipAutoNext ? Icons.repeat_one : Icons.skip_next,
              _settings.clipAutoNext
                  ? 'Repeat each clip'
                  : 'Play the next clip automatically',
              () {
                final auto = !_settings.clipAutoNext;
                unawaited(_playback.setLooping(!auto));
                _remember({'clipAutoNext': auto});
              },
            ),
            row(Icons.swipe_vertical_outlined, 'Not a clip', () {
              video.store.setClip(clip.reference, false);
              showMessage(context, 'Taken out of Clips. It stays in Videos.');
              _leave(clip);
            }),
            ...fileActionTiles(
              sheet,
              _fileActions(clip),
              notes: {FileAction.locate: ?clip.folder},
              close: () => Navigator.pop(sheet),
            ),
          ];
        },
      ),
    );
  }

  // Building --------------------------------------------------------------------

  void _remember(Map<String, Object?> changes) =>
      unawaited(runVideoAction(context, () => _store!.updateSettings(changes)));

  Widget _picture(VideoItem clip) {
    final surface = _playback.session?.surface;
    final playing = _mine && _started == clip.reference && surface != null;
    final settings = VideoScope.of(context).store.settings;
    // A frame has been drawn once time has moved.
    final drawn =
        playing &&
        _playback.status != PlaybackStatus.loading &&
        // An ended video has no picture left, so its cover returns.
        _playback.status != PlaybackStatus.ended &&
        _playback.state.position > Duration.zero;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (playing)
          Video(
            key: ObjectKey(surface),
            controller: surface,
            controls: NoVideoControls,
            fill: Colors.black,
            wakelock: settings.keepScreenOn,
            pauseUponEnteringBackgroundMode: false,
            resumeUponEnteringForegroundMode: false,
            subtitleViewConfiguration: const SubtitleViewConfiguration(
              visible: false,
            ),
          ),
        if (!drawn)
          ColoredBox(
            color: Colors.black,
            child: ClipCover(clip: clip, fit: BoxFit.contain, dark: true),
          ),
      ],
    );
  }

  Widget _page(int index) {
    final clip = _clips[index];
    return ListenableBuilder(
      listenable: _playback,
      builder: (context, _) {
        final mine = _mine && _started == clip.reference;
        final failed =
            mine &&
            (_playback.status == PlaybackStatus.failed ||
                _playback.session == null && _playback.message != null);
        final paused =
            mine &&
            !failed &&
            !_playback.loading &&
            !_playback.playing &&
            // Not in the moment between opening and playing.
            _playback.state.position > Duration.zero;
        return Semantics(
          label: clip.title,
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            onLongPressStart: (_) => _fast(),
            onLongPressEnd: (_) => setState(_endFast),
            onLongPressCancel: _endFast,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _picture(clip),
                if (failed)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(48),
                      child: Text(
                        _playback.message ?? 'This video format is not supported on this device.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else if (paused)
                  const Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x88000000),
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: Icon(Icons.play_arrow, size: 52),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _side(VideoItem clip) {
    final video = VideoScope.of(context);
    Widget button(String label, IconData icon, VoidCallback onPressed) =>
        IconButton(
          tooltip: label,
          iconSize: 30,
          icon: Icon(icon, shadows: _shadows),
          onPressed: onPressed,
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListenableBuilder(
          listenable: video.localLibrary ?? video.store,
          builder: (context, _) {
            final marked = isVideoFavorite(video, clip);
            return button(
              marked ? 'Remove from Favorites' : 'Add to Favorites',
              marked ? Icons.star_rounded : Icons.star_outline_rounded,
              () => unawaited(
                setVideoFavorite(context, [clip], favorite: !marked),
              ),
            );
          },
        ),
        if (canShareFiles)
          button(
            'Share',
            Icons.share_outlined,
            () => unawaited(shareOrSay(context, [clip.reference])),
          ),
        if (FileOperations.canModify(clip.reference))
          button(
            'Delete…',
            Icons.delete_outline,
            () => unawaited(_delete(clip)),
          ),
        button('More options', Icons.more_horiz, () => _more(clip)),
      ],
    );
  }

  Widget _timeline() => ListenableBuilder(
    listenable: _playback,
    builder: (context, _) {
      final total = _here
          ? _playback.state.duration.inMilliseconds.toDouble()
          : 0.0;
      final at =
          _dragging ?? _playback.state.position.inMilliseconds.toDouble();
      return SizedBox(
        height: 28,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: _dragging == null ? 2 : 6,
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: _dragging == null ? 0 : 8,
            ),
            overlayShape: SliderComponentShape.noOverlay,
          ),
          child: Slider(
            max: total <= 0 ? 1 : total,
            value: total <= 0 ? 0 : at.clamp(0, total),
            semanticFormatterCallback: (value) =>
                videoTime(Duration(milliseconds: value.round())),
            onChanged: total <= 0
                ? null
                : (value) => setState(() => _dragging = value),
            onChangeEnd: (value) {
              setState(() => _dragging = null);
              unawaited(_playback.seek(Duration(milliseconds: value.round())));
            },
          ),
        ),
      );
    },
  );

  static const _shadows = [Shadow(blurRadius: 6)];

  @override
  Widget build(BuildContext context) {
    final clip = _clip;
    // Picture-in-picture leaves room for the picture only.
    final tiny = MediaQuery.sizeOf(context).shortestSide < 200;
    return AnnotatedRegion(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: ThemeData.dark(useMaterial3: true).copyWith(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Theme.of(context).colorScheme.primary,
            brightness: Brightness.dark,
          ),
        ),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _step(1),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _step(-1),
            const SingleActivator(LogicalKeyboardKey.space): _toggle,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                fit: StackFit.expand,
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: _onScroll,
                    child: PageView.builder(
                      controller: _pages,
                      scrollDirection: _settings.clipsUp
                          ? Axis.vertical
                          : Axis.horizontal,
                      itemCount: _clips.length,
                      onPageChanged: _show,
                      itemBuilder: (_, index) => KeyedSubtree(
                        key: ValueKey(_clips[index].reference),
                        child: _page(index),
                      ),
                    ),
                  ),
                  if (!tiny)
                    SafeArea(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const Align(
                            alignment: Alignment.topLeft,
                            child: BackButton(),
                          ),
                          if (_rateBefore != null)
                            Align(
                              alignment: Alignment.topCenter,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 14),
                                child: Text(
                                  '${VideoScope.of(context).store.settings.longPressSpeed}×',
                                  style: const TextStyle(shadows: _shadows),
                                ),
                              ),
                            ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Expanded(
                                      child: IgnorePointer(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            0,
                                            8,
                                            8,
                                          ),
                                          child: Text(
                                            clip.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              shadows: _shadows,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    _side(clip),
                                    const SizedBox(width: 4),
                                  ],
                                ),
                                _timeline(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
