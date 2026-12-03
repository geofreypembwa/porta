import 'dart:async';
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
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
  static final _darkTheme = portaTheme(Brightness.dark);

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

  /// Hides or shows the bars and controls. The picture keeps its zoom and
  /// position, since it never moves when they hide.
  void _toggleExpanded() => setState(() => _expanded = !_expanded);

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

  /// Zoom, rotate, fit and gallery stepping, in a pill floating over the
  /// picture.
  Widget _controls() => ValueListenableBuilder(
    valueListenable: _transform,
    builder: (context, matrix, _) {
      final scale = matrix.getMaxScaleOnAxis();
      final colors = Theme.of(context).colorScheme;
      const dense = VisualDensity.compact;
      return Material(
        color: colors.surfaceContainerHigh.withValues(alpha: .86),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_gallery != null)
                IconButton(
                  tooltip: 'Previous image',
                  visualDensity: dense,
                  onPressed: _hasPrevious && !_navigating
                      ? () => _step(-1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
              IconButton(
                tooltip: 'Zoom out',
                visualDensity: dense,
                onPressed: scale <= _minScale
                    ? null
                    : () => _zoomAtCenter(scale / 1.5),
                icon: const Icon(Icons.remove),
              ),
              SizedBox(
                width: 46,
                child: Text(
                  '${(scale * 100).round()}%',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Zoom in',
                visualDensity: dense,
                onPressed: scale >= _maxScale
                    ? null
                    : () => _zoomAtCenter(scale * 1.5),
                icon: const Icon(Icons.add),
              ),
              IconButton(
                tooltip: 'Rotate clockwise',
                visualDensity: dense,
                onPressed: () => _rotate(1),
                icon: const Icon(Icons.rotate_right),
              ),
              IconButton(
                tooltip: 'Fit to screen',
                visualDensity: dense,
                onPressed: _fit,
                icon: const Icon(Icons.fit_screen_outlined),
              ),
              IconButton(
                tooltip: 'Expand image',
                visualDensity: dense,
                onPressed: _toggleExpanded,
                icon: const Icon(Icons.fullscreen),
              ),
              if (_gallery != null)
                IconButton(
                  tooltip: 'Next image',
                  visualDensity: dense,
                  onPressed: _hasNext && !_navigating ? () => _step(1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
            ],
          ),
        ),
      );
    },
  );

  /// The picture with pinch, pan, double-tap zoom, swipe to step through the
  /// gallery, and a single tap to hide or show everything else.
  Widget _render(ViewerImage image) => Image(
    key: ValueKey(_file),
    image: image.provider,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.medium,
    semanticLabel: _file.details.name,
    errorBuilder: (_, _, _) =>
        ViewerStatus.error(ImageOpenProblem.corrupt.message),
    frameBuilder: (context, child, frame, sync) {
      if (!sync && frame == null) {
        return const ViewerStatus.loading('Loading image…');
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final center = size.center(Offset.zero);
          return SizedBox.expand(
            key: _canvasKey,
            child: Listener(
              onPointerDown: _pointerDown,
              onPointerUp: _pointerUp,
              onPointerCancel: (_) {
                _pointers = (_pointers - 1).clamp(0, 10);
                _pointerStart = null;
              },
              child: Semantics(
                onTapHint: _expanded ? 'show controls' : 'hide controls',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleExpanded,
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
            ),
          );
        },
      );
    },
  );

  /// A dim, heavily blurred copy of a still picture behind it, so the
  /// letterbox takes on the photo's colours. Decoded at 48 pixels, so it
  /// costs almost nothing; animated formats are left on plain black.
  Widget _ambient(ViewerImage image) {
    if (_format != ImageFormat.jpeg &&
        _format != ImageFormat.png &&
        _format != ImageFormat.bmp) {
      return const SizedBox.shrink();
    }
    return ImageFiltered(
      imageFilter: ImageFilter.blur(
        sigmaX: 28,
        sigmaY: 28,
        tileMode: TileMode.mirror,
      ),
      child: Image(
        image: ResizeImage(
          image.provider,
          width: 48,
          policy: ResizeImagePolicy.fit,
        ),
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        color: Colors.black.withValues(alpha: .62),
        colorBlendMode: BlendMode.darken,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }

  /// Shows or hides the floating chrome with a short fade.
  Widget _fade({required bool visible, required Widget child}) =>
      AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        child: visible ? child : const SizedBox.shrink(),
      );

  @override
  Widget build(BuildContext context) {
    final gallery = _gallery;
    final loaded = _loaded;
    final chrome = !_expanded;
    // Photos are viewed on a dark canvas whatever PORTA's theme is.
    return Theme(
      data: _darkTheme,
      child: PopScope(
        canPop: !_expanded,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _expanded) _toggleExpanded();
        },
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _key,
          child: Scaffold(
            backgroundColor: Colors.black,
            // The picture always fills the screen, so hiding the bars never
            // moves or resizes it.
            extendBodyBehindAppBar: true,
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(kToolbarHeight),
              child: _fade(
                visible: chrome,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xB3000000), Color(0x00000000)],
                    ),
                  ),
                  child: Theme(
                    data: _darkTheme.copyWith(
                      appBarTheme: _darkTheme.appBarTheme.copyWith(
                        backgroundColor: Colors.transparent,
                        surfaceTintColor: Colors.transparent,
                        elevation: 0,
                        scrolledUnderElevation: 0,
                      ),
                    ),
                    child: ViewerAppBar(
                      file: _file.details,
                      format: _format.label,
                      subtitle: gallery == null
                          ? null
                          : '${_index + 1} of ${gallery.files.length}',
                      facts: _facts,
                    ),
                  ),
                ),
              ),
            ),
            body: FutureBuilder<ViewerImage>(
              future: _image,
              builder: (context, snapshot) {
                final error = snapshot.error;
                final image = snapshot.data;
                final padding = MediaQuery.paddingOf(context);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (image != null && error == null)
                      Positioned.fill(child: _ambient(image)),
                    if (error != null)
                      ViewerStatus.error(
                        error is ImageOpenProblem
                            ? error.message
                            : ImageOpenProblem.corrupt.message,
                      )
                    else if (image == null)
                      const ViewerStatus.loading('Loading image…')
                    else
                      _render(image),
                    if (loaded != null && error == null)
                      Positioned(
                        top: padding.top + 4,
                        left: 16,
                        right: 16,
                        child: IgnorePointer(
                          child: _fade(
                            visible: chrome,
                            child: Text(
                              '${_format.label}  ·  ${loaded.width} × ${loaded.height}  ·  ${_file.details.sizeLabel}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xDDFFFFFF),
                                shadows: [
                                  Shadow(blurRadius: 6, color: Colors.black),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    if ((image != null && error == null) || gallery != null)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: padding.bottom + 12,
                        child: Center(
                          child: _fade(visible: chrome, child: _controls()),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
