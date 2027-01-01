import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../../../shared/messages.dart';
import '../../files/file_router.dart';
import '../../library/local_library.dart';
import '../data/image_platform.dart';
import 'edit_text_dialog.dart';
import 'image_edits.dart';
import 'save_edited.dart';
import '../../../shared/porta_motion.dart';

enum _Tool {
  crop('Crop', Icons.crop_rotate),
  adjust('Adjust', Icons.tune),
  filters('Filters', Icons.auto_awesome_outlined),
  draw('Draw', Icons.draw_outlined),
  text('Text', Icons.title);

  const _Tool(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum _Brush {
  pen('Pen'),
  marker('Highlighter'),
  blur('Blur');

  const _Brush(this.label);
  final String label;
}

enum _Adjustment {
  brightness('Brightness'),
  contrast('Contrast'),
  saturation('Color'),
  warmth('Warmth');

  const _Adjustment(this.label);
  final String label;

  double of(ImageEdits edits) => switch (this) {
    brightness => edits.brightness,
    contrast => edits.contrast,
    saturation => edits.saturation,
    warmth => edits.warmth,
  };

  ImageEdits set(ImageEdits edits, double value) => switch (this) {
    brightness => edits.copyWith(brightness: value),
    contrast => edits.copyWith(contrast: value),
    saturation => edits.copyWith(saturation: value),
    warmth => edits.copyWith(warmth: value),
  };
}

/// Edits a picture and saves the result as a new file beside it. Pops with the
/// new file's address, or null when nothing was saved.
class ImageEditorScreen extends StatefulWidget {
  const ImageEditorScreen({
    super.key,
    required this.file,
    required this.format,
    required this.image,
    required this.platform,
    this.save = saveEdited,
  });

  final LibraryFile file;
  final ImageFormat format;
  final ImageProvider image;
  final ImagePlatform platform;

  /// Replaced in tests.
  final Future<Uri> Function({
    required LibraryFile file,
    required ImageFormat format,
    required ui.Image picture,
    required ImageEdits edits,
    required ImagePlatform platform,
  })
  save;

  @override
  State<ImageEditorScreen> createState() => _ImageEditorScreenState();
}

class _ImageEditorScreenState extends State<ImageEditorScreen> {
  static final _dark = portaTheme(Brightness.dark);
  static const _colors = [
    Color(0xFFE53935),
    Color(0xFFFFA000),
    Color(0xFFFFEB3B),
    Color(0xFF43A047),
    Color(0xFF1E88E5),
    Color(0xFFFFFFFF),
    Color(0xFF000000),
  ];

  /// Shapes by name, as width by height. 0 is the picture's own shape.
  static const _shapes = <(String, double?)>[
    ('Free', null),
    ('Original', 0),
    ('1:1', 1),
    ('4:3', 4 / 3),
    ('3:4', 3 / 4),
    ('16:9', 16 / 9),
    ('9:16', 9 / 16),
  ];

  ImageStream? _stream;
  late final ImageStreamListener _listener;
  ui.Image? _picture;
  bool _failed = false;

  var _edits = const ImageEdits();
  final _past = <ImageEdits>[];
  final _future = <ImageEdits>[];

  _Tool _tool = _Tool.crop;
  _Adjustment _adjustment = _Adjustment.brightness;
  String _shape = 'Free';
  Color _color = _colors.first;
  double _pen = 0.4;
  _Brush _brush = _Brush.pen;
  Color _textColor = _colors[5];
  double _textSize = 0.3;

  /// The words last added or touched, which the colour and size apply to.
  int? _text;

  /// The words a finger is moving, and whether the move has been remembered.
  int? _moving;
  bool _moved = false;
  bool _comparing = false;
  bool _saving = false;
  CropGrip? _grip;

  Size get _source =>
      Size(_picture!.width.toDouble(), _picture!.height.toDouble());

  @override
  void initState() {
    super.initState();
    _listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _picture != null) {
          info.dispose();
          return;
        }
        setState(() => _picture = info.image.clone());
        info.dispose();
      },
      onError: (_, _) {
        if (mounted) setState(() => _failed = true);
      },
    );
    _stream = widget.image.resolve(ImageConfiguration.empty)
      ..addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _picture?.dispose();
    super.dispose();
  }

  // Changing and undoing -------------------------------------------------------

  /// Remembers how it is now, before a change that may come in many steps.
  void _begin() {
    if (_past.length == 100) _past.removeAt(0);
    _past.add(_edits);
    _future.clear();
  }

  void _change(ImageEdits edits) {
    _begin();
    setState(() => _edits = edits);
  }

  void _undo() => setState(() {
    _text = null;
    _future.add(_edits);
    _edits = _past.removeLast();
    _shape = 'Free';
  });

  void _redo() => setState(() {
    _text = null;
    _past.add(_edits);
    _edits = _future.removeLast();
    _shape = 'Free';
  });

  /// The chosen shape as parts of the frame, or null for any shape.
  double? get _ratio {
    final shape = _shapes.firstWhere((shape) => shape.$1 == _shape).$2;
    if (shape == null) return null;
    final frame = _edits.frame(_source);
    return shape == 0 ? 1 : shape * frame.height / frame.width;
  }

  void _pickShape(String name) {
    setState(() => _shape = name);
    if (_ratio case final ratio?) {
      _change(_edits.copyWith(crop: cropOfShape(_edits.crop, ratio)));
    }
  }

  // Saving and leaving ---------------------------------------------------------

  Future<void> _save() async {
    final picture = _picture;
    if (picture == null || _saving) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.save(
        file: widget.file,
        format: widget.format,
        picture: picture,
        edits: _edits,
        platform: widget.platform,
      );
      if (mounted) Navigator.of(context).pop(saved);
    } on EditSaveFailure catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, error.message);
    }
  }

  Future<void> _leave() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Discard your changes?'),
        content: const Text('The original picture stays as it is.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (sure == true && mounted) Navigator.of(context).pop();
  }

  // The picture ------------------------------------------------------------------

  /// Where [region] of the picture goes in [space].
  Rect _place(Size space, Rect region) {
    final frame = _edits.frame(_source);
    final size = Size(frame.width * region.width, frame.height * region.height);
    final scale = math.min(
      space.width / size.width,
      space.height / size.height,
    );
    return Rect.fromCenter(
      center: space.center(Offset.zero),
      width: size.width * scale,
      height: size.height * scale,
    );
  }

  Widget _canvas() {
    final picture = _picture;
    if (_failed) {
      return const Center(child: Text('This picture could not be opened.'));
    }
    if (picture == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Padding(
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final space = bounds.biggest;
          final cropping = _tool == _Tool.crop;
          final region = cropping ? ImageEdits.whole : _edits.crop;
          final place = _place(space, region);
          final crop = Rect.fromLTRB(
            place.left + _edits.crop.left * place.width,
            place.top + _edits.crop.top * place.height,
            place.left + _edits.crop.right * place.width,
            place.top + _edits.crop.bottom * place.height,
          );
          final shown = _comparing
              ? ImageEdits(
                  turns: _edits.turns,
                  flipped: _edits.flipped,
                  angle: _edits.angle,
                  crop: _edits.crop,
                )
              : _edits;
          final view = Semantics(
            image: true,
            label: 'Preview of ${widget.file.details.name}',
            child: CustomPaint(
              size: space,
              painter: _EditorPainter(
                picture: picture,
                edits: shown,
                region: region,
                place: place,
                crop: cropping ? crop : null,
                accent: _dark.colorScheme.primary,
              ),
            ),
          );
          return switch (_tool) {
            _Tool.crop => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanDown: (details) =>
                  _grip = gripAt(details.localPosition, crop),
              onPanStart: (_) {
                if (_grip != null) _begin();
              },
              onPanUpdate: (details) {
                final grip = _grip;
                if (grip == null) return;
                setState(
                  () => _edits = _edits.copyWith(
                    crop: dragCrop(
                      _edits.crop,
                      grip,
                      Offset(
                        details.delta.dx / place.width,
                        details.delta.dy / place.height,
                      ),
                      ratio: _ratio,
                    ),
                  ),
                );
              },
              child: view,
            ),
            _Tool.draw => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (details) => _drawFrom(details.localPosition, place),
              onPanUpdate: (details) => _drawTo(details.localPosition, place),
              // A dot beside the picture would be an edit nobody can see.
              onTapUp: (details) {
                if (place.contains(details.localPosition)) {
                  _drawFrom(details.localPosition, place);
                }
              },
              child: view,
            ),
            _Tool.text => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) =>
                  unawaited(_tapText(details.localPosition, place)),
              onPanDown: (details) =>
                  _moving = _textAt(details.localPosition, place),
              onPanStart: (_) => _moved = false,
              onPanUpdate: (details) => _moveText(details.delta, place),
              child: view,
            ),
            _ => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPressStart: (_) => setState(() => _comparing = true),
              onLongPressEnd: (_) => setState(() => _comparing = false),
              onLongPressCancel: () => setState(() => _comparing = false),
              child: view,
            ),
          };
        },
      ),
    );
  }

  /// A point on the screen as a point in the turned frame's pixels.
  Offset _inFrame(Offset at, Rect place) {
    final frame = _edits.frame(_source);
    final crop = _edits.crop;
    return Offset(
      (crop.left + (at.dx - place.left) / place.width * crop.width) *
          frame.width,
      (crop.top + (at.dy - place.top) / place.height * crop.height) *
          frame.height,
    );
  }

  Offset _fromFrame(Offset point) => MatrixUtils.transformPoint(
    Matrix4.inverted(_edits.toFrame(_source)),
    point,
  );

  /// A point on the screen as a point in the picture's own pixels.
  Offset _inPicture(Offset at, Rect place) => _fromFrame(_inFrame(at, place));

  // Words ----------------------------------------------------------------------

  /// The words under [at], the newest first.
  int? _textAt(Offset at, Rect place) {
    final point = _inFrame(at, place);
    // About a fingertip, in the frame's pixels.
    final reach =
        16 / place.width * _edits.crop.width * _edits.frame(_source).width;
    for (var i = _edits.texts.length - 1; i >= 0; i--) {
      if (textBounds(
        _edits.texts[i],
        _source,
        _edits,
      ).inflate(reach).contains(point)) {
        return i;
      }
    }
    return null;
  }

  List<EditText> _textsWith(int index, EditText? text) => [
    for (final (i, old) in _edits.texts.indexed)
      if (i != index) old else ?text,
  ];

  /// Adds words where the picture was touched, or changes the ones there.
  Future<void> _tapText(Offset at, Rect place) async {
    final index = _textAt(at, place);
    // Words put beside the picture would never be seen.
    if (index == null && !place.contains(at)) return;
    final old = index == null ? null : _edits.texts[index];
    final point = _inPicture(at, place);
    final words = await askForText(context, old?.text);
    if (words == null || !mounted) return;
    final empty = words.trim().isEmpty;
    if (old == null) {
      if (empty) return;
      _change(
        _edits.copyWith(
          texts: [
            ..._edits.texts,
            EditText(
              text: words,
              at: point,
              color: _textColor,
              size: _fontSize,
            ),
          ],
        ),
      );
      setState(() => _text = _edits.texts.length - 1);
    } else if (words != old.text) {
      _change(
        _edits.copyWith(
          texts: _textsWith(index!, empty ? null : old.copyWith(text: words)),
        ),
      );
      setState(() => _text = empty ? null : index);
    } else {
      setState(() => _text = index);
    }
  }

  void _moveText(Offset by, Rect place) {
    final index = _moving;
    if (index == null || index >= _edits.texts.length) return;
    if (!_moved) {
      _moved = true;
      _begin();
    }
    final frame = _edits.frame(_source);
    final crop = _edits.crop;
    final old = _edits.texts[index];
    final middle =
        textBounds(old, _source, _edits).center +
        Offset(
          by.dx / place.width * crop.width * frame.width,
          by.dy / place.height * crop.height * frame.height,
        );
    // Never out of what is kept, where it could not be reached again.
    final kept = Offset(
      middle.dx.clamp(crop.left * frame.width, crop.right * frame.width),
      middle.dy.clamp(crop.top * frame.height, crop.bottom * frame.height),
    );
    setState(() {
      _text = index;
      _edits = _edits.copyWith(
        texts: _textsWith(index, old.copyWith(at: _fromFrame(kept))),
      );
    });
  }

  double get _fontSize => _source.shortestSide * (0.03 + 0.12 * _textSize);

  /// Changes the chosen words, if any are.
  void _restyle(EditText Function(EditText) change) {
    final index = _text;
    if (index == null || index >= _edits.texts.length) return;
    _edits = _edits.copyWith(
      texts: _textsWith(index, change(_edits.texts[index])),
    );
  }

  void _drawFrom(Offset at, Rect place) => _change(
    _edits.copyWith(
      strokes: [
        ..._edits.strokes,
        EditStroke(
          points: [_inPicture(at, place)],
          color: _color,
          marker: _brush == _Brush.marker,
          blur: _brush == _Brush.blur,
          width:
              _source.shortestSide *
              (0.004 + 0.03 * _pen) *
              switch (_brush) {
                _Brush.pen => 1,
                _Brush.marker => 2.5,
                _Brush.blur => 4,
              },
        ),
      ],
    ),
  );

  void _drawTo(Offset at, Rect place) {
    final strokes = _edits.strokes;
    if (strokes.isEmpty) return;
    setState(
      () => _edits = _edits.copyWith(
        strokes: [
          ...strokes.take(strokes.length - 1),
          strokes.last.extend(_inPicture(at, place)),
        ],
      ),
    );
  }

  // Tools ----------------------------------------------------------------------------

  Widget _slider({
    required String label,
    required String value,
    required double at,
    required double min,
    required ValueChanged<double> onChanged,
    bool steps = true,
    VoidCallback? onStart,
  }) => Row(
    children: [
      const SizedBox(width: 16),
      SizedBox(width: 84, child: Text(label)),
      Expanded(
        child: Slider(
          value: at,
          min: min,
          semanticFormatterCallback: (_) => '$label $value',
          onChangeStart: (_) {
            if (steps) _begin();
            onStart?.call();
          },
          onChanged: (next) => setState(() => onChanged(next)),
        ),
      ),
      SizedBox(width: 48, child: Text(value, textAlign: TextAlign.end)),
      const SizedBox(width: 16),
    ],
  );

  Widget _strip(List<Widget> children) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Row(spacing: 8, children: children),
  );

  static String _signed(double value) {
    final amount = (value * 100).round();
    return amount > 0 ? '+$amount' : '$amount';
  }

  Widget _options() => switch (_tool) {
    _Tool.crop => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _slider(
          label: 'Straighten',
          value: '${(_edits.angle * 180 / math.pi).round()}°',
          at: _edits.angle / ImageEdits.maxAngle,
          min: -1,
          onChanged: (value) => _edits = _edits.copyWith(
            // A small pull towards level, which is what most people want.
            angle: value.abs() < 0.015 ? 0 : value * ImageEdits.maxAngle,
          ),
        ),
        _strip([
          IconButton(
            tooltip: 'Rotate',
            icon: const Icon(Icons.rotate_right),
            onPressed: () {
              _change(_edits.turnedRight());
              setState(() => _shape = 'Free');
            },
          ),
          IconButton(
            tooltip: 'Flip',
            icon: const Icon(Icons.flip),
            onPressed: () => _change(_edits.mirrored()),
          ),
          for (final (name, _) in _shapes)
            ChoiceChip(
              label: Text(name),
              selected: _shape == name,
              // Chosen again, it would be an undo step that changes nothing.
              onSelected: (on) {
                if (on) _pickShape(name);
              },
            ),
        ]),
      ],
    ),
    _Tool.adjust => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _slider(
          label: _adjustment.label,
          value: _signed(_adjustment.of(_edits)),
          at: _adjustment.of(_edits),
          min: -1,
          onChanged: (value) =>
              _edits = _adjustment.set(_edits, value.abs() < 0.015 ? 0 : value),
        ),
        _strip([
          for (final adjustment in _Adjustment.values)
            ChoiceChip(
              label: Text(adjustment.label),
              selected: _adjustment == adjustment,
              onSelected: (_) => setState(() => _adjustment = adjustment),
            ),
        ]),
      ],
    ),
    // As tall as the names need, however large the text.
    _Tool.filters => _strip([
      for (final filter in PhotoFilter.values)
        Semantics(
          button: true,
          selected: _edits.filter == filter,
          label: filter.label,
          excludeSemantics: true,
          child: InkWell(
            onTap: () {
              if (filter != _edits.filter) {
                _change(_edits.copyWith(filter: filter));
              }
            },
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    border: Border.all(
                      width: 2,
                      color: _edits.filter == filter
                          ? _dark.colorScheme.primary
                          : Colors.transparent,
                    ),
                  ),
                  child: _picture == null
                      ? null
                      : CustomPaint(
                          painter: _FilterPainter(
                            _picture!,
                            ImageEdits(
                              turns: _edits.turns,
                              flipped: _edits.flipped,
                              filter: filter,
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 4),
                Text(filter.label, style: _dark.textTheme.bodySmall),
              ],
            ),
          ),
        ),
    ]),
    _Tool.draw => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _slider(
          label: 'Width',
          value: '${(_pen * 100).round()}',
          at: _pen,
          min: 0,
          steps: false,
          onChanged: (value) => _pen = value,
        ),
        _strip([
          for (final brush in _Brush.values)
            ChoiceChip(
              label: Text(brush.label),
              selected: _brush == brush,
              onSelected: (_) => setState(() => _brush = brush),
            ),
          if (_brush != _Brush.blur)
            ..._swatches(_color, (color) => setState(() => _color = color)),
        ]),
      ],
    ),
    _Tool.text => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _edits.texts.isEmpty
              ? 'Tap the picture to add words.'
              : 'Drag words to move them. Tap them to change them.',
          textAlign: TextAlign.center,
          style: _dark.textTheme.bodySmall,
        ),
        _slider(
          label: 'Size',
          value: '${(_textSize * 100).round()}',
          at: _textSize,
          min: 0,
          steps: false,
          onChanged: (value) {
            // One step back undoes the whole pull of the slider.
            _textSize = value;
            _restyle((text) => text.copyWith(size: _fontSize));
          },
          onStart: () {
            if (_text != null) _begin();
          },
        ),
        _strip(
          _swatches(_textColor, (color) {
            if (_text != null) _begin();
            setState(() {
              _textColor = color;
              _restyle((text) => text.copyWith(color: color));
            });
          }),
        ),
      ],
    ),
  };

  List<Widget> _swatches(Color chosen, ValueChanged<Color> choose) => [
    for (final (index, color) in _colors.indexed)
      IconButton(
        tooltip: const [
          'Red',
          'Orange',
          'Yellow',
          'Green',
          'Blue',
          'White',
          'Black',
        ][index],
        isSelected: chosen == color,
        icon: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              width: chosen == color ? 3 : 1,
              color: chosen == color
                  ? _dark.colorScheme.primary
                  : Colors.white54,
            ),
          ),
        ),
        onPressed: () => choose(color),
      ),
  ];

  /// The controls of the tool in hand. New ones fade in while the panel moves
  /// to their height; the old ones are gone at once.
  Widget _toolControls(BuildContext context) {
    final duration = PortaMotion.of(context);
    // AnimatedSize cannot take no time at all.
    if (duration == Duration.zero) return _options();
    return AnimatedSize(
      duration: duration,
      curve: PortaMotion.move,
      alignment: Alignment.bottomCenter,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(_tool),
        tween: Tween(begin: 0, end: 1),
        duration: duration,
        curve: PortaMotion.enter,
        builder: (context, opacity, child) =>
            Opacity(opacity: opacity, child: child),
        child: _options(),
      ),
    );
  }

  Widget _tools() => Row(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: [
      for (final tool in _Tool.values)
        Expanded(
          child: Semantics(
            selected: _tool == tool,
            button: true,
            child: InkWell(
              onTap: () => setState(() => _tool = tool),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      tool.icon,
                      color: _tool == tool ? _dark.colorScheme.primary : null,
                    ),
                    Text(
                      tool.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _dark.textTheme.labelMedium?.copyWith(
                        color: _tool == tool ? _dark.colorScheme.primary : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // A phone on its side has height only for the picture.
    final beside = size.width > size.height && size.height < 560;
    final panel = Material(
      color: _dark.colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        left: !beside,
        child: AbsorbPointer(
          absorbing: _saving || _picture == null,
          child: beside
              ? SizedBox(
                  width: 320,
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: SingleChildScrollView(
                            child: _toolControls(context),
                          ),
                        ),
                      ),
                      _tools(),
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 8),
                    _toolControls(context),
                    _tools(),
                  ],
                ),
        ),
      ),
    );
    final picture = Expanded(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AbsorbPointer(absorbing: _saving, child: _canvas()),
            if (_saving)
              const ColoredBox(
                color: Color(0x88000000),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
    return Theme(
      data: _dark,
      child: PopScope(
        canPop: !_saving && _edits.unchanged,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && !_saving) unawaited(_leave());
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: _dark.colorScheme.surfaceContainer,
            leading: const CloseButton(),
            // Or the title does not fit beside the actions on a narrow phone.
            titleSpacing: 0,
            title: const Text('Edit'),
            actions: [
              IconButton(
                tooltip: 'Undo',
                icon: const Icon(Icons.undo),
                onPressed: _past.isEmpty || _saving ? null : _undo,
              ),
              IconButton(
                tooltip: 'Redo',
                icon: const Icon(Icons.redo),
                onPressed: _future.isEmpty || _saving ? null : _redo,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                // About as large as the title beside it may grow, or the bar
                // is wider than the phone.
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: FilledButton(
                    onPressed: _edits.unchanged || _saving ? null : _save,
                    child: const Text('Save copy'),
                  ),
                ),
              ),
            ],
          ),
          body: beside
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [picture, panel],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [picture, panel],
                ),
        ),
      ),
    );
  }
}

class _EditorPainter extends CustomPainter {
  const _EditorPainter({
    required this.picture,
    required this.edits,
    required this.region,
    required this.place,
    required this.crop,
    required this.accent,
  });

  final ui.Image picture;
  final ImageEdits edits;
  final Rect region;
  final Rect place;

  /// The crop frame on screen, while cropping.
  final Rect? crop;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..translate(place.left, place.top);
    paintEdited(canvas, place.size, picture, edits, region: region);
    canvas.restore();
    final crop = this.crop;
    if (crop == null) return;
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(place)
        ..addRect(crop),
      Paint()..color = const Color(0x99000000),
    );
    final thin = Paint()
      ..color = const Color(0x88FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = crop.left + crop.width * i / 3;
      final y = crop.top + crop.height * i / 3;
      canvas
        ..drawLine(Offset(x, crop.top), Offset(x, crop.bottom), thin)
        ..drawLine(Offset(crop.left, y), Offset(crop.right, y), thin);
    }
    canvas.drawRect(
      crop,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final corner = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    final arm = math.min(22.0, crop.shortestSide / 3);
    for (final (at, x, y) in [
      (crop.topLeft, 1, 1),
      (crop.topRight, -1, 1),
      (crop.bottomLeft, 1, -1),
      (crop.bottomRight, -1, -1),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(at.dx + arm * x, at.dy)
          ..lineTo(at.dx, at.dy)
          ..lineTo(at.dx, at.dy + arm * y),
        corner,
      );
    }
  }

  @override
  bool shouldRepaint(_EditorPainter old) =>
      old.picture != picture ||
      old.edits != edits ||
      old.region != region ||
      old.place != place ||
      old.crop != crop;
}

/// A square from the middle of the picture with a filter on it.
class _FilterPainter extends CustomPainter {
  const _FilterPainter(this.picture, this.edits);

  final ui.Image picture;
  final ImageEdits edits;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = edits.frame(
      Size(picture.width.toDouble(), picture.height.toDouble()),
    );
    final side = frame.shortestSide;
    paintEdited(
      canvas,
      size,
      picture,
      edits,
      region: Rect.fromCenter(
        center: const Offset(0.5, 0.5),
        width: side / frame.width,
        height: side / frame.height,
      ),
    );
  }

  @override
  bool shouldRepaint(_FilterPainter old) =>
      old.picture != picture ||
      old.edits.turns != edits.turns ||
      old.edits.flipped != edits.flipped;
}
