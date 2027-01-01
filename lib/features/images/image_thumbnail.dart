import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../../shared/load_gate.dart';
import '../files/file_router.dart';
import '../files/system_file_picker.dart';
import '../library/local_library.dart';
import 'data/image_platform.dart';
import 'formats/convert.dart';
import 'formats/detect.dart';
import 'image_services.dart';
import 'viewer_image.dart' show maxImageBytes, maxImagePixels;
import '../../shared/porta_motion.dart';

/// A small version of a picture. Android makes and keeps it natively; other
/// systems decode it here. Flutter's image cache holds the recent ones, so
/// scrolling back shows them at once.
@immutable
class ThumbnailImage extends ImageProvider<ThumbnailImage> {
  const ThumbnailImage(
    this.file, {
    required this.platform,
    this.version,
    this.size = 320,
  });

  final LibraryFile file;
  final ImagePlatform platform;

  /// Changes when the file does, so a replaced picture is not shown stale.
  final String? version;

  /// The length of the short edge, in pixels.
  final int size;

  @override
  Future<ThumbnailImage> obtainKey(ImageConfiguration configuration) =>
      Future.sync(() => this);

  @override
  ImageStreamCompleter loadImage(
    ThumbnailImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    _load().then((image) => ImageInfo(image: image, debugLabel: 'thumbnail')),
  );

  Future<ui.Image> _load() async {
    if (platform.android) {
      final path = await platform.thumbnail(file.reference, size: size);
      if (path != null) {
        final buffer = await ui.ImmutableBuffer.fromFilePath(File(path).path);
        return _decode(buffer);
      }
      // Android cannot read these itself, so PORTA does.
      if (!pictureExtensions.contains(file.details.extension)) {
        throw const _NoThumbnail();
      }
    }
    final selected = await reopenFile(file.reference, file.details);
    if (selected == null) throw const _NoThumbnail();
    try {
      var bytes = await selected.access.readAll(maxBytes: maxImageBytes);
      if (bytes.isEmpty) throw const _NoThumbnail();
      final format = detectImageFormat(
        bytes,
        extension: file.details.extension,
      );
      if (format != null && formatsPortaReads.contains(format)) {
        // A drawing is only drawn as large as the tile needs.
        bytes = (await convertPicture(format, bytes, edge: size * 2)).bytes;
      }
      return await _decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } finally {
      await selected.releaseSelection?.call();
    }
  }

  Future<ui.Image> _decode(ui.ImmutableBuffer buffer) async {
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0 || width * height > maxImagePixels) {
        throw const _NoThumbnail();
      }
      final scale = math.min(
        1.0,
        math.min(
          size / math.min(width, height),
          size * 4 / math.max(width, height),
        ),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ThumbnailImage &&
      other.file.reference == file.reference &&
      other.version == version &&
      other.size == size;

  @override
  int get hashCode => Object.hash(file.reference, version, size);
}

class _NoThumbnail implements Exception {
  const _NoThumbnail();
}

final _gate = LoadGate(6);

class ImageThumbnail extends StatefulWidget {
  const ImageThumbnail({
    super.key,
    required this.file,
    this.version,
    this.fit = BoxFit.cover,
    this.plain = false,
    this.size = 320,
  });

  final LibraryFile file;

  /// See [ThumbnailImage.version].
  final String? version;
  final BoxFit fit;

  /// Shows nothing until the picture is there, for use behind a larger one.
  final bool plain;

  /// See [ThumbnailImage.size]. Android keeps at most 640.
  final int size;

  @override
  State<ImageThumbnail> createState() => ImageThumbnailState();
}

class ImageThumbnailState extends State<ImageThumbnail> {
  ThumbnailImage? _provider;
  ImageInfo? _image;
  bool _failed = false;

  /// The picture came after the tile was drawn, so it fades in. One that was
  /// kept is simply there.
  bool _late = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _request();
  }

  @override
  void didUpdateWidget(ImageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _request();
  }

  void _request() {
    final provider = ThumbnailImage(
      widget.file,
      platform: ImageScope.read(context)?.platform ?? ImagePlatform(),
      version: widget.version,
      size: widget.size,
    );
    if (provider == _provider) return;
    _gate.cancel(_start);
    _provider = provider;
    _failed = false;
    _late = false;
    if (PaintingBinding.instance.imageCache.containsKey(provider)) {
      _listen(provider, () {});
    } else {
      _enter(provider);
    }
  }

  /// Waits out a fling, so that the pictures flying past are not decoded ahead
  /// of the ones it stops on.
  void _enter(ThumbnailImage provider) {
    if (!mounted || provider != _provider) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      SchedulerBinding.instance.scheduleFrameCallback(
        (_) => scheduleMicrotask(() => _enter(provider)),
      );
    } else {
      _gate.enter(_start);
    }
  }

  void _start() => _listen(_provider!, _gate.leave);

  /// The listener stays until the picture arrives, even when this widget is
  /// gone, so the gate always gets its place back.
  void _listen(ThumbnailImage provider, VoidCallback done) {
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void finish(VoidCallback change) {
      stream.removeListener(listener);
      done();
      if (mounted && provider == _provider) {
        change();
        // A kept picture arrives during build; that build already shows it.
        if (WidgetsBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
          _late = true;
          setState(() {});
        }
      }
    }

    listener = ImageStreamListener((image, _) {
      if (!mounted || provider != _provider) {
        image.dispose();
        finish(() {});
        return;
      }
      finish(() {
        _image?.dispose();
        _image = image;
      });
    }, onError: (_, _) => finish(() => _failed = true));
    stream.addListener(listener);
  }

  @override
  void dispose() {
    _gate.cancel(_start);
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final picture = image == null
        ? null
        : RawImage(
            image: image.image,
            fit: widget.fit,
            width: double.infinity,
            height: double.infinity,
            filterQuality: FilterQuality.low,
          );
    if (widget.plain) return picture ?? const SizedBox.expand();
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: picture == null
          ? Center(
              child: Icon(
                _failed ? Icons.broken_image_outlined : Icons.image_outlined,
                color: colors.onSurfaceVariant,
              ),
            )
          : ClipRect(
              child: _late
                  ? TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: PortaMotion.of(context, PortaMotion.quick),
                      curve: PortaMotion.enter,
                      builder: (context, opacity, child) =>
                          Opacity(opacity: opacity, child: child),
                      child: picture,
                    )
                  : picture,
            ),
    );
  }
}
