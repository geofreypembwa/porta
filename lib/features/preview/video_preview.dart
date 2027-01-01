import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../media/local_player.dart';
import '../media/media_format.dart';
import '../video/data/video_platform.dart';
import '../video/domain/video_item.dart';
import 'preview.dart';

/// A video as the card shows it: still pictures along its length, silent.
PreviewEntry videoPreviewEntry(
  VideoItem item, {
  required VideoPlatform platform,
  required VoidCallback open,
  VoidCallback? select,
  VoidCallback? menu,
}) => PreviewEntry(
  name: item.title,
  icon: Icons.movie_outlined,
  bytes: item.details.byteLength,
  modified: item.modified,
  source: () => platform.android
      ? FramePreview(item.reference, item.duration, platform)
      : PlayerPreview(item.reference),
  open: open,
  select: select,
  menu: menu,
);

/// The line has at most a hundred places, at least a second apart.
abstract class _Timeline extends PreviewSource {
  Duration _length = Duration.zero;

  Duration get _stride {
    final part = _length ~/ 100;
    return part > const Duration(seconds: 1)
        ? part
        : const Duration(seconds: 1);
  }

  @override
  int get steps => _length.inMilliseconds ~/ _stride.inMilliseconds + 1;

  Duration at(int step) {
    final time = _stride * step;
    return time < _length ? time : _length;
  }

  @override
  String label(int step) =>
      '${playbackTime(at(step))} / ${playbackTime(_length)}';
}

/// On a phone each picture is read from the file as the line reaches it.
class FramePreview extends _Timeline {
  FramePreview(this.reference, Duration? length, this.platform) {
    _length = length ?? Duration.zero;
  }

  final Uri reference;
  final VideoPlatform platform;
  bool _disposed = false;

  /// One read at a time; a place passed over is not read.
  Future<void> _queue = Future.value();
  int _wanted = 0;

  Future<Uint8List?> frame(int step) {
    _wanted = step;
    final read = _queue.then<Uint8List?>((_) {
      if (_disposed || _wanted != step) return null;
      return platform.previewFrame(reference, at(step), width: 960);
    });
    _queue = read.then((_) {}, onError: (_) {});
    return read;
  }

  Uint8List? _first;

  @override
  Future<void> load() async {
    _first = await frame(0);
    if (_first == null) {
      throw const PreviewUnavailable(
        'No picture could be read from this video.',
      );
    }
  }

  @override
  Widget build(BuildContext context, int step) => _Frame(this, step, _first);

  @override
  void dispose() {
    _disposed = true;
    unawaited(_queue.then((_) => platform.releasePreview()));
  }
}

/// Keeps the last picture until the next has been read.
class _Frame extends StatefulWidget {
  const _Frame(this.source, this.step, this.first);

  final FramePreview source;
  final int step;
  final Uint8List? first;

  @override
  State<_Frame> createState() => _FrameState();
}

class _FrameState extends State<_Frame> {
  late Uint8List? _picture = widget.first;

  @override
  void didUpdateWidget(covariant _Frame old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _picture = widget.first;
    if (old.step != widget.step || old.source != widget.source) {
      unawaited(_read(widget.step));
    }
  }

  Future<void> _read(int step) async {
    final picture = await widget.source.frame(step);
    if (mounted && picture != null) setState(() => _picture = picture);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: _picture == null
        ? null
        : Image.memory(_picture!, fit: BoxFit.contain, gaplessPlayback: true),
  );
}

/// On a computer the file is opened paused and muted, and sought.
class PlayerPreview extends _Timeline {
  PlayerPreview(this.reference);

  final Uri reference;
  Player? _player;
  VideoController? _surface;
  bool _disposed = false;

  @override
  Future<void> load() async {
    final player = _player = newLocalPlayer();
    await keepToLocalFiles(player);
    if (_disposed) return;
    _surface = VideoController(player);
    // A preview is silent, so it never asks for a sound device.
    await (player.platform as NativePlayer).setProperty('aid', 'no');
    await player.pause();
    await openLocalFile(player, reference);
    _length = player.state.duration > Duration.zero
        ? player.state.duration
        : await player.stream.duration
              .firstWhere((length) => length > Duration.zero)
              .timeout(
                const Duration(seconds: 8),
                onTimeout: () => Duration.zero,
              );
    if (_disposed) return;
    if (_length == Duration.zero) {
      throw const PreviewUnavailable(
        'No picture could be read from this video.',
      );
    }
  }

  int _shown = 0;

  @override
  Widget build(BuildContext context, int step) {
    if (step != _shown) {
      _shown = step;
      unawaited(_player?.seek(at(step)));
    }
    return Video(
      controller: _surface!,
      controls: NoVideoControls,
      fill: Colors.black,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_player?.dispose());
    _player = null;
  }
}
