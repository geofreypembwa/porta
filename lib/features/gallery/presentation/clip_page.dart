import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../media/playback_session.dart' show PlaybackStatus;
import '../../video/domain/video_item.dart';
import '../../video/playback/video_playback.dart';
import '../../video/presentation/clip_cover.dart';
import '../../video/presentation/video_player_screen.dart';
import '../../video/video_services.dart';

/// A clip among the photos of the viewer. It plays in place with PORTA's one
/// video player, so music pauses as it does for any video, and it stops when
/// another page is shown or the viewer closes.
class ClipPage extends StatefulWidget {
  const ClipPage({
    super.key,
    required this.clip,
    required this.current,
    required this.controls,
    required this.onTap,
    this.autoplay = false,
  });

  final VideoItem clip;
  final bool current;

  /// Whether the viewer's bars are shown.
  final bool controls;
  final VoidCallback onTap;

  /// Starts at once: the clip itself was tapped, not swiped to.
  final bool autoplay;

  @override
  State<ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<ClipPage> {
  late VideoPlayback _playback;
  bool _started = false;
  double? _dragging;

  bool get _mine =>
      _started && _playback.item?.reference == widget.clip.reference;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playback = VideoScope.of(context).playback;
  }

  @override
  void initState() {
    super.initState();
    if (widget.autoplay && widget.current) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.current) _play();
      });
    }
  }

  @override
  void didUpdateWidget(ClipPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current && !widget.current) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  /// Runs after this frame: stopping tells listeners, which may be building.
  void _stop() {
    if (!_mine) return;
    _started = false;
    final playback = _playback;
    final reference = widget.clip.reference;
    scheduleMicrotask(() {
      if (playback.item?.reference == reference) unawaited(playback.stop());
    });
  }

  void _play() {
    if (_mine) {
      unawaited(_playback.togglePlay());
      return;
    }
    setState(() => _started = true);
    // From the start: a clip is short, and nothing is asked about resuming.
    unawaited(
      _playback.playItems([widget.clip], startAt: Duration.zero, casual: true),
    );
  }

  Widget _picture() {
    final surface = _playback.session?.surface;
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipCover(clip: widget.clip, fit: BoxFit.contain),
        if (_mine &&
            surface != null &&
            _playback.status != PlaybackStatus.loading)
          Video(
            key: ObjectKey(surface),
            controller: surface,
            controls: NoVideoControls,
            pauseUponEnteringBackgroundMode: false,
            resumeUponEnteringForegroundMode: false,
            subtitleViewConfiguration: const SubtitleViewConfiguration(
              visible: false,
            ),
          ),
      ],
    );
  }

  Widget _timeBar() {
    final state = _playback.state;
    final total = state.duration.inMilliseconds;
    final at = _dragging ?? state.position.inMilliseconds.toDouble();
    return Row(
      children: [
        IconButton(
          tooltip: _playback.playing ? 'Pause' : 'Play',
          icon: Icon(_playback.playing ? Icons.pause : Icons.play_arrow),
          onPressed: _play,
        ),
        Expanded(
          child: Slider(
            value: total <= 0 ? 0 : at.clamp(0, total).toDouble(),
            max: total <= 0 ? 1 : total.toDouble(),
            semanticFormatterCallback: (value) =>
                clipTime(Duration(milliseconds: value.round())),
            onChanged: total <= 0
                ? null
                : (value) => setState(() => _dragging = value),
            onChangeEnd: (value) {
              setState(() => _dragging = null);
              unawaited(_playback.seek(Duration(milliseconds: value.round())));
            },
          ),
        ),
        Text(
          '${clipTime(Duration(milliseconds: at.round()))} / '
          '${clipTime(state.duration)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        IconButton(
          tooltip: _playback.muted ? 'Sound on' : 'Mute',
          icon: Icon(_playback.muted ? Icons.volume_off : Icons.volume_up),
          onPressed: () => unawaited(_playback.toggleMute()),
        ),
        IconButton(
          tooltip: 'Open in player',
          icon: const Icon(Icons.open_in_full),
          onPressed: () {
            unawaited(_playback.watchFully());
            unawaited(openVideoPlayer(context));
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _playback,
    builder: (context, _) {
      final mine = _mine;
      final failed =
          mine &&
          (_playback.status == PlaybackStatus.failed ||
              _playback.session == null && _playback.message != null);
      final loading = mine && !failed && _playback.loading;
      final showPlay =
          !loading &&
          !failed &&
          (!mine || _playback.ended || !_playback.playing);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              image: true,
              label: widget.clip.filename,
              child: _picture(),
            ),
            if (loading) const Center(child: CircularProgressIndicator()),
            if (failed)
              Center(
                child: Container(
                  margin: const EdgeInsets.all(24),
                  padding: const EdgeInsets.all(16),
                  color: const Color(0xCC000000),
                  child: Text(
                    _playback.message ??
                        'This video format is not supported on this device.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            if (showPlay)
              Center(
                child: IconButton.filled(
                  tooltip: 'Play clip',
                  iconSize: 44,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xAA000000),
                    foregroundColor: Colors.white,
                  ),
                  icon: Icon(
                    mine && _playback.ended ? Icons.replay : Icons.play_arrow,
                  ),
                  onPressed: _play,
                ),
              ),
            if (mine && !failed && widget.controls)
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  top: false,
                  // Clear of the viewer's own row of buttons.
                  minimum: const EdgeInsets.only(bottom: 4),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 48),
                    child: Material(
                      color: const Color(0xCC000000),
                      // A slider would otherwise take all the height it can.
                      child: SizedBox(height: 48, child: _timeBar()),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
