import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../shared/load_gate.dart';
import '../../media/media_format.dart' show playbackTime;
import '../data/video_platform.dart';
import '../domain/video_item.dart';
import '../video_services.dart';

String clipTime(Duration value) => playbackTime(value);

/// Android reads one clip at a time and a frame of a long one takes a while, so
/// clips that were scrolled past must not hold up the ones on screen.
final _gates = Expando<LoadGate>();

/// A frame of a clip, from the cache Videos keeps.
class ClipCover extends StatefulWidget {
  const ClipCover({
    super.key,
    required this.clip,
    this.fit = BoxFit.cover,
    this.dark = false,
  });

  final VideoItem clip;
  final BoxFit fit;

  /// Plain black while there is no picture, for use full screen.
  final bool dark;

  @override
  State<ClipCover> createState() => _ClipCoverState();
}

class _ClipCoverState extends State<ClipCover> {
  String? _path;
  Uri? _for;
  late VideoPlatform _platform;
  LoadGate? _gate;

  void _load() {
    if (_for == widget.clip.reference) return;
    _for = widget.clip.reference;
    final video = VideoScope.maybeOf(context);
    _gate?.cancel(_start);
    _path = null;
    if (video == null || !video.store.settings.thumbnails) return;
    _platform = video.platform;
    _gate = _gates[_platform] ??= LoadGate(2);
    _gate!.enter(_start);
  }

  void _start() => unawaited(_read(widget.clip.reference));

  Future<void> _read(Uri reference) async {
    final gate = _gate!;
    String? path;
    try {
      path = await _platform.thumbnail(reference, width: 480);
    } on Exception {
      // The icon stays: a clip without a thumbnail can still be played.
    } finally {
      gate.leave();
    }
    if (mounted && reference == widget.clip.reference) {
      setState(() => _path = path);
    }
  }

  @override
  void dispose() {
    _gate?.cancel(_start);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(ClipCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final empty = widget.dark
        ? const ColoredBox(color: Colors.black)
        : ColoredBox(
            color: colors.surfaceContainerHighest,
            child: Center(
              child: Icon(Icons.movie_outlined, color: colors.onSurfaceVariant),
            ),
          );
    return switch (_path) {
      final path? => Image.file(
        File(path),
        fit: widget.fit,
        width: double.infinity,
        height: double.infinity,
        cacheWidth: 480,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => empty,
      ),
      null => empty,
    };
  }
}

/// Marks a clip on its thumbnail, with its length once known.
class ClipBadge extends StatelessWidget {
  const ClipBadge({super.key, this.duration});

  final Duration? duration;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.all(4),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: const Color(0x99000000),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.play_arrow, size: 14, color: Colors.white),
        if (duration case final value?)
          Text(
            clipTime(value),
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
      ],
    ),
  );
}
