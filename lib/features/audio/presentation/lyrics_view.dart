import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/lyrics.dart';
import '../playback/audio_controller.dart';

/// The lyrics themselves, shared by the Now Playing sheet and the full page.
///
/// - Synced lines follow the song: the current line is kept near the upper
///   third, and the list keeps following until the listener scrolls it away
///   (a "Current line" button then brings it back).
/// - The current line is bright and a sweep runs across it as it is sung; the
///   lines around it fade, and blur a little more the further they are.
/// - Tapping a synced line plays from it.
/// - Plain (unsynced) lyrics are just readable text.
class SyncedLyricsView extends StatefulWidget {
  const SyncedLyricsView({
    super.key,
    required this.lyrics,
    required this.controller,
    required this.playingThis,
    required this.timing,
    this.scale = 1,
    this.centered = false,
    this.scrollController,
    this.physics,
    this.padding = const EdgeInsets.fromLTRB(24, 8, 24, 0),
    this.blur = true,
    this.sweep = true,
    this.autoFollow = true,
    this.tapToSeek = true,
    this.spacing = 1,
  });

  final Lyrics lyrics;
  final AudioController controller;

  /// Whether the track these lyrics belong to is the one playing: only then
  /// do they follow the position or seek.
  final bool playingThis;

  /// How this song's lyric times line up with its audio.
  final LyricsTiming timing;
  final double scale;
  final bool centered;
  final ScrollController? scrollController;
  final ScrollPhysics? physics;
  final EdgeInsets padding;

  /// Whether lines blur with their distance from the current one.
  final bool blur;

  /// Whether the sweep runs across the current line.
  final bool sweep;

  /// Whether synced lyrics scroll along with the song.
  final bool autoFollow;

  /// Whether tapping a synced line plays from it.
  final bool tapToSeek;

  /// Space between lines, 1 being the normal gap.
  final double spacing;

  @override
  State<SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends State<SyncedLyricsView> {
  final _ownController = ScrollController();
  List<GlobalKey> _keys = const [];
  bool _following = true;
  bool _placed = false;
  int _lastLine = -2;

  ScrollController get _scroll => widget.scrollController ?? _ownController;

  @override
  void initState() {
    super.initState();
    _keys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
  }

  @override
  void didUpdateWidget(SyncedLyricsView old) {
    super.didUpdateWidget(old);
    if (!identical(old.lyrics, widget.lyrics)) {
      _keys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
      _following = true;
      _placed = false;
      _lastLine = -2;
    }
  }

  @override
  void dispose() {
    _ownController.dispose();
    super.dispose();
  }

  /// Keeps the current line near the upper third while following. The first
  /// placement is instant, so the lyrics open where the song is.
  void _follow(int line) {
    if (line == _lastLine) return;
    _lastLine = line;
    if (!widget.autoFollow || !_following || line < 0) return;
    final animate = _placed && !MediaQuery.disableAnimationsOf(context);
    _placed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = line < _keys.length ? _keys[line].currentContext : null;
      if (target == null || !mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.3,
          duration: animate ? const Duration(milliseconds: 380) : Duration.zero,
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  void _resume() {
    setState(() {
      _following = true;
      _lastLine = -2;
    });
  }

  /// How far through the current line the song is, so the sweep can run
  /// across it. The line's own span is capped: a long gap before the next
  /// line (an instrumental) must not stretch the sweep.
  double _sweep(int line, Duration position) {
    final lines = widget.lyrics.lines;
    final start = lines[line].time!;
    final next = line + 1 < lines.length
        ? lines[line + 1].time!
        : start + const Duration(seconds: 5);
    final gap = next - start;
    final natural = Duration(
      milliseconds: (lines[line].text.runes.length * 90).clamp(1500, 8000),
    );
    final span = gap < natural ? gap : natural;
    if (span <= Duration.zero) return 1;
    return ((position - start).inMilliseconds / span.inMilliseconds).clamp(
      0.0,
      1.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = widget.lyrics;
    final colors = Theme.of(context).colorScheme;
    final base = Theme.of(context).textTheme.headlineSmall!;
    final style = base.copyWith(
      fontSize: 23 * widget.scale,
      height: 1.3,
      fontWeight: FontWeight.w800,
      color: colors.onSurface,
    );
    final align = widget.centered ? TextAlign.center : TextAlign.start;

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        // Only a finger takes the list away from the song; the list moving
        // itself to the current line is not a reason to stop following.
        if (notification is ScrollStartNotification &&
            notification.dragDetails != null &&
            lyrics.synced &&
            _following) {
          setState(() => _following = false);
        }
        return false;
      },
      child: Stack(
        children: [
          ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) {
              final position = widget.timing.toLyric(
                widget.controller.state.position,
              );
              final line = widget.playingThis && lyrics.synced
                  ? lyrics.lineAt(position)
                  : -1;
              _follow(line);
              return SingleChildScrollView(
                controller: _scroll,
                physics: widget.physics,
                padding: widget.padding.copyWith(
                  bottom: widget.padding.bottom + 240,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < lyrics.lines.length; i++)
                      _LyricsLine(
                        key: _keys[i],
                        text: lyrics.lines[i].text,
                        style: style,
                        align: align,
                        synced: lyrics.synced,
                        distance: line < 0 ? null : (i - line).abs(),
                        sweep: !widget.sweep
                            ? null
                            : i == line
                            ? _sweep(i, position)
                            : 0,
                        blur: widget.blur,
                        spacing: widget.spacing,
                        onTap:
                            widget.tapToSeek &&
                                lyrics.synced &&
                                widget.playingThis &&
                                lyrics.lines[i].time != null
                            ? () {
                                setState(() {
                                  _following = true;
                                  _lastLine = -2;
                                });
                                unawaited(
                                  widget.controller.seek(
                                    widget.timing.toAudio(
                                      lyrics.lines[i].time!,
                                    ),
                                  ),
                                );
                              }
                            : null,
                      ),
                  ],
                ),
              );
            },
          ),
          if (lyrics.synced &&
              widget.playingThis &&
              widget.autoFollow &&
              !_following)
            Positioned(
              bottom: 16,
              left: 0,
              right: 0,
              child: Center(
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.my_location, size: 18),
                  label: const Text('Current line'),
                  onPressed: _resume,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LyricsLine extends StatelessWidget {
  const _LyricsLine({
    super.key,
    required this.text,
    required this.style,
    required this.align,
    required this.synced,
    required this.distance,
    required this.sweep,
    required this.blur,
    required this.spacing,
    required this.onTap,
  });

  final String text;
  final TextStyle style;
  final TextAlign align;
  final bool synced;

  /// Lines away from the current one; null when no line is current.
  final int? distance;

  /// How much of the current line has been sung, 0 to 1; null when the sweep
  /// is turned off and the current line is simply bright.
  final double? sweep;
  final bool blur;
  final double spacing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final instrumental = text.trim().isEmpty;
    final distance = this.distance;
    final active = synced && distance == 0;
    // Plain lyrics, and synced ones before the first line, read at full
    // strength; synced ones step down with distance.
    final opacity = !synced || distance == null
        ? 1.0
        : switch (distance) {
            0 => 1.0,
            1 => 0.55,
            2 => 0.38,
            _ => 0.26,
          };
    final sigma = !blur || !synced || distance == null || distance == 0
        ? 0.0
        : (0.5 * distance).clamp(0.0, 2.5);
    final shown = instrumental ? '• • •' : text;

    Widget content;
    final sweep = this.sweep;
    if (active && !instrumental && sweep != null) {
      final runes = shown.runes.toList();
      final sung = (runes.length * sweep).round().clamp(0, runes.length);
      content = Text.rich(
        TextSpan(
          style: style,
          children: [
            TextSpan(text: String.fromCharCodes(runes.take(sung))),
            TextSpan(
              text: String.fromCharCodes(runes.skip(sung)),
              style: TextStyle(color: style.color?.withValues(alpha: 0.5)),
            ),
          ],
        ),
        textAlign: align,
      );
    } else {
      content = Text(shown, style: style, textAlign: align);
    }

    Widget line = AnimatedOpacity(
      duration: const Duration(milliseconds: 320),
      opacity: opacity,
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: (instrumental ? 8 : 9) * spacing,
        ),
        child: Semantics(
          label: instrumental ? 'Instrumental break' : null,
          selected: active,
          child: content,
        ),
      ),
    );
    line = TweenAnimationBuilder<double>(
      tween: Tween(end: sigma),
      duration: const Duration(milliseconds: 320),
      child: line,
      builder: (context, value, child) => value < 0.05
          ? child!
          : ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: value,
                sigmaY: value,
                tileMode: TileMode.decal,
              ),
              child: child,
            ),
    );
    if (onTap == null) return line;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: line,
    );
  }
}

/// "0.5 s later" or "1.5 s earlier" for a lyrics timing offset.
String lyricsOffsetLabel(Duration offset) {
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative ? '$seconds s earlier' : '$seconds s later';
}
