import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/video_item.dart';

/// A thumbnail's colour: its strongest hue, and how colourful the picture is
/// overall (0 for black and white, 1 for a vivid scene).
typedef VideoTint = ({Color color, double intensity});

/// Reads the colour of a thumbnail picture from its RGBA pixels. Each hue
/// family is weighted by how vivid its pixels are, so a purple scene reads
/// purple even with a grey sky, and the strongest family wins rather than
/// a muddy average of all of them. Greys and near-blacks never vote; a
/// picture with nothing but greys has no tint.
VideoTint? thumbnailTint(Uint8List rgba) {
  const families = 12;
  final weight = List<double>.filled(families, 0);
  final red = List<double>.filled(families, 0);
  final green = List<double>.filled(families, 0);
  final blue = List<double>.filled(families, 0);
  var pixels = 0;
  var chromaTotal = 0.0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final r = rgba[i] / 255;
    final g = rgba[i + 1] / 255;
    final b = rgba[i + 2] / 255;
    final high = r > g ? (r > b ? r : b) : (g > b ? g : b);
    final low = r < g ? (r < b ? r : b) : (g < b ? g : b);
    final chroma = high - low;
    pixels++;
    chromaTotal += chroma;
    if (chroma < 0.08) continue;
    double hue;
    if (high == r) {
      hue = ((g - b) / chroma) % 6;
    } else if (high == g) {
      hue = (b - r) / chroma + 2;
    } else {
      hue = (r - g) / chroma + 4;
    }
    final family = (hue * 60 / (360 / families)).floor() % families;
    final vote = chroma * chroma;
    weight[family] += vote;
    red[family] += r * vote;
    green[family] += g * vote;
    blue[family] += b * vote;
  }
  if (pixels == 0) return null;
  var best = 0;
  for (var family = 1; family < families; family++) {
    if (weight[family] > weight[best]) best = family;
  }
  final total = weight[best];
  if (total == 0) return null;
  return (
    color: Color.from(
      alpha: 1,
      red: red[best] / total,
      green: green[best] / total,
      blue: blue[best] / total,
    ),
    // Typical film frames average a chroma of 0.1 to 0.3.
    intensity: (chromaTotal / pixels * 2.6).clamp(0.0, 1.0),
  );
}

/// The background a tint gives a row: the hue at a fixed lightness, laid
/// over the theme's surface as strongly as the picture is colourful.
Color tintedSurface(VideoTint tint, ColorScheme colors) {
  final dark = colors.brightness == Brightness.dark;
  final hsl = HSLColor.fromColor(tint.color);
  final hue = hsl
      .withLightness(dark ? 0.42 : 0.6)
      .withSaturation((hsl.saturation * 1.1).clamp(0.0, 0.9))
      .toColor();
  final strength = dark
      ? 0.12 + 0.34 * tint.intensity
      : 0.10 + 0.30 * tint.intensity;
  return Color.alphaBlend(
    hue.withValues(alpha: strength),
    colors.surfaceContainerLow,
  );
}

/// Tints read from thumbnails, kept for the most recent videos so scrolling
/// back shows them at once.
abstract final class VideoTints {
  static const _limit = 600;
  // Map literals keep insertion order, so the first key is the oldest.
  static final _byVideo = <Uri, VideoTint>{};
  static final _pending = <String, Future<VideoTint?>>{};

  static VideoTint? cached(Uri reference) => _byVideo[reference];

  /// Reads the tint of the thumbnail at [path] for [reference]. The picture
  /// is decoded at 16 × 9 pixels off the UI thread.
  static Future<VideoTint?> read(Uri reference, String path) {
    final known = _byVideo[reference];
    if (known != null) return Future.value(known);
    return _pending[path] ??= _decode(path)
        .then((tint) {
          if (tint != null) {
            _byVideo[reference] = tint;
            if (_byVideo.length > _limit) _byVideo.remove(_byVideo.keys.first);
          }
          return tint;
        })
        .whenComplete(() => _pending.remove(path));
  }

  static Future<VideoTint?> _decode(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 16,
        targetHeight: 9,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      final data = await frame.image.toByteData();
      frame.image.dispose();
      return data == null ? null : thumbnailTint(data.buffer.asUint8List());
    } on Object {
      // An unreadable thumbnail keeps the plain row.
      return null;
    }
  }
}

/// A row or card washed in its video's colour. [builder] receives the
/// callback to hand to its [VideoThumbnail], which reports the tint once
/// the thumbnail is ready; the colour then fades in.
class VideoTintedTile extends StatefulWidget {
  const VideoTintedTile({
    super.key,
    required this.item,
    required this.builder,
    this.margin = const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  });

  final VideoItem item;
  final Widget Function(BuildContext context, ValueChanged<VideoTint> onTint)
  builder;
  final EdgeInsetsGeometry margin;

  @override
  State<VideoTintedTile> createState() => _VideoTintedTileState();
}

class _VideoTintedTileState extends State<VideoTintedTile> {
  late VideoTint? _tint = VideoTints.cached(widget.item.reference);

  @override
  void didUpdateWidget(VideoTintedTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.reference != widget.item.reference) {
      _tint = VideoTints.cached(widget.item.reference);
    }
  }

  void _onTint(VideoTint tint) {
    if (mounted && tint != _tint) setState(() => _tint = tint);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = _tint;
    final target = tint == null
        ? colors.surfaceContainerLow
        : tintedSurface(tint, colors);
    return Padding(
      padding: widget.margin,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: target),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 450),
        curve: Curves.easeOut,
        builder: (context, color, child) => Material(
          color: color,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
        child: widget.builder(context, _onTint),
      ),
    );
  }
}
