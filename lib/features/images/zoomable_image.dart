import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:material_ui/material_ui.dart';

/// One picture that can be zoomed, moved and turned. Turning is a view
/// setting only: the file is never written to.
///
/// Tap, double tap, pinch and drag work on the picture. The same actions are
/// methods on [ZoomableImageState], for buttons and keys.
class ZoomableImage extends StatefulWidget {
  const ZoomableImage({
    super.key,
    required this.image,
    required this.semanticLabel,
    required this.errorBuilder,
    this.placeholder,
    this.onTap,
    this.onChanged,
  });

  final ImageProvider image;
  final String semanticLabel;
  final ImageErrorWidgetBuilder errorBuilder;

  /// Shown until the first frame is ready.
  final Widget? placeholder;
  final VoidCallback? onTap;

  /// Called when the zoom or the turn changed.
  final VoidCallback? onChanged;

  static const minScale = 1.0;
  static const maxScale = 8.0;

  @override
  State<ZoomableImage> createState() => ZoomableImageState();
}

class ZoomableImageState extends State<ZoomableImage> {
  final _transform = TransformationController();
  Offset? _anchor;
  int _turns = 0;
  bool _wasZoomed = false;

  double get scale => _transform.value.getMaxScaleOnAxis();
  bool get zoomed => scale > 1.02;

  /// Clockwise quarter turns, 0 to 3.
  int get quarterTurns => _turns;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_moved);
  }

  void _moved() {
    // Panning is only offered while zoomed; otherwise a drag belongs to the
    // pages around the picture.
    if (zoomed != _wasZoomed) setState(() => _wasZoomed = zoomed);
    widget.onChanged?.call();
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void fit() => _transform.value = Matrix4.identity();

  void rotate(int turns) {
    setState(() => _turns = (_turns + turns) % 4);
    fit();
    widget.onChanged?.call();
  }

  void zoomBy(double factor) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _zoom(scale * factor, box.size.center(Offset.zero), box.size);
  }

  void _zoom(double target, Offset anchor, Size viewport) {
    final scale = target.clamp(ZoomableImage.minScale, ZoomableImage.maxScale);
    if (scale == ZoomableImage.minScale) {
      fit();
      return;
    }
    final point = _transform.toScene(anchor);
    final x = (anchor.dx - point.dx * scale).clamp(
      viewport.width * (1 - scale),
      0.0,
    );
    final y = (anchor.dy - point.dy * scale).clamp(
      viewport.height * (1 - scale),
      0.0,
    );
    _transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setTranslationRaw(x, y, 0);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTapDown: (details) => _anchor = details.localPosition,
        onDoubleTap: () => _zoom(
          scale > 1.05 ? ZoomableImage.minScale : 2.0,
          _anchor ?? size.center(Offset.zero),
          size,
        ),
        // InteractiveViewer listens for one-finger drags even when it cannot
        // pan, and a fast flick would reach it before the pages. Until the
        // picture is zoomed only a pinch, which is measured apart, may win.
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            gestureSettings: _wasZoomed
                ? null
                : const DeviceGestureSettings(touchSlop: 100000),
          ),
          child: InteractiveViewer(
            transformationController: _transform,
            panEnabled: _wasZoomed,
            minScale: ZoomableImage.minScale,
            maxScale: ZoomableImage.maxScale,
            child: SizedBox.expand(
              child: RotatedBox(
                quarterTurns: _turns,
                child: Image(
                  image: widget.image,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  semanticLabel: widget.semanticLabel,
                  errorBuilder: widget.errorBuilder,
                  frameBuilder: (context, child, frame, sync) =>
                      sync || frame != null
                      ? child
                      : widget.placeholder ?? const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
