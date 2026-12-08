import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:office_viewer/office_viewer.dart';

import '../model/display_list.dart';
import 'display_list_painter.dart';

class TileRenderer {
  TileRenderer({this.maxCachedImages = 48});

  final int maxCachedImages;
  final LinkedHashMap<_ImageCacheKey, ui.Image> _imageCache =
      LinkedHashMap<_ImageCacheKey, ui.Image>();
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final image in _imageCache.values) {
      image.dispose();
    }
    _imageCache.clear();
  }

  Future<RenderedTile> render(
    DisplayList list,
    ui.Rect region,
    double scale,
  ) async {
    final resolved = await _resolveImageBytes(list);
    final s = scale.clamp(0.05, 4.0);
    final w = math.max(1, (region.width * s).ceil());
    final h = math.max(1, (region.height * s).ceil());

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(
      recorder,
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    );
    canvas.scale(s);
    canvas.translate(-region.left, -region.top);
    DisplayListPainter.paint(canvas, resolved);

    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(w, h);
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (byteData == null) {
        return RenderedTile(rgba: _emptyRgba, width: 1, height: 1);
      }
      final straight = byteData.buffer.asUint8List();
      final premul = _straightToPremul(straight);
      return RenderedTile(rgba: premul, width: w, height: h);
    } finally {
      picture.dispose();
      image?.dispose();
    }
  }

  static Uint8List _straightToPremul(Uint8List rgba) {
    final out = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      final a = rgba[i + 3];
      if (a == 255) {
        out[i] = rgba[i];
        out[i + 1] = rgba[i + 1];
        out[i + 2] = rgba[i + 2];
        out[i + 3] = 255;
      } else if (a == 0) {
        out[i] = 0;
        out[i + 1] = 0;
        out[i + 2] = 0;
        out[i + 3] = 0;
      } else {
        final af = a / 255.0;
        out[i] = (rgba[i] * af).round().clamp(0, 255);
        out[i + 1] = (rgba[i + 1] * af).round().clamp(0, 255);
        out[i + 2] = (rgba[i + 2] * af).round().clamp(0, 255);
        out[i + 3] = a;
      }
    }
    return out;
  }

  Future<DisplayList> _resolveImageBytes(DisplayList list) async {
    var changed = false;
    final ops = <DisplayOp>[];
    final activeKeys = <_ImageCacheKey>{};
    for (final op in list.ops) {
      if (op is DrawImageBytesOp) {
        changed = true;
        final key = _ImageCacheKey.fromBytes(op.bytes);
        activeKeys.add(key);
        var image = _imageCache.remove(key);
        if (image != null) {
          _imageCache[key] = image;
        } else {
          ui.Codec? codec;
          try {
            codec = await ui.instantiateImageCodec(op.bytes);
            final frame = await codec.getNextFrame();
            image = frame.image;
            if (_disposed) {
              image.dispose();
              image = null;
            } else {
              _putCachedImage(key, image, protected: activeKeys);
            }
          } catch (_) {
            image = null;
          } finally {
            codec?.dispose();
          }
        }
        if (image != null) {
          ops.add(DrawImageOp(op.rect, image, opacity: op.opacity));
        } else {
          ops.add(FillRectOp(op.rect, const ui.Color(0xFFE0E0E0)));
        }
      } else {
        ops.add(op);
      }
    }
    if (!changed) return list;
    return DisplayList(ops: ops, size: list.size);
  }

  void _putCachedImage(
    _ImageCacheKey key,
    ui.Image image, {
    required Set<_ImageCacheKey> protected,
  }) {
    while (_imageCache.length >= maxCachedImages && _imageCache.isNotEmpty) {
      final candidate = _imageCache.keys.firstWhere(
        (existing) => !protected.contains(existing),
        orElse: () => _imageCache.keys.first,
      );
      if (protected.contains(candidate)) break;
      _imageCache.remove(candidate)?.dispose();
    }
    _imageCache[key] = image;
  }

  static final Uint8List _emptyRgba = Uint8List.fromList([255, 255, 255, 255]);
}

class _ImageCacheKey {
  const _ImageCacheKey(this.length, this.hash);

  final int length;
  final int hash;

  factory _ImageCacheKey.fromBytes(Uint8List bytes) {
    // 64-bit FNV-1a over all bytes so distinct images of equal length do not collide.
    var h = 0xcbf29ce484222325;
    for (var i = 0; i < bytes.length; i++) {
      h ^= bytes[i];
      h = (h * 0x100000001b3) & 0x7fffffffffffffff;
    }
    return _ImageCacheKey(bytes.length, h);
  }

  @override
  bool operator ==(Object other) =>
      other is _ImageCacheKey && other.length == length && other.hash == hash;

  @override
  int get hashCode => Object.hash(length, hash);
}
