import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../files/file_router.dart';
import '../files/system_file_picker.dart' show reopenFile;
import '../viewers/viewer_chrome.dart';
import 'image_services.dart';
import 'viewer_image.dart';

/// Shows one image and, when it was opened from a list, lets the person step
/// through that list. Rotation is a view setting only: the file is never
/// written to.
class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required this.file,
    required this.format,
    this.gallery,
  });

  final SelectedFile file;
  final ImageFormat format;

  /// The list this image belongs to. When null the viewer asks the Images
  /// services for the list offered by the screen that opened it.
  final ImageGallery? gallery;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  static const _minScale = 1.0;
  static const _maxScale = 8.0;

  final _transform = TransformationController();
  final _canvasKey = GlobalKey();
  final _focus = FocusNode();
  Offset? _doubleTapAnchor;
  int _quarterTurns = 0;
  bool _expanded = false;

  late SelectedFile _file = widget.file;
  late ImageFormat _format = widget.format;
  late Future<ViewerImage> _image = _load(_file, _format);
  ImageGallery? _gallery;
  int _index = 0;
  bool _navigating = false;
  ViewerImage? _loaded;
  ImageProvider? _resolvedProvider;
  Offset? _pointerStart;
  int _pointers = 0;

  /// Selections this screen opened itself; each is released when replaced.
  final _opened = <SelectedFile>[];

  @override
  void initState() {
    super.initState();
    _gallery =
        widget.gallery ??
        ImageScope.read(context)?.takeGallery(widget.file.reference ?? Uri());
    _index = _gallery?.index ?? 0;
  }

  Future<ViewerImage> _load(SelectedFile file, ImageFormat format) async {
    final image = await loadViewerImage(file, format);
    if (mounted && file == _file) {
      _resolvedProvider = image.provider;
      setState(() => _loaded = image);
    }
    return image;
  }

  @override
  void dispose() {
    unawaited(_resolvedProvider?.evict());
    _transform.dispose();
    _focus.dispose();
    for (final selection in _opened) {
      unawaited(_release(selection));
    }
    super.dispose();
  }

  Future<void> _release(SelectedFile selection) async {
    try {
      await selection.releaseSelection?.call();
    } on Exception {
      // The file may already be gone; nothing else holds it.
    }
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  void _fit() => _transform.value = Matrix4.identity();

  void _toggleExpanded() => setState(() {
    _expanded = !_expanded;
    _fit();
  });

  void _zoom(double target, Offset anchor, Size viewport) {
    final scale = target.clamp(_minScale, _maxScale);
    if (scale == _minScale) {
      _fit();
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

  void _zoomAtCenter(double target) {
    final renderBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;
    final size = renderBox.size;
    _zoom(target, size.center(Offset.zero), size);
  }

  void _rotate(int turns) => setState(() {
    _quarterTurns = (_quarterTurns + turns) % 4;
    if (_quarterTurns < 0) _quarterTurns += 4;
    _fit();
  });

  bool get _hasPrevious => _gallery != null && _index > 0;
  bool get _hasNext => _gallery != null && _index < _gallery!.files.length - 1;

  /// Moves through the gallery, skipping files that no longer open as images.
  Future<void> _step(int direction) async {
    final gallery = _gallery;
    if (gallery == null || _navigating) return;
    setState(() => _navigating = true);
    var skipped = 0;
    try {
      for (
        var next = _index + direction;
        next >= 0 && next < gallery.files.length;
        next += direction
      ) {
        final candidate = gallery.files[next];
        SelectedFile? selected;
        try {
          selected = await reopenFile(candidate.reference, candidate.details);
        } on Exception {
          selected = null;
        }
        if (!mounted) {
          if (selected != null) unawaited(_release(selected));
          return;
        }
        final route = selected == null ? null : await routeFile(selected);
        if (!mounted) {
          if (selected != null) unawaited(_release(selected));
          return;
        }
        if (selected != null && route is ImageRoute) {
          final previous = _file;
          unawaited(_resolvedProvider?.evict());
          setState(() {
            _file = selected!;
            _format = route.format;
            _index = next;
            _quarterTurns = 0;
            _loaded = null;
            _resolvedProvider = null;
            _fit();
            _image = _load(selected, route.format);
          });
          _opened.add(selected);
          if (_opened.contains(previous)) {
            _opened.remove(previous);
            unawaited(_release(previous));
          }
          return;
        }
        if (selected != null) unawaited(_release(selected));
        skipped++;
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                skipped == 0
                    ? 'This is the ${direction > 0 ? 'last' : 'first'} image.'
                    : 'No other image in this list could be opened.',
              ),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _navigating = false);
    }
  }

  /// A swipe across a picture that is not zoomed steps through the gallery.
  /// Raw pointer events are used so this never competes with pinch and pan.
  void _pointerDown(PointerDownEvent event) {
    _pointers++;
    _pointerStart = _pointers == 1 ? event.position : null;
  }

  void _pointerUp(PointerUpEvent event) {
    final start = _pointerStart;
    _pointers = (_pointers - 1).clamp(0, 10);
    _pointerStart = null;
    if (start == null ||
        _scale > 1.02 ||
        event.kind == PointerDeviceKind.mouse) {
      return;
    }
    final delta = event.position - start;
    if (delta.dx.abs() > 90 && delta.dx.abs() > delta.dy.abs() * 2) {
      unawaited(_step(delta.dx < 0 ? 1 : -1));
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(_step(1));
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(_step(-1));
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _zoomAtCenter(_scale * 1.5);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _zoomAtCenter(_scale / 1.5);
    } else if (key == LogicalKeyboardKey.keyR) {
      _rotate(1);
    } else if (key == LogicalKeyboardKey.digit0) {
      _fit();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  List<(String, String)> get _facts {
    final image = _loaded;
    if (image == null) return const [];
    final exif = image.exif;
    return [
      ('Dimensions', '${image.width} × ${image.height} pixels'),
      if (image.reduced) ('Display', 'Shown at reduced resolution'),
      if (exif.orientationLabel case final label?)
        ('Orientation', '$label (EXIF, shown upright)'),
      if (exif.dateLabel case final date?) ('Camera date', date),
      (
        'Rotation',
        _quarterTurns == 0
            ? 'None. Rotating only changes the view, never the file.'
            : '${_quarterTurns * 90}° in this view only; the file is unchanged.',
      ),
    ];
  }

  Widget _controls() => ValueListenableBuilder(
    valueListenable: _transform,
    builder: (context, matrix, _) {
      final scale = matrix.getMaxScaleOnAxis();
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_gallery != null)
              IconButton(
                tooltip: 'Previous image',
                onPressed: _hasPrevious && !_navigating
                    ? () => _step(-1)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
            IconButton(
              tooltip: 'Zoom out',
              onPressed: scale <= _minScale
                  ? null
                  : () => _zoomAtCenter(scale / 1.5),
              icon: const Icon(Icons.remove),
            ),
            Text('${(scale * 100).round()}%'),
            IconButton(
              tooltip: 'Zoom in',
              onPressed: scale >= _maxScale
                  ? null
                  : () => _zoomAtCenter(scale * 1.5),
              icon: const Icon(Icons.add),
            ),
            IconButton(
              tooltip: 'Rotate clockwise',
              onPressed: () => _rotate(1),
              icon: const Icon(Icons.rotate_right),
            ),
            IconButton(
              tooltip: _expanded ? 'Exit expanded image' : 'Expand image',
              onPressed: _toggleExpanded,
              icon: Icon(_expanded ? Icons.fullscreen_exit : Icons.fullscreen),
            ),
            TextButton.icon(
              onPressed: _fit,
              icon: const Icon(Icons.fit_screen_outlined),
              label: const Text('Fit to screen'),
            ),
            if (_gallery != null)
              IconButton(
                tooltip: 'Next image',
                onPressed: _hasNext && !_navigating ? () => _step(1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
          ],
        ),
      );
    },
  );

  Widget _render(ViewerImage image) {
    final colors = Theme.of(context).colorScheme;
    final details = _file.details;
    return Image(
      key: ValueKey(_file),
      image: image.provider,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: details.name,
      errorBuilder: (_, _, _) =>
          ViewerStatus.error(ImageOpenProblem.corrupt.message),
      frameBuilder: (context, child, frame, sync) {
        if (!sync && frame == null) {
          return const ViewerStatus.loading('Loading image…');
        }
        return Column(
          children: [
            if (!_expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Text(
                  '${_format.label}  ·  ${image.width} × ${image.height}  ·  ${details.sizeLabel}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  final center = size.center(Offset.zero);
                  return ColoredBox(
                    key: _canvasKey,
                    color: colors.surfaceContainerLow,
                    child: Listener(
                      onPointerDown: _pointerDown,
                      onPointerUp: _pointerUp,
                      onPointerCancel: (_) {
                        _pointers = (_pointers - 1).clamp(0, 10);
                        _pointerStart = null;
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onDoubleTapDown: (details) =>
                            _doubleTapAnchor = details.localPosition,
                        onDoubleTap: () => _zoom(
                          _scale > 1.05 ? _minScale : 2.0,
                          _doubleTapAnchor ?? center,
                          size,
                        ),
                        child: InteractiveViewer(
                          transformationController: _transform,
                          minScale: _minScale,
                          maxScale: _maxScale,
                          child: SizedBox.expand(
                            child: RotatedBox(
                              quarterTurns: _quarterTurns,
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            _controls(),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final gallery = _gallery;
    return PopScope(
      canPop: !_expanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _expanded) _toggleExpanded();
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _key,
        child: Scaffold(
          appBar: _expanded
              ? null
              : ViewerAppBar(
                  file: _file.details,
                  format: _format.label,
                  subtitle: gallery == null
                      ? null
                      : '${_index + 1} of ${gallery.files.length}',
                  facts: _facts,
                ),
          body: SafeArea(
            top: _expanded,
            child: FutureBuilder<ViewerImage>(
              future: _image,
              builder: (context, snapshot) {
                final error = snapshot.error;
                if (error != null) {
                  return Column(
                    children: [
                      Expanded(
                        child: ViewerStatus.error(
                          error is ImageOpenProblem
                              ? error.message
                              : ImageOpenProblem.corrupt.message,
                        ),
                      ),
                      if (gallery != null) _controls(),
                    ],
                  );
                }
                final image = snapshot.data;
                return image == null
                    ? const ViewerStatus.loading('Loading image…')
                    : _render(image);
              },
            ),
          ),
        ),
      ),
    );
  }
}
