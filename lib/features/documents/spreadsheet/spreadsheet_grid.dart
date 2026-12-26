import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'sheet_model.dart';

/// Positions of every column and row edge, in unscaled pixels. Hidden rows
/// and columns have no size. Only the used area plus a margin is measured.
class GridGeometry {
  GridGeometry(this.sheet)
    : columns = math.min(maxColumns, math.max(sheet.usedColumns + 8, 26)),
      rows = math.min(maxRows, math.max(sheet.usedRows + 40, 100)) {
    columnEdges = Float64List(columns + 1);
    for (var c = 0; c < columns; c++) {
      final width = sheet.hiddenColumns.contains(c)
          ? 0.0
          : sheet.columnWidths[c] ?? defaultColumnWidth;
      columnEdges[c + 1] = columnEdges[c] + width;
    }
    rowEdges = Float64List(rows + 1);
    for (var r = 0; r < rows; r++) {
      final height = sheet.hiddenRows.contains(r)
          ? 0.0
          : sheet.rowHeights[r] ?? defaultRowHeight;
      rowEdges[r + 1] = rowEdges[r] + height;
    }
    frozenColumns = math.min(sheet.frozenColumns, columns);
    frozenRows = math.min(sheet.frozenRows, rows);
    // Merge lookups, kept only when the merged area is modest.
    var area = 0;
    for (final merge in sheet.merges) {
      area += (merge.bottom - merge.top + 1) * (merge.right - merge.left + 1);
    }
    if (area <= 200000) {
      for (final merge in sheet.merges) {
        origins[cellKey(merge.top, merge.left)] = merge;
        for (var r = merge.top; r <= merge.bottom; r++) {
          for (var c = merge.left; c <= merge.right; c++) {
            covered.add(cellKey(r, c));
          }
        }
      }
    } else {
      mergesSkipped = true;
    }
  }

  final Worksheet sheet;
  final int columns;
  final int rows;
  late final Float64List columnEdges;
  late final Float64List rowEdges;
  late final int frozenColumns;
  late final int frozenRows;
  final origins = <int, CellRange>{};
  final covered = <int>{};
  bool mergesSkipped = false;

  double get width => columnEdges[columns];
  double get height => rowEdges[rows];
  double get frozenWidth => columnEdges[frozenColumns];
  double get frozenHeight => rowEdges[frozenRows];

  /// The index whose span contains [position] in [edges].
  static int indexAt(Float64List edges, double position) {
    var low = 0;
    var high = edges.length - 2;
    if (position <= 0) return 0;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (edges[mid] <= position) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  Rect cellRect(int row, int column) {
    final merge = origins[cellKey(row, column)];
    final bottom = merge?.bottom ?? row;
    final right = merge?.right ?? column;
    return Rect.fromLTRB(
      columnEdges[column],
      rowEdges[row],
      columnEdges[math.min(right + 1, columns)],
      rowEdges[math.min(bottom + 1, rows)],
    );
  }
}

/// Commands for the grid from the screen around it.
class GridController extends ChangeNotifier {
  _SpreadsheetGridState? _state;

  double get scale => _state?._scale ?? 1;

  void reveal(int row, int column) => _state?._reveal(row, column);
  void zoomBy(double factor) =>
      _state?._zoomAround(null, (_state?._scale ?? 1) * factor);
  void resetZoom() => _state?._zoomAround(null, 1);
}

class SpreadsheetGrid extends StatefulWidget {
  const SpreadsheetGrid({
    super.key,
    required this.sheet,
    required this.controller,
    this.selected,
    required this.onSelect,
  });

  final Worksheet sheet;
  final GridController controller;
  final (int, int)? selected;
  final ValueChanged<(int, int)> onSelect;

  @override
  State<SpreadsheetGrid> createState() => _SpreadsheetGridState();
}

class _SpreadsheetGridState extends State<SpreadsheetGrid>
    with SingleTickerProviderStateMixin {
  static const minScale = 0.3;
  static const maxScale = 4.0;
  static const headerHeight = 24.0;

  late GridGeometry _geometry = GridGeometry(widget.sheet);
  final _painters = <int, TextPainter>{};

  /// In a dark theme, cells the file did not fill are drawn dark, so their
  /// text is made light. Filled cells keep the file's own colours.
  bool _dark = false;

  Color _textColour(CellStyle style) {
    final own = style.color;
    if (!_dark || style.fill != null) return Color(own ?? 0xFF000000);
    if (own == null) return const Color(0xFFE8E3DD);
    final colour = Color(own);
    return colour.computeLuminance() < 0.25
        ? Color.lerp(colour, const Color(0xFFFFFFFF), 0.6)!
        : colour;
  }

  Offset _offset = Offset.zero;
  double _scale = 1;
  Size _size = Size.zero;

  // Gesture state.
  double _startScale = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  int _pointers = 0;
  late final Ticker _ticker = createTicker(_tick);
  FrictionSimulation? _flingX;
  FrictionSimulation? _flingY;
  Duration _flingStart = Duration.zero;

  double get _rowHeaderWidth {
    final digits = (_geometry.rows).toString().length;
    return 14.0 + digits * 8;
  }

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
  }

  @override
  void didUpdateWidget(covariant SpreadsheetGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._state = null;
      widget.controller._state = this;
    }
    if (!identical(oldWidget.sheet, widget.sheet)) {
      _geometry = GridGeometry(widget.sheet);
      _disposePainters();
      _offset = Offset.zero;
    }
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _ticker.dispose();
    _disposePainters();
    super.dispose();
  }

  void _disposePainters() {
    for (final painter in _painters.values) {
      painter.dispose();
    }
    _painters.clear();
  }

  // Geometry of the scrolling area -------------------------------------------

  Size get _scrollViewport {
    final width =
        (_size.width - _rowHeaderWidth - _geometry.frozenWidth * _scale) /
        _scale;
    final height =
        (_size.height - headerHeight - _geometry.frozenHeight * _scale) /
        _scale;
    return Size(math.max(0, width), math.max(0, height));
  }

  Offset _clamp(Offset offset) {
    final viewport = _scrollViewport;
    final maxX = math.max(
      0.0,
      _geometry.width - _geometry.frozenWidth - viewport.width,
    );
    final maxY = math.max(
      0.0,
      _geometry.height - _geometry.frozenHeight - viewport.height,
    );
    return Offset(offset.dx.clamp(0.0, maxX), offset.dy.clamp(0.0, maxY));
  }

  /// The content point under a screen point in the scrolling area.
  Offset _contentAt(Offset local, {double? scale, Offset? offset}) {
    final s = scale ?? _scale;
    final o = offset ?? _offset;
    return Offset(
      _geometry.frozenWidth +
          o.dx +
          (local.dx - _rowHeaderWidth - _geometry.frozenWidth * s) / s,
      _geometry.frozenHeight +
          o.dy +
          (local.dy - headerHeight - _geometry.frozenHeight * s) / s,
    );
  }

  void _zoomAround(Offset? focal, double scale) {
    final next = scale.clamp(minScale, maxScale);
    final point = focal ?? Offset(_size.width / 2, _size.height / 2);
    final content = _contentAt(point);
    setState(() {
      _scale = next;
      _offset = _clamp(
        Offset(
          content.dx -
              _geometry.frozenWidth -
              (point.dx - _rowHeaderWidth - _geometry.frozenWidth * next) /
                  next,
          content.dy -
              _geometry.frozenHeight -
              (point.dy - headerHeight - _geometry.frozenHeight * next) / next,
        ),
      );
    });
  }

  void _reveal(int row, int column) {
    if (row >= _geometry.rows || column >= _geometry.columns) return;
    final rect = _geometry.cellRect(row, column);
    final viewport = _scrollViewport;
    var dx = _offset.dx;
    var dy = _offset.dy;
    if (column >= _geometry.frozenColumns) {
      final left = rect.left - _geometry.frozenWidth;
      final right = rect.right - _geometry.frozenWidth;
      if (left < dx) dx = left;
      if (right > dx + viewport.width) {
        dx = math.min(left, right - viewport.width);
      }
    }
    if (row >= _geometry.frozenRows) {
      final top = rect.top - _geometry.frozenHeight;
      final bottom = rect.bottom - _geometry.frozenHeight;
      if (top < dy) dy = top;
      if (bottom > dy + viewport.height) {
        dy = math.min(top, bottom - viewport.height);
      }
    }
    setState(() => _offset = _clamp(Offset(dx, dy)));
  }

  // Gestures ----------------------------------------------------------------

  void _stopFling() {
    if (_ticker.isActive) _ticker.stop();
    _flingX = null;
    _flingY = null;
  }

  void _scaleStart(ScaleStartDetails details) {
    _stopFling();
    _startScale = _scale;
    _startOffset = _offset;
    _startFocal = details.localFocalPoint;
    _pointers = details.pointerCount;
  }

  void _scaleUpdate(ScaleUpdateDetails details) {
    _pointers = math.max(_pointers, details.pointerCount);
    final next = (_startScale * details.scale).clamp(minScale, maxScale);
    // Keep the content under the starting focal point under the fingers.
    final content = _contentAt(
      _startFocal,
      scale: _startScale,
      offset: _startOffset,
    );
    final focal = details.localFocalPoint;
    setState(() {
      _scale = next;
      _offset = _clamp(
        Offset(
          content.dx -
              _geometry.frozenWidth -
              (focal.dx - _rowHeaderWidth - _geometry.frozenWidth * next) /
                  next,
          content.dy -
              _geometry.frozenHeight -
              (focal.dy - headerHeight - _geometry.frozenHeight * next) / next,
        ),
      );
    });
  }

  void _scaleEnd(ScaleEndDetails details) {
    if (_pointers > 1 || MediaQuery.disableAnimationsOf(context)) return;
    final velocity = details.velocity.pixelsPerSecond / _scale;
    if (velocity.distance < 50) return;
    _flingX = FrictionSimulation(0.05, _offset.dx, -velocity.dx);
    _flingY = FrictionSimulation(0.05, _offset.dy, -velocity.dy);
    _flingStart = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    if (_flingStart == Duration.zero) _flingStart = elapsed;
    final seconds = (elapsed - _flingStart).inMicroseconds / 1e6;
    final x = _flingX;
    final y = _flingY;
    if (x == null || y == null) return;
    final next = _clamp(Offset(x.x(seconds), y.x(seconds)));
    setState(() => _offset = next);
    if (x.isDone(seconds) && y.isDone(seconds)) _stopFling();
  }

  void _pointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final zoom =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (zoom) {
      _zoomAround(
        event.localPosition,
        _scale * (event.scrollDelta.dy > 0 ? 0.9 : 1.1),
      );
      return;
    }
    final delta = HardwareKeyboard.instance.isShiftPressed
        ? Offset(event.scrollDelta.dy, event.scrollDelta.dx)
        : event.scrollDelta;
    setState(() => _offset = _clamp(_offset + delta / _scale));
  }

  void _tap(TapUpDetails details) {
    final local = details.localPosition;
    if (local.dx < _rowHeaderWidth || local.dy < headerHeight) return;
    final frozenRight = _rowHeaderWidth + _geometry.frozenWidth * _scale;
    final frozenBottom = headerHeight + _geometry.frozenHeight * _scale;
    final x = local.dx < frozenRight
        ? (local.dx - _rowHeaderWidth) / _scale
        : _contentAt(local).dx;
    final y = local.dy < frozenBottom
        ? (local.dy - headerHeight) / _scale
        : _contentAt(local).dy;
    if (x >= _geometry.width || y >= _geometry.height) return;
    var row = GridGeometry.indexAt(_geometry.rowEdges, y);
    var column = GridGeometry.indexAt(_geometry.columnEdges, x);
    // A tap inside a merged area selects its first cell.
    for (final merge in _geometry.origins.values) {
      if (merge.contains(row, column)) {
        row = merge.top;
        column = merge.left;
        break;
      }
    }
    widget.onSelect((row, column));
  }

  TextPainter _painterFor(
    int key,
    SheetCell cell,
    CellStyle style,
    double width,
  ) {
    final cached = _painters[key];
    if (cached != null) return cached;
    if (_painters.length > 4000) _disposePainters();
    final painter = TextPainter(
      text: TextSpan(
        text: cell.text,
        style: TextStyle(
          fontSize: (style.fontSize ?? 11) * 1.22,
          fontWeight: style.bold ? FontWeight.bold : FontWeight.normal,
          fontStyle: style.italic ? FontStyle.italic : FontStyle.normal,
          decoration: style.underline ? TextDecoration.underline : null,
          color: _textColour(style),
          height: 1.15,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: style.wrap ? null : 1,
    )..layout(maxWidth: style.wrap ? math.max(1, width - 6) : double.infinity);
    _painters[key] = painter;
    return painter;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    if (dark != _dark) {
      _dark = dark;
      _disposePainters();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size != _size) {
          _size = size;
          _offset = _clamp(_offset);
        }
        return Listener(
          onPointerSignal: _pointerSignal,
          onPointerDown: (_) => _stopFling(),
          child: GestureDetector(
            onScaleStart: _scaleStart,
            onScaleUpdate: _scaleUpdate,
            onScaleEnd: _scaleEnd,
            onTapUp: _tap,
            child: ClipRect(
              child: CustomPaint(
                size: size,
                painter: _GridPainter(
                  state: this,
                  headerColor: colors.surfaceContainerHigh,
                  headerText: colors.onSurfaceVariant,
                  selection: colors.primary,
                  dark: dark,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.state,
    required this.headerColor,
    required this.headerText,
    required this.selection,
    required this.dark,
  }) : offset = state._offset,
       scale = state._scale,
       selected = state.widget.selected,
       sheet = state.widget.sheet;

  final _SpreadsheetGridState state;
  final Color headerColor;
  final Color headerText;
  final Color selection;
  final bool dark;
  final Offset offset;
  final double scale;
  final (int, int)? selected;
  final Worksheet sheet;

  late final _grid = Paint()
    ..color = Color(dark ? 0xFF3D3935 : 0xFFD9D9D9)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0;
  late final _paper = Paint()..color = Color(dark ? 0xFF1B1917 : 0xFFFFFFFF);

  @override
  void paint(Canvas canvas, Size size) {
    final geometry = state._geometry;
    final headerWidth = state._rowHeaderWidth;
    const headerHeight = _SpreadsheetGridState.headerHeight;
    final frozenW = geometry.frozenWidth * scale;
    final frozenH = geometry.frozenHeight * scale;

    canvas.drawRect(Offset.zero & size, _paper);

    final scrollColumns = _visible(
      geometry.columnEdges,
      geometry.frozenWidth + offset.dx,
      (size.width - headerWidth - frozenW) / scale,
      geometry.frozenColumns,
    );
    final scrollRows = _visible(
      geometry.rowEdges,
      geometry.frozenHeight + offset.dy,
      (size.height - headerHeight - frozenH) / scale,
      geometry.frozenRows,
    );
    final frozenColumns = (0, geometry.frozenColumns - 1);
    final frozenRows = (0, geometry.frozenRows - 1);

    // Main area, then frozen strips, then the frozen corner.
    _region(
      canvas,
      Rect.fromLTRB(
        headerWidth + frozenW,
        headerHeight + frozenH,
        size.width,
        size.height,
      ),
      scrollRows,
      scrollColumns,
      Offset(
        geometry.frozenWidth + offset.dx,
        geometry.frozenHeight + offset.dy,
      ),
    );
    if (geometry.frozenRows > 0) {
      _region(
        canvas,
        Rect.fromLTRB(
          headerWidth + frozenW,
          headerHeight,
          size.width,
          headerHeight + frozenH,
        ),
        frozenRows,
        scrollColumns,
        Offset(geometry.frozenWidth + offset.dx, 0),
      );
    }
    if (geometry.frozenColumns > 0) {
      _region(
        canvas,
        Rect.fromLTRB(
          headerWidth,
          headerHeight + frozenH,
          headerWidth + frozenW,
          size.height,
        ),
        scrollRows,
        frozenColumns,
        Offset(0, geometry.frozenHeight + offset.dy),
      );
    }
    if (geometry.frozenRows > 0 && geometry.frozenColumns > 0) {
      _region(
        canvas,
        Rect.fromLTRB(
          headerWidth,
          headerHeight,
          headerWidth + frozenW,
          headerHeight + frozenH,
        ),
        frozenRows,
        frozenColumns,
        Offset.zero,
      );
    }
    _headers(
      canvas,
      size,
      scrollRows,
      scrollColumns,
      frozenRows,
      frozenColumns,
    );
    // Frozen pane dividers.
    final divider = Paint()
      ..color = const Color(0xFF9E9E9E)
      ..strokeWidth = 1.5;
    if (geometry.frozenRows > 0) {
      canvas.drawLine(
        Offset(headerWidth, headerHeight + frozenH),
        Offset(size.width, headerHeight + frozenH),
        divider,
      );
    }
    if (geometry.frozenColumns > 0) {
      canvas.drawLine(
        Offset(headerWidth + frozenW, headerHeight),
        Offset(headerWidth + frozenW, size.height),
        divider,
      );
    }
  }

  /// The first and last index visible from [start] over [extent], never
  /// including the frozen ones.
  (int, int) _visible(
    Float64List edges,
    double start,
    double extent,
    int frozen,
  ) {
    if (extent <= 0) return (0, -1);
    final first = math.max(frozen, GridGeometry.indexAt(edges, start));
    final last = GridGeometry.indexAt(edges, start + extent);
    return (first, math.min(last, edges.length - 2));
  }

  void _region(
    Canvas canvas,
    Rect screen,
    (int, int) rows,
    (int, int) columns,
    Offset origin,
  ) {
    if (screen.isEmpty || rows.$2 < rows.$1 || columns.$2 < columns.$1) return;
    final geometry = state._geometry;
    canvas.save();
    canvas.clipRect(screen);
    canvas.translate(screen.left, screen.top);
    canvas.scale(scale);
    canvas.translate(-origin.dx, -origin.dy);
    final left = geometry.columnEdges[columns.$1];
    final right = geometry.columnEdges[columns.$2 + 1];
    final top = geometry.rowEdges[rows.$1];
    final bottom = geometry.rowEdges[rows.$2 + 1];

    // Fills.
    for (var r = rows.$1; r <= rows.$2; r++) {
      for (var c = columns.$1; c <= columns.$2; c++) {
        final cell = sheet.cell(r, c);
        if (cell == null) continue;
        final fill = sheet.styleOf(cell).fill;
        if (fill == null || geometry.covered.contains(cellKey(r, c))) continue;
        canvas.drawRect(geometry.cellRect(r, c), Paint()..color = Color(fill));
      }
    }
    // Grid lines.
    for (var c = columns.$1; c <= columns.$2 + 1; c++) {
      final x = geometry.columnEdges[c];
      canvas.drawLine(Offset(x, top), Offset(x, bottom), _grid);
    }
    for (var r = rows.$1; r <= rows.$2 + 1; r++) {
      final y = geometry.rowEdges[r];
      canvas.drawLine(Offset(left, y), Offset(right, y), _grid);
    }
    // Merged areas cover the lines inside them.
    final visible = Rect.fromLTRB(left, top, right, bottom);
    for (final merge in geometry.origins.values) {
      final rect = geometry.cellRect(merge.top, merge.left);
      if (!rect.overlaps(visible)) continue;
      final cell = sheet.cell(merge.top, merge.left);
      final fill = cell == null ? null : sheet.styleOf(cell).fill;
      canvas.drawRect(
        rect,
        fill == null ? _paper : (Paint()..color = Color(fill)),
      );
      canvas.drawRect(rect, _grid);
      if (cell != null && cell.text.isNotEmpty) {
        _text(canvas, merge.top, merge.left, cell, rect, rect);
      }
    }
    // Text.
    for (var r = rows.$1; r <= rows.$2; r++) {
      if (sheet.hiddenRows.contains(r)) continue;
      for (var c = columns.$1; c <= columns.$2; c++) {
        final key = cellKey(r, c);
        if (geometry.covered.contains(key)) continue;
        final cell = sheet.cells[key];
        if (cell == null || cell.text.isEmpty) continue;
        final rect = geometry.cellRect(r, c);
        var clip = rect;
        final style = sheet.styleOf(cell);
        final textLike = cell.kind == CellKind.text;
        if (textLike &&
            !style.wrap &&
            (style.align == CellAlign.general ||
                style.align == CellAlign.left)) {
          // Long text runs over empty cells to its right, as in Excel.
          var next = c + 1;
          while (next < geometry.columns &&
              next <= c + 12 &&
              sheet.cells[cellKey(r, next)] == null &&
              !geometry.covered.contains(cellKey(r, next))) {
            next++;
          }
          clip = Rect.fromLTRB(
            rect.left,
            rect.top,
            geometry.columnEdges[next],
            rect.bottom,
          );
        }
        _text(canvas, r, c, cell, rect, clip);
      }
    }
    // Selection.
    final chosen = selected;
    final chosenRect =
        chosen == null ||
            chosen.$1 >= geometry.rows ||
            chosen.$2 >= geometry.columns
        ? null
        : geometry.cellRect(chosen.$1, chosen.$2);
    if (chosenRect != null && chosenRect.overlaps(visible)) {
      final rect = chosenRect;
      canvas.drawRect(
        rect.deflate(1 / scale),
        Paint()
          ..color = selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 / scale,
      );
    }
    canvas.restore();
  }

  void _text(
    Canvas canvas,
    int row,
    int column,
    SheetCell cell,
    Rect rect,
    Rect clip,
  ) {
    final style = sheet.styleOf(cell);
    final painter = state._painterFor(
      cellKey(row, column),
      cell,
      style,
      rect.width,
    );
    final numeric = cell.kind == CellKind.number || cell.kind == CellKind.date;
    final available = rect.width - 6;
    if (numeric && !style.wrap && painter.width > clip.width - 4) {
      // Like Excel, a number that does not fit is never cut off; it shows
      // ### until the column is wider or the cell is selected.
      final hashes = TextPainter(
        text: TextSpan(
          text: '#' * math.max(1, (available / 8).floor()),
          style: TextStyle(fontSize: 13.4, color: state._textColour(style)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      hashes.paint(
        canvas,
        Offset(rect.left + 3, rect.bottom - hashes.height - 2),
      );
      hashes.dispose();
      return;
    }
    final align = switch (style.align) {
      CellAlign.general => switch (cell.kind) {
        CellKind.number || CellKind.date => CellAlign.right,
        CellKind.boolean || CellKind.error => CellAlign.center,
        CellKind.text => CellAlign.left,
      },
      final other => other,
    };
    final x = switch (align) {
      CellAlign.right => rect.right - 3 - painter.width,
      CellAlign.center => rect.left + (rect.width - painter.width) / 2,
      _ => rect.left + 3,
    };
    final y = style.wrap ? rect.top + 2 : rect.bottom - painter.height - 2;
    canvas.save();
    canvas.clipRect(align == CellAlign.left ? clip : rect);
    painter.paint(canvas, Offset(x, y));
    canvas.restore();
  }

  void _headers(
    Canvas canvas,
    Size size,
    (int, int) scrollRows,
    (int, int) scrollColumns,
    (int, int) frozenRows,
    (int, int) frozenColumns,
  ) {
    final geometry = state._geometry;
    final headerWidth = state._rowHeaderWidth;
    const headerHeight = _SpreadsheetGridState.headerHeight;
    final band = Paint()..color = headerColor;
    final line = Paint()
      ..color = headerText.withValues(alpha: 0.3)
      ..strokeWidth = 0;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, headerHeight), band);
    canvas.drawRect(Rect.fromLTWH(0, 0, headerWidth, size.height), band);
    final textStyle = TextStyle(fontSize: 11.5, color: headerText);
    void label(String text, Rect rect, bool active) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: active
              ? textStyle.copyWith(fontWeight: FontWeight.bold)
              : textStyle,
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      if (painter.width <= rect.width + 2) {
        painter.paint(
          canvas,
          Offset(
            rect.center.dx - painter.width / 2,
            rect.center.dy - painter.height / 2,
          ),
        );
      }
      painter.dispose();
    }

    final chosen = selected;
    void columnRange(
      (int, int) range,
      double originX,
      double screenLeft,
      double screenRight,
    ) {
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(screenLeft, 0, screenRight, headerHeight));
      for (var c = range.$1; c <= range.$2; c++) {
        final left = screenLeft + (geometry.columnEdges[c] - originX) * scale;
        final right =
            screenLeft + (geometry.columnEdges[c + 1] - originX) * scale;
        if (right <= left) continue;
        canvas.drawLine(Offset(right, 0), Offset(right, headerHeight), line);
        label(
          columnName(c),
          Rect.fromLTRB(left, 0, right, headerHeight),
          chosen?.$2 == c,
        );
      }
      canvas.restore();
    }

    void rowRange(
      (int, int) range,
      double originY,
      double screenTop,
      double screenBottom,
    ) {
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(0, screenTop, headerWidth, screenBottom));
      for (var r = range.$1; r <= range.$2; r++) {
        final top = screenTop + (geometry.rowEdges[r] - originY) * scale;
        final bottom = screenTop + (geometry.rowEdges[r + 1] - originY) * scale;
        if (bottom <= top) continue;
        canvas.drawLine(Offset(0, bottom), Offset(headerWidth, bottom), line);
        if (bottom - top >= 9) {
          label(
            '${r + 1}',
            Rect.fromLTRB(0, top, headerWidth, bottom),
            chosen?.$1 == r,
          );
        }
      }
      canvas.restore();
    }

    final frozenW = geometry.frozenWidth * scale;
    final frozenH = geometry.frozenHeight * scale;
    if (frozenColumns.$2 >= 0) {
      columnRange(frozenColumns, 0, headerWidth, headerWidth + frozenW);
    }
    columnRange(
      scrollColumns,
      geometry.frozenWidth + offset.dx,
      headerWidth + frozenW,
      size.width,
    );
    if (frozenRows.$2 >= 0) {
      rowRange(frozenRows, 0, headerHeight, headerHeight + frozenH);
    }
    rowRange(
      scrollRows,
      geometry.frozenHeight + offset.dy,
      headerHeight + frozenH,
      size.height,
    );
    canvas.drawRect(Rect.fromLTWH(0, 0, headerWidth, headerHeight), band);
    canvas.drawLine(
      Offset(0, headerHeight),
      Offset(size.width, headerHeight),
      line,
    );
    canvas.drawLine(
      Offset(headerWidth, 0),
      Offset(headerWidth, size.height),
      line,
    );
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) =>
      old.dark != dark ||
      old.offset != offset ||
      old.scale != scale ||
      old.selected != selected ||
      !identical(old.sheet, sheet) ||
      old.headerColor != headerColor;
}
