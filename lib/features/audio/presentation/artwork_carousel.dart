import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';

/// Visual overlay badge shown briefly when double-tapping cover zones.
@immutable
class _CoverFeedback {
  const _CoverFeedback({
    required this.icon,
    required this.alignment,
    this.label,
  });

  final IconData icon;
  final Alignment alignment;
  final String? label;
}

/// Interactive Now Playing album cover supporting double-tap zone seeking/play
/// and smooth finger-following horizontal cover transitions between tracks.
class ArtworkCarousel extends StatefulWidget {
  const ArtworkCarousel({
    super.key,
    required this.track,
    required this.previousTrack,
    required this.previousIndex,
    required this.nextTrack,
    required this.size,
    required this.dark,
    required this.clipToCard,
    required this.controller,
    required this.skipBack,
    required this.skipForward,
    this.radius = 28,
    this.visibleFraction = 1,
    this.decodeScale = 1,
    this.onTap,
    this.fade = 0,
  });

  /// How much the picture's bottom edge fades out (0 none, 1 completely), so a
  /// tall cover melts into the background instead of ending in a hard edge.
  final double fade;

  /// Corner radius of the cover; goes to 0 as the cover fills the screen.
  final double radius;

  /// How much of the square's width is on screen (1 for the whole cover; less
  /// when it is scaled past the screen's edges), so the double-tap zones are
  /// the thirds of what the listener can see.
  final double visibleFraction;

  /// See [AudioArtwork.decodeScale].
  final double decodeScale;

  /// A plain tap on the cover, reported the moment the finger lifts rather
  /// than after the double-tap window.
  final VoidCallback? onTap;

  final AudioTrack track;
  final AudioTrack? previousTrack;
  final int? previousIndex;
  final AudioTrack? nextTrack;
  final double size;
  final bool dark;
  final bool clipToCard;
  final AudioController controller;
  final Duration skipBack;
  final Duration skipForward;

  @override
  State<ArtworkCarousel> createState() => ArtworkCarouselState();
}

class ArtworkCarouselState extends State<ArtworkCarousel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slideAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(() => setState(() {}));

  double _dragPx = 0;
  double _animStartPx = 0;
  double _animEndPx = 0;
  bool _animating = false;
  AudioTrack? _outgoingTrack;
  AudioTrack? _incomingTrack;
  AudioTrack? _pendingTargetTrack;

  late Uri _lastTrackRef;
  late int _lastQueueIndex;

  Offset? _doubleTapPos;
  Offset? _tapDown;
  Duration? _tapDownAt;
  _CoverFeedback? _feedback;
  Timer? _feedbackTimer;
  DateTime _lastSeekTap = DateTime.fromMillisecondsSinceEpoch(0);
  int _seekTapSeconds = 0;

  double get _step => widget.size + 24;

  @override
  void initState() {
    super.initState();
    _lastTrackRef = widget.track.reference;
    _lastQueueIndex = widget.controller.queue.index;
  }

  @override
  void didUpdateWidget(covariant ArtworkCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_pendingTargetTrack != null &&
        widget.track.reference == _pendingTargetTrack!.reference) {
      _pendingTargetTrack = null;
    }
    final newIndex = widget.controller.queue.index;
    final len = widget.controller.queue.length;
    if (!_animating &&
        (widget.track.reference != _lastTrackRef ||
            newIndex != _lastQueueIndex)) {
      _pendingTargetTrack = null;
      final oldIndex = _lastQueueIndex;
      _lastTrackRef = widget.track.reference;
      _lastQueueIndex = newIndex;
      if (oldWidget.track.reference != widget.track.reference &&
          len > 0 &&
          !MediaQuery.disableAnimationsOf(context)) {
        final forwardWrap = oldIndex == len - 1 && newIndex == 0;
        final backwardWrap = oldIndex == 0 && newIndex == len - 1;
        final forward = forwardWrap || (!backwardWrap && newIndex > oldIndex);
        _runSlideAnimation(
          outgoing: oldWidget.track,
          incoming: widget.track,
          startPx: 0,
          endPx: forward ? -_step : _step,
          duration: const Duration(milliseconds: 240),
        );
      }
    }
  }

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    _slideAnim.dispose();
    super.dispose();
  }

  void _runSlideAnimation({
    required AudioTrack? outgoing,
    required AudioTrack? incoming,
    required double startPx,
    required double endPx,
    required Duration duration,
  }) {
    _slideAnim.stop();
    setState(() {
      _outgoingTrack = outgoing;
      _incomingTrack = incoming;
      _animStartPx = startPx;
      _animEndPx = endPx;
      _animating = true;
    });
    _slideAnim.value = 0;
    _slideAnim
        .animateTo(1.0, duration: duration, curve: Curves.easeOutCubic)
        .whenCompleteOrCancel(() {
          if (!mounted) return;
          setState(() {
            _animating = false;
            _dragPx = 0;
            _outgoingTrack = null;
            _incomingTrack = null;
          });
        });
  }

  void _onDragStart(DragStartDetails details) {
    _pendingTargetTrack = null;
    if (_animating) {
      _slideAnim.stop();
      setState(() {
        _animating = false;
        _outgoingTrack = null;
        _incomingTrack = null;
        _dragPx = 0;
      });
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final next = _dragPx + details.delta.dx;
    if (next > 0 && widget.previousTrack == null) {
      _dragPx = (_dragPx + details.delta.dx * 0.28).clamp(0.0, 52.0);
    } else if (next < 0 && widget.nextTrack == null) {
      _dragPx = (_dragPx + details.delta.dx * 0.28).clamp(-52.0, 0.0);
    } else {
      _dragPx = next.clamp(-_step, _step);
    }
    setState(() {});
  }

  void _onDragEnd(DragEndDetails details) {
    final vx = details.primaryVelocity ?? 0;
    final threshold = widget.size * 0.26;
    final commitNext =
        widget.nextTrack != null && (vx < -360 || _dragPx <= -threshold);
    final commitPrev =
        widget.previousTrack != null &&
        widget.previousIndex != null &&
        (vx > 360 || _dragPx >= threshold);

    if (commitNext) {
      final target = widget.nextTrack!;
      final nextIndex = widget.controller.queue.manualNext;
      _lastTrackRef = target.reference;
      if (nextIndex != null) _lastQueueIndex = nextIndex;
      _pendingTargetTrack = target;
      unawaited(widget.controller.next());
      final remaining = ((_step + _dragPx) / _step).clamp(0.1, 1.0);
      _runSlideAnimation(
        outgoing: widget.track,
        incoming: target,
        startPx: _dragPx,
        endPx: -_step,
        duration: Duration(
          milliseconds: (remaining * 240).round().clamp(110, 240),
        ),
      );
      return;
    }

    if (commitPrev) {
      final target = widget.previousTrack!;
      final prevIndex = widget.previousIndex!;
      _lastTrackRef = target.reference;
      _lastQueueIndex = prevIndex;
      _pendingTargetTrack = target;
      unawaited(widget.controller.jumpTo(prevIndex));
      final remaining = ((_step - _dragPx) / _step).clamp(0.1, 1.0);
      _runSlideAnimation(
        outgoing: widget.track,
        incoming: target,
        startPx: _dragPx,
        endPx: _step,
        duration: Duration(
          milliseconds: (remaining * 240).round().clamp(110, 240),
        ),
      );
      return;
    }

    if (_dragPx != 0) {
      _runSlideAnimation(
        outgoing: widget.track,
        incoming: null,
        startPx: _dragPx,
        endPx: 0,
        duration: const Duration(milliseconds: 200),
      );
    }
  }

  void _onDragCancel() => _onDragEnd(DragEndDetails());

  void _onDoubleTap() {
    // Zones are the thirds of the visible part of the cover.
    final visible = widget.size * widget.visibleFraction;
    final x =
        ((_doubleTapPos?.dx ?? widget.size / 2) - (widget.size - visible) / 2) /
        visible;
    if (x < 1 / 3) {
      _triggerSeek(forward: false);
      return;
    }
    if (x >= 2 / 3) {
      _triggerSeek(forward: true);
      return;
    }
    final willPlay = !widget.controller.playing;
    unawaited(widget.controller.togglePlay());
    _showFeedback(
      _CoverFeedback(
        icon: willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded,
        alignment: Alignment.center,
      ),
    );
  }

  void _triggerSeek({required bool forward}) {
    final step = forward
        ? widget.skipForward.inSeconds
        : -widget.skipBack.inSeconds;
    final now = DateTime.now();
    final continuing =
        now.difference(_lastSeekTap) < const Duration(milliseconds: 1200) &&
        _seekTapSeconds.sign == step.sign;
    _seekTapSeconds = continuing ? _seekTapSeconds + step : step;
    _lastSeekTap = now;
    unawaited(widget.controller.seekBy(Duration(seconds: step)));
    _showFeedback(
      _CoverFeedback(
        icon: forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
        alignment: forward ? Alignment.centerRight : Alignment.centerLeft,
        label: '${_seekTapSeconds > 0 ? '+' : '−'}${_seekTapSeconds.abs()} s',
      ),
    );
  }

  void _showFeedback(_CoverFeedback feedback) {
    _feedbackTimer?.cancel();
    setState(() => _feedback = feedback);
    _feedbackTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  Widget _coverCard(AudioTrack cardTrack, double offsetPx) {
    final scale = 1.0 - (offsetPx.abs() / _step * 0.05).clamp(0.0, 0.05);
    return KeyedSubtree(
      key: ValueKey(cardTrack.reference),
      child: Transform.translate(
        offset: Offset(offsetPx, 0),
        child: Transform.scale(
          scale: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              // A neutral contact shadow; the cover carries its own depth
              // instead of glowing in the accent colour.
              boxShadow: [
                BoxShadow(
                  // Gone as the cover grows tall: under the fading picture
                  // it would show as a dark band ending in a hard line.
                  color: Colors.black.withValues(
                    alpha: (widget.dark ? 0.62 : 0.28) * (1 - widget.fade),
                  ),
                  blurRadius: 30,
                  offset: const Offset(0, 16),
                  spreadRadius: -12,
                ),
              ],
            ),
            // The mask is on the picture only, not on the card's shadow.
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                // Starts early and eases out, so there is no visible edge.
                colors: [
                  Colors.white,
                  Colors.white,
                  Colors.white.withValues(alpha: 1 - widget.fade * 0.35),
                  Colors.white.withValues(alpha: 1 - widget.fade * 0.75),
                  Colors.white.withValues(alpha: 1 - widget.fade),
                ],
                stops: const [0, 0.42, 0.66, 0.86, 1],
              ).createShader(bounds),
              child: AudioArtwork(
                key: ValueKey(cardTrack.reference),
                track: cardTrack,
                size: widget.size,
                radius: widget.radius,
                decodeScale: widget.decodeScale,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final offsetPx = _animating
        ? ui.lerpDouble(
            _animStartPx,
            _animEndPx,
            Curves.easeOutCubic.transform(_slideAnim.value),
          )!
        : _dragPx;

    final activeTrack = _pendingTargetTrack ?? widget.track;
    final cards = <Widget>[];
    if (_animating && _incomingTrack != null && _outgoingTrack != null) {
      final incomingOffset = _animEndPx < 0
          ? offsetPx + _step
          : offsetPx - _step;
      cards.add(_coverCard(_outgoingTrack!, offsetPx));
      cards.add(_coverCard(_incomingTrack!, incomingOffset));
    } else {
      final primary = _outgoingTrack ?? activeTrack;
      if (offsetPx > 0 && widget.previousTrack != null) {
        cards.add(_coverCard(widget.previousTrack!, offsetPx - _step));
      } else if (offsetPx < 0 && widget.nextTrack != null) {
        cards.add(_coverCard(widget.nextTrack!, offsetPx + _step));
      }
      cards.add(_coverCard(primary, offsetPx));
    }

    return Semantics(
      label: 'Album artwork. Double-tap left or right to seek, center to play or pause, swipe left or right to change track.',
      child: SizedBox.square(
        dimension: widget.size,
        // A raw pointer listener rather than onTap: a tap recognizer that
        // shares the cover with a double-tap one only answers after the
        // double-tap window, which would make the cover feel slow.
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            _tapDown = event.position;
            _tapDownAt = event.timeStamp;
          },
          onPointerUp: (event) {
            final down = _tapDown;
            final at = _tapDownAt;
            _tapDown = null;
            if (down == null || at == null) return;
            if ((event.position - down).distance < 16 &&
                event.timeStamp - at < const Duration(milliseconds: 350)) {
              widget.onTap?.call();
            }
          },
          onPointerCancel: (_) => _tapDown = null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTapDown: (details) => _doubleTapPos = details.localPosition,
            onDoubleTap: _onDoubleTap,
            onHorizontalDragStart: _onDragStart,
            onHorizontalDragUpdate: _onDragUpdate,
            onHorizontalDragEnd: _onDragEnd,
            onHorizontalDragCancel: _onDragCancel,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: widget.clipToCard ? Clip.hardEdge : Clip.none,
              children: [
                ...cards,
                if (_feedback case final fb?)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(28),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Align(
                            alignment: fb.alignment,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.56),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: fb.label == null
                                  ? Icon(fb.icon, color: Colors.white, size: 32)
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          fb.icon,
                                          color: Colors.white,
                                          size: 20,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          fb.label!,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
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
      ),
    );
  }
}
