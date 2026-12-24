import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// A look applied to the whole picture, as a colour matrix.
enum PhotoFilter {
  none('Original', null),
  vivid('Vivid', [
    1.32, -0.21, -0.02, 0, -6, //
    -0.09, 1.20, -0.02, 0, -6,
    -0.09, -0.21, 1.39, 0, -6,
    0, 0, 0, 1, 0,
  ]),
  warm('Warm', [
    1.10, 0, 0, 0, 8, //
    0, 1.02, 0, 0, 3,
    0, 0, 0.86, 0, 0,
    0, 0, 0, 1, 0,
  ]),
  cool('Cool', [
    0.88, 0, 0, 0, 0, //
    0, 1.00, 0, 0, 2,
    0, 0, 1.12, 0, 8,
    0, 0, 0, 1, 0,
  ]),
  fade('Fade', [
    0.80, 0.06, 0.02, 0, 28, //
    0.04, 0.82, 0.02, 0, 28,
    0.04, 0.06, 0.78, 0, 30,
    0, 0, 0, 1, 0,
  ]),
  sepia('Sepia', [
    0.393, 0.769, 0.189, 0, 0, //
    0.349, 0.686, 0.168, 0, 0,
    0.272, 0.534, 0.131, 0, 0,
    0, 0, 0, 1, 0,
  ]),
  mono('Mono', [
    0.213, 0.715, 0.072, 0, 0, //
    0.213, 0.715, 0.072, 0, 0,
    0.213, 0.715, 0.072, 0, 0,
    0, 0, 0, 1, 0,
  ]),
  noir('Noir', [
    0.32, 1.07, 0.11, 0, -58, //
    0.32, 1.07, 0.11, 0, -58,
    0.32, 1.07, 0.11, 0, -58,
    0, 0, 0, 1, 0,
  ]);

  const PhotoFilter(this.label, this.matrix);

  final String label;
  final List<double>? matrix;
}

/// One line drawn on the picture. Points and width are in the picture's own
/// pixels, so a line stays on what it marks when the picture is turned.
@immutable
class EditStroke {
  const EditStroke({
    required this.points,
    required this.color,
    required this.width,
    this.marker = false,
  });

  final List<Offset> points;
  final Color color;
  final double width;

  /// See-through, like a highlighter.
  final bool marker;

  EditStroke extend(Offset point) => EditStroke(
    points: [...points, point],
    color: color,
    width: width,
    marker: marker,
  );
}

const _identity = <double>[
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0,
];

/// [b] applied after [a].
List<double> _then(List<double> a, List<double> b) => [
  for (var row = 0; row < 4; row++)
    for (var column = 0; column < 5; column++)
      b[row * 5] * a[column] +
          b[row * 5 + 1] * a[5 + column] +
          b[row * 5 + 2] * a[10 + column] +
          b[row * 5 + 3] * a[15 + column] +
          (column == 4 ? b[row * 5 + 4] : 0),
];

/// Everything done to a picture. The picture itself is never touched: this is
/// drawn over it on screen, and once more into a new file when saving.
@immutable
class ImageEdits {
  const ImageEdits({
    this.turns = 0,
    this.flipped = false,
    this.angle = 0,
    this.crop = whole,
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.warmth = 0,
    this.filter = PhotoFilter.none,
    this.strokes = const [],
  });

  static const whole = Rect.fromLTRB(0, 0, 1, 1);

  /// The furthest a picture can be straightened, in radians.
  static const maxAngle = math.pi / 4;

  /// Clockwise quarter turns, before [flipped].
  final int turns;
  final bool flipped;

  /// Straightening, clockwise in radians. The picture grows to fill its frame.
  final double angle;

  /// What is kept, as parts (0 to 1) of the turned picture.
  final Rect crop;

  // Each from -1 to 1.
  final double brightness;
  final double contrast;
  final double saturation;
  final double warmth;

  final PhotoFilter filter;
  final List<EditStroke> strokes;

  ImageEdits copyWith({
    int? turns,
    bool? flipped,
    double? angle,
    Rect? crop,
    double? brightness,
    double? contrast,
    double? saturation,
    double? warmth,
    PhotoFilter? filter,
    List<EditStroke>? strokes,
  }) => ImageEdits(
    turns: turns ?? this.turns,
    flipped: flipped ?? this.flipped,
    angle: angle ?? this.angle,
    crop: crop ?? this.crop,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    warmth: warmth ?? this.warmth,
    filter: filter ?? this.filter,
    strokes: strokes ?? this.strokes,
  );

  /// A quarter turn clockwise as seen, taking the crop along.
  ImageEdits turnedRight() => copyWith(
    turns: (turns + (flipped ? 3 : 1)) % 4,
    crop: Rect.fromLTRB(1 - crop.bottom, crop.left, 1 - crop.top, crop.right),
  );

  /// Mirrored left to right as seen.
  ImageEdits mirrored() => copyWith(
    flipped: !flipped,
    angle: -angle,
    crop: Rect.fromLTRB(1 - crop.right, crop.top, 1 - crop.left, crop.bottom),
  );

  /// The size of the turned picture, before cropping.
  Size frame(Size picture) => turns.isOdd ? picture.flipped : picture;

  /// The size of the result, in the picture's pixels.
  Size result(Size picture) {
    final size = frame(picture);
    return Size(
      math.max(1, (size.width * crop.width).roundToDouble()),
      math.max(1, (size.height * crop.height).roundToDouble()),
    );
  }

  /// From the picture's pixels to the turned frame's.
  Matrix4 toFrame(Size picture) {
    final size = frame(picture);
    final sine = math.sin(angle).abs();
    final cover =
        math.cos(angle) +
        sine * math.max(size.width / size.height, size.height / size.width);
    return Matrix4.identity()
      ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
      ..rotateZ(angle)
      ..scaleByDouble(flipped ? -cover : cover, cover, 1, 1)
      ..rotateZ(turns * math.pi / 2)
      ..translateByDouble(-picture.width / 2, -picture.height / 2, 0, 1);
  }

  /// The colour changes as one matrix, or null when there are none.
  List<double>? get colors {
    var matrix = filter.matrix ?? _identity;
    if (brightness != 0) {
      final by = math.pow(2, brightness * 0.9).toDouble();
      matrix = _then(matrix, [
        by, 0, 0, 0, 0, //
        0, by, 0, 0, 0,
        0, 0, by, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    }
    if (contrast != 0) {
      final by = contrast > 0 ? 1 + contrast : 1 + contrast * 0.7;
      final shift = 128 * (1 - by);
      matrix = _then(matrix, [
        by, 0, 0, 0, shift, //
        0, by, 0, 0, shift,
        0, 0, by, 0, shift,
        0, 0, 0, 1, 0,
      ]);
    }
    if (saturation != 0) {
      final keep = 1 + saturation;
      final r = 0.213 * (1 - keep);
      final g = 0.715 * (1 - keep);
      final b = 0.072 * (1 - keep);
      matrix = _then(matrix, [
        r + keep, g, b, 0, 0, //
        r, g + keep, b, 0, 0,
        r, g, b + keep, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    }
    if (warmth != 0) {
      matrix = _then(matrix, [
        1 + warmth * 0.18, 0, 0, 0, 0, //
        0, 1 + warmth * 0.03, 0, 0, 0,
        0, 0, 1 - warmth * 0.22, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    }
    return identical(matrix, _identity) ? null : matrix;
  }

  /// Whether saving would give the same picture.
  bool get unchanged =>
      turns == 0 &&
      !flipped &&
      angle == 0 &&
      crop == whole &&
      colors == null &&
      strokes.isEmpty;
}

/// Draws [region] (parts of the turned frame) of the edited picture so that it
/// fills [size]. Both the screen and the saved file come from here.
void paintEdited(
  Canvas canvas,
  Size size,
  ui.Image picture,
  ImageEdits edits, {
  Rect? region,
  FilterQuality quality = FilterQuality.medium,
}) {
  final source = Size(picture.width.toDouble(), picture.height.toDouble());
  final frame = edits.frame(source);
  final part = region ?? edits.crop;
  canvas
    ..save()
    ..clipRect(Offset.zero & size)
    ..scale(
      size.width / (part.width * frame.width),
      size.height / (part.height * frame.height),
    )
    ..translate(-part.left * frame.width, -part.top * frame.height)
    ..clipRect(Offset.zero & frame)
    ..transform(edits.toFrame(source).storage);
  final colors = edits.colors;
  canvas.drawImage(
    picture,
    Offset.zero,
    Paint()
      ..filterQuality = quality
      ..colorFilter = colors == null ? null : ColorFilter.matrix(colors),
  );
  for (final stroke in edits.strokes) {
    final paint = Paint()
      ..color = stroke.marker
          ? stroke.color.withValues(alpha: 0.4)
          : stroke.color
      ..strokeWidth = stroke.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final points = stroke.points;
    if (points.length == 1) {
      canvas.drawPoints(ui.PointMode.points, points, paint);
      continue;
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final middle = (points[i] + points[i + 1]) / 2;
      path.quadraticBezierTo(points[i].dx, points[i].dy, middle.dx, middle.dy);
    }
    path.lineTo(points.last.dx, points.last.dy);
    canvas.drawPath(path, paint);
  }
  canvas.restore();
}

/// The edited picture at full size.
Future<ui.Image> renderEdited(ui.Image picture, ImageEdits edits) async {
  final size = edits.result(
    Size(picture.width.toDouble(), picture.height.toDouble()),
  );
  final recorder = ui.PictureRecorder();
  paintEdited(
    Canvas(recorder),
    size,
    picture,
    edits,
    quality: FilterQuality.high,
  );
  final drawing = recorder.endRecording();
  try {
    return await drawing.toImage(size.width.toInt(), size.height.toInt());
  } finally {
    drawing.dispose();
  }
}

// Cropping ------------------------------------------------------------------------

/// The part of the crop frame a finger holds: -1 is left or top, 1 is right or
/// bottom, 0 neither. Both 0 moves the whole frame.
typedef CropGrip = ({int x, int y});

const _smallest = 0.06;

/// The grip at [at] for a crop drawn at [crop], both in screen pixels. Null
/// when the finger is outside.
CropGrip? gripAt(Offset at, Rect crop, {double reach = 28}) {
  if (!crop.inflate(reach).contains(at)) return null;
  // Small frames keep a middle to move them by.
  final x = math.min(reach, crop.width / 3);
  final y = math.min(reach, crop.height / 3);
  return (
    x: at.dx < crop.left + x
        ? -1
        : at.dx > crop.right - x
        ? 1
        : 0,
    y: at.dy < crop.top + y
        ? -1
        : at.dy > crop.bottom - y
        ? 1
        : 0,
  );
}

/// Moves [grip] of [crop] by [by], all as parts of the frame. With [ratio]
/// (width by height, also in parts) the shape is kept.
Rect dragCrop(Rect crop, CropGrip grip, Offset by, {double? ratio}) {
  if (grip.x == 0 && grip.y == 0) {
    return crop.shift(
      Offset(
        math.max(-crop.left, math.min(by.dx, 1 - crop.right)),
        math.max(-crop.top, math.min(by.dy, 1 - crop.bottom)),
      ),
    );
  }
  var left = crop.left;
  var top = crop.top;
  var right = crop.right;
  var bottom = crop.bottom;
  // A shape on a long panorama can start out smaller than that.
  final minWidth = math.min(_smallest, crop.width);
  final minHeight = math.min(_smallest, crop.height);
  if (grip.x < 0) left = math.max(0, math.min(left + by.dx, right - minWidth));
  if (grip.x > 0) right = math.min(1, math.max(right + by.dx, left + minWidth));
  if (grip.y < 0) top = math.max(0, math.min(top + by.dy, bottom - minHeight));
  if (grip.y > 0) {
    bottom = math.min(1, math.max(bottom + by.dy, top + minHeight));
  }
  if (ratio == null) return Rect.fromLTRB(left, top, right, bottom);

  // The side opposite the finger stays; the shape decides the rest.
  final roomX = grip.x < 0 ? crop.right : 1 - crop.left;
  final roomY = grip.y < 0 ? crop.bottom : 1 - crop.top;
  var width = grip.x == 0 ? (bottom - top) * ratio : right - left;
  width = math.max(width, math.max(minWidth, minHeight * ratio));
  width = math.min(width, math.min(roomX, roomY * ratio));
  final height = width / ratio;
  final x = grip.x < 0 ? crop.right - width : crop.left;
  final y = grip.y < 0 ? crop.bottom - height : crop.top;
  return Rect.fromLTWH(x, y, width, height);
}

/// The largest crop of shape [ratio] around the middle of [crop].
Rect cropOfShape(Rect crop, double ratio) {
  final width = math.min(1.0, ratio);
  final height = width / ratio;
  final center = Offset(
    crop.center.dx.clamp(width / 2, 1 - width / 2),
    crop.center.dy.clamp(height / 2, 1 - height / 2),
  );
  return Rect.fromCenter(center: center, width: width, height: height);
}
