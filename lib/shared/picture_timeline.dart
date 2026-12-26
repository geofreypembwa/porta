import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import 'dock_insets.dart';

/// What is selected, or null while nothing is being selected.
class PictureSelection extends ValueNotifier<Set<Uri>?> {
  PictureSelection() : super(null);

  bool get active => value != null;
  bool contains(Uri reference) => value?.contains(reference) ?? false;

  void start() => value ??= const {};
  void end() => value = null;

  void toggle(Uri reference) {
    final next = {...?value};
    if (!next.remove(reference)) next.add(reference);
    value = next;
  }

  /// Selects all of [references], or none of them when all already are.
  void toggleAll(Iterable<Uri> references) {
    final next = {...?value};
    if (references.every(next.contains)) {
      next.removeAll(references);
    } else {
      next.addAll(references);
    }
    value = next;
  }
}

/// Pictures under one heading. Without a [title] there is no heading.
typedef PictureSection<T> = ({String? title, List<T> items});

/// One line of the timeline: a heading, or pictures side by side.
class _Line<T> {
  const _Line(
    this.section,
    this.start,
    this.offset, {
    this.first = -1,
    this.count = 0,
  });

  final PictureSection<T> section;

  /// How many pictures come before [section].
  final int start;

  /// Distance from the top of the list.
  final double offset;

  /// Where its pictures start in the section, or -1 for the heading.
  final int first;
  final int count;
  bool get heading => first < 0;
}

/// Where everything is, worked out at once. Only the lines on screen are
/// built, and any place can be reached directly in a list of thousands.
class _Layout<T> {
  _Layout(this.sections, this.width, int density, this.headingHeight) {
    columns = math.max(2, (width / _extents[density]).round());
    cell = (width - gap * (columns - 1)) / columns;
    var offset = 0.0;
    var start = 0;
    for (final section in sections) {
      if (section.title != null) {
        lines.add(_Line(section, start, offset));
        offset += headingHeight;
      }
      for (var i = 0; i < section.items.length; i += columns) {
        lines.add(
          _Line(
            section,
            start,
            offset,
            first: i,
            count: math.min(columns, section.items.length - i),
          ),
        );
        offset += cell + gap;
      }
      start += section.items.length;
    }
    height = offset;
  }

  static const gap = 2.0;
  static const _extents = [132.0, 98.0, 60.0];

  final List<PictureSection<T>> sections;
  final double width;
  final double headingHeight;
  late final int columns;
  late final double cell;
  late final double height;
  final lines = <_Line<T>>[];

  double extent(int index) => lines[index].heading ? headingHeight : cell + gap;

  int lineAt(double offset) {
    var low = 0;
    var high = lines.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (lines[middle].offset <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The place in the whole list of the picture at [point], or null when there
  /// is none there. With [nearest] there always is one.
  int? pictureAt(Offset point, {bool nearest = false}) {
    if (lines.isEmpty) return null;
    if (!nearest && (point.dy < 0 || point.dy >= height)) return null;
    final line = lines[lineAt(point.dy)];
    // A heading stands for the first picture below it.
    if (line.heading) return nearest ? line.start : null;
    final column = math.max(0, point.dx ~/ (cell + gap));
    if (!nearest && column >= line.count) return null;
    return line.start + line.first + math.min(column, line.count - 1);
  }
}

/// Asks a [PictureTimeline] to move to one picture, also before it is shown.
class PictureReveal extends ChangeNotifier {
  Uri? _wanted;

  void show(Uri reference) {
    _wanted = reference;
    notifyListeners();
  }
}

/// Pictures from edge to edge, under headings. Pinching changes their size, a
/// handle at the side moves through the whole list, and touching and holding
/// one picture and then dragging selects everything on the way.
class PictureTimeline<T> extends StatefulWidget {
  const PictureTimeline({
    super.key,
    required this.sections,
    required this.referenceOf,
    required this.cell,
    required this.placeOf,
    required this.density,
    required this.onDensity,
    required this.selection,
    required this.onRefresh,
    this.header,
    this.storageKey,
    this.reveal,
    this.onShown,
  });

  /// In order. Pass the same list as long as nothing changed: the places of
  /// all pictures are worked out again for a new one.
  final List<PictureSection<T>> sections;
  final Uri Function(T item) referenceOf;

  /// Draws one picture, usually as a [PictureCell].
  final Widget Function(T item, double size) cell;

  /// What the handle says when it reaches [item], such as its month.
  final String Function(T item) placeOf;

  /// Which of the [densities] sizes is shown, 0 being the largest.
  final int density;
  final ValueChanged<int> onDensity;
  final PictureSelection selection;
  final Future<void> Function() onRefresh;

  /// Shown above the first heading. It should keep its height while a
  /// selection starts, or the pictures move away from under the finger.
  final Widget? header;

  /// Remembers how far the list was scrolled, under this name.
  final String? storageKey;

  /// Told the first and the last picture on screen when they change.
  final void Function(T first, T last)? onShown;

  /// Moves the list to a picture asked for.
  final PictureReveal? reveal;

  static const densities = 3;

  @override
  State<PictureTimeline<T>> createState() => _PictureTimelineState<T>();
}

/// A selection being dragged.
typedef _Drag<T> = ({_Layout<T> layout, int anchor, Set<Uri> before, bool add});

class _PictureTimelineState<T> extends State<PictureTimeline<T>>
    with SingleTickerProviderStateMixin {
  /// How near the top or bottom a dragging finger makes the list move.
  static const _edge = 64.0;

  final _scroll = ScrollController();
  final _headerKey = GlobalKey();
  final _fingers = <int, Offset>{};
  late final Ticker _ticker = createTicker(_glide);
  double? _spread;
  Object? _layoutKey;
  _Layout<T>? _layout;
  bool _jumping = false;
  double _height = 0;
  _Drag<T>? _drag;
  Offset _dragAt = Offset.zero;
  int? _reached;
  Duration _ticked = Duration.zero;

  @override
  void initState() {
    super.initState();
    widget.reveal?.addListener(_revealSoon);
    _revealSoon();
  }

  @override
  void didUpdateWidget(PictureTimeline<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reveal == widget.reveal) return;
    oldWidget.reveal?.removeListener(_revealSoon);
    widget.reveal?.addListener(_revealSoon);
    _revealSoon();
  }

  @override
  void dispose() {
    widget.reveal?.removeListener(_revealSoon);
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  _Layout<T> _layoutFor(double width, double heading) {
    final key = (widget.sections, width, widget.density, heading);
    if (key == _layoutKey) return _layout!;
    _layoutKey = key;
    return _layout = _Layout(widget.sections, width, widget.density, heading);
  }

  double get _headerHeight =>
      (_headerKey.currentContext?.findRenderObject() as RenderBox?)
          ?.size
          .height ??
      0;

  // Reporting what is on screen ----------------------------------------------

  (Uri, Uri)? _shown;

  void _reportShown() {
    final report = widget.onShown;
    final layout = _layout;
    if (!mounted || report == null || !_scroll.hasClients) return;
    if (layout == null || layout.lines.isEmpty) return;
    final top = _scroll.offset - _headerHeight;
    T at(double offset, {required bool last}) {
      final line = layout.lines[layout.lineAt(math.max(0, offset))];
      final index = line.heading ? 0 : line.first + (last ? line.count - 1 : 0);
      return line.section.items[index];
    }

    final first = at(top, last: false);
    final end = at(top + _height - 1, last: true);
    final shown = (widget.referenceOf(first), widget.referenceOf(end));
    if (shown == _shown) return;
    _shown = shown;
    report(first, end);
  }

  // Revealing -----------------------------------------------------------------

  /// Waits for the next frame: the places are known only after layout.
  void _revealSoon() {
    if (widget.reveal?._wanted == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _revealNow())
      ..ensureVisualUpdate();
  }

  void _revealNow() {
    final reveal = widget.reveal;
    final wanted = reveal?._wanted;
    if (!mounted || wanted == null || !_scroll.hasClients) return;
    reveal!._wanted = null;
    final offset = _offsetOf(wanted, withHeading: true);
    if (offset == null) return;
    final position = _scroll.position;
    position.jumpTo(
      (offset + _headerHeight).clamp(0, position.maxScrollExtent),
    );
  }

  // Pinching ------------------------------------------------------------------

  void _finger(PointerEvent event) {
    final before = _fingers.length;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _fingers.remove(event.pointer);
    } else {
      _fingers[event.pointer] = event.localPosition;
    }
    if (_fingers.length != 2 || _drag != null) {
      _spread = null;
    } else {
      final [a, b] = _fingers.values.toList();
      final spread = math.max(1.0, (a - b).distance);
      final from = _spread ??= spread;
      if (spread > from * 1.3 || spread < from / 1.3) {
        _spread = spread;
        _resize(spread > from ? -1 : 1);
      }
    }
    if ((before == 2) != (_fingers.length == 2)) setState(() {});
  }

  /// Changes the size and keeps the picture at the top where it is.
  void _resize(int step) {
    final next = widget.density + step;
    if (next < 0 || next >= PictureTimeline.densities) return;
    final layout = _layout;
    Uri? anchor;
    if (layout != null && layout.lines.isNotEmpty && _scroll.hasClients) {
      final top = _scroll.offset - _headerHeight;
      if (top > 0) {
        final line = layout.lines[layout.lineAt(top)];
        anchor = widget.referenceOf(
          line.section.items[math.max(0, line.first)],
        );
      }
    }
    widget.onDensity(next);
    if (anchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final offset = _offsetOf(anchor!);
      if (!mounted || offset == null || !_scroll.hasClients) return;
      final position = _scroll.position;
      position.jumpTo(
        (offset + _headerHeight).clamp(0, position.maxScrollExtent),
      );
    });
  }

  /// Where the line of a picture starts, or with [withHeading] its heading,
  /// when the picture is on the first line below one.
  double? _offsetOf(Uri reference, {bool withHeading = false}) {
    for (final line in _layout?.lines ?? <_Line<T>>[]) {
      if (line.heading) continue;
      for (var i = line.first; i < line.first + line.count; i++) {
        if (widget.referenceOf(line.section.items[i]) == reference) {
          final heading =
              withHeading && line.first == 0 && line.section.title != null;
          return line.offset - (heading ? _layout!.headingHeight : 0);
        }
      }
    }
    return null;
  }

  // Selecting by dragging -----------------------------------------------------

  Offset _inList(Offset local) =>
      local.translate(0, _scroll.offset - _headerHeight);

  Uri _referenceAt(_Layout<T> layout, int index) {
    var rest = index;
    for (final section in layout.sections) {
      if (rest < section.items.length) {
        return widget.referenceOf(section.items[rest]);
      }
      rest -= section.items.length;
    }
    throw RangeError.index(index, layout.sections);
  }

  void _holdStart(LongPressStartDetails details) {
    final layout = _layout;
    if (layout == null || _fingers.length > 1 || !_scroll.hasClients) return;
    final index = layout.pictureAt(_inList(details.localPosition));
    if (index == null) return;
    Feedback.forLongPress(context);
    final before = {...?widget.selection.value};
    // Starting on a selected picture takes away instead.
    final add = !before.contains(_referenceAt(layout, index));
    _drag = (layout: layout, anchor: index, before: before, add: add);
    _dragAt = details.localPosition;
    _reached = null;
    _reach();
  }

  void _holdMove(LongPressMoveUpdateDetails details) {
    if (_drag == null) return;
    _dragAt = details.localPosition;
    _reach();
    final gliding = _pull != 0;
    if (gliding && !_ticker.isActive) {
      _ticked = Duration.zero;
      _ticker.start();
    } else if (!gliding && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _holdEnd() {
    _drag = null;
    _ticker.stop();
  }

  /// Selects from where the drag began to where the finger is now. Going back
  /// gives up what was passed.
  void _reach() {
    final drag = _drag;
    if (drag == null) return;
    // The list changed under the finger: keep what is selected so far.
    if (!identical(drag.layout, _layout)) return _holdEnd();
    final index = drag.layout.pictureAt(_inList(_dragAt), nearest: true);
    if (index == null || index == _reached) return;
    _reached = index;
    final from = math.min(index, drag.anchor);
    final to = math.max(index, drag.anchor);
    final passed = <Uri>[];
    var start = 0;
    for (final section in drag.layout.sections) {
      final end = start + section.items.length;
      for (var i = math.max(from, start); i <= to && i < end; i++) {
        passed.add(widget.referenceOf(section.items[i - start]));
      }
      if (end > to) break;
      start = end;
    }
    widget.selection.value = drag.add
        ? {...drag.before, ...passed}
        : drag.before.difference(passed.toSet());
  }

  /// How hard the finger pulls the list: -1 at the top to 1 at the bottom.
  double get _pull {
    final y = _dragAt.dy;
    if (y < _edge) return -math.min(1.0, (_edge - y) / _edge);
    final below = y - (_height - _edge);
    return below > 0 ? math.min(1.0, below / _edge) : 0;
  }

  void _glide(Duration elapsed) {
    final seconds = (elapsed - _ticked).inMicroseconds / 1e6;
    _ticked = elapsed;
    if (_drag == null || !_scroll.hasClients) return _holdEnd();
    final position = _scroll.position;
    final next = (position.pixels + _pull * 1100 * seconds).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (next == position.pixels) return;
    position.jumpTo(next);
    _reach();
  }

  // Building ------------------------------------------------------------------

  Widget _heading(PictureSection<T> section) {
    final theme = Theme.of(context);
    final selection = widget.selection;
    final references = section.items.map(widget.referenceOf);
    final all = selection.active && references.every(selection.contains);
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                section.title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
          if (selection.active)
            IconButton(
              tooltip: all
                  ? 'Deselect ${section.title}'
                  : 'Select ${section.title}',
              icon: Icon(
                all ? Icons.check_circle : Icons.radio_button_unchecked,
                color: all ? theme.colorScheme.primary : null,
              ),
              onPressed: () => selection.toggleAll(references),
            ),
        ],
      ),
    );
  }

  Widget _line(_Layout<T> layout, int index) {
    final line = layout.lines[index];
    if (line.heading) return _heading(line.section);
    return Padding(
      padding: const EdgeInsets.only(bottom: _Layout.gap),
      child: Row(
        spacing: _Layout.gap,
        children: [
          for (var i = line.first; i < line.first + line.count; i++)
            SizedBox.square(
              key: ValueKey(widget.referenceOf(line.section.items[i])),
              dimension: layout.cell,
              child: widget.cell(line.section.items[i], layout.cell),
            ),
        ],
      ),
    );
  }

  /// What the handle says at [fraction] of the way down.
  String _placeAt(_Layout<T> layout, double fraction) {
    if (layout.lines.isEmpty) return '';
    final line = layout.lines[layout.lineAt(fraction * layout.height)];
    return widget.placeOf(line.section.items[math.max(0, line.first)]);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => ListenableBuilder(
      listenable: widget.selection,
      builder: (context, _) {
        _height = bounds.maxHeight;
        final heading = 32 + MediaQuery.textScalerOf(context).scale(16);
        final layout = _layoutFor(bounds.maxWidth, heading);
        if (widget.onShown != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _reportShown());
        }
        return Listener(
          onPointerDown: _finger,
          onPointerMove: _finger,
          onPointerUp: _finger,
          onPointerCancel: _finger,
          child: Stack(
            children: [
              GestureDetector(
                // Each picture offers this to a screen reader itself.
                excludeFromSemantics: true,
                onLongPressStart: _holdStart,
                onLongPressMoveUpdate: _holdMove,
                onLongPressEnd: (_) => _holdEnd(),
                onLongPressCancel: _holdEnd,
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (_) {
                    _reportShown();
                    return false;
                  },
                  child: RefreshIndicator(
                    onRefresh: widget.onRefresh,
                    child: CustomScrollView(
                      key: switch (widget.storageKey) {
                        final name? => PageStorageKey(name),
                        null => null,
                      },
                      controller: _scroll,
                      physics: _fingers.length == 2
                          ? const NeverScrollableScrollPhysics()
                          : const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverToBoxAdapter(
                          child: KeyedSubtree(
                            key: _headerKey,
                            child:
                                widget.header ??
                                const SizedBox(width: double.infinity),
                          ),
                        ),
                        SliverVariedExtentList.builder(
                          itemCount: layout.lines.length,
                          itemExtentBuilder: (index, _) =>
                              index < layout.lines.length
                              ? layout.extent(index)
                              : null,
                          itemBuilder: (context, index) => _line(layout, index),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: bottomOverlayClearance(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (layout.height > bounds.maxHeight * 3)
                _PlaceHandle(
                  scroll: _scroll,
                  height: bounds.maxHeight,
                  label: (fraction) => _placeAt(layout, fraction),
                  active: _jumping,
                  onActive: (value) => setState(() => _jumping = value),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// A handle at the right edge. Dragging it moves through the whole list and
/// says where it has got to.
class _PlaceHandle extends StatelessWidget {
  const _PlaceHandle({
    required this.scroll,
    required this.height,
    required this.label,
    required this.active,
    required this.onActive,
  });

  final ScrollController scroll;
  final double height;
  final String Function(double fraction) label;
  final bool active;
  final ValueChanged<bool> onActive;

  static const _size = 48.0;

  void _drag(DragUpdateDetails details) {
    if (!scroll.hasClients) return;
    final position = scroll.position;
    final travel = height - _size;
    if (travel <= 0) return;
    position.jumpTo(
      (position.pixels + details.delta.dy / travel * position.maxScrollExtent)
          .clamp(0, position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: scroll,
      builder: (context, child) {
        final ready = scroll.hasClients && scroll.position.hasContentDimensions;
        final most = ready ? scroll.position.maxScrollExtent : 0.0;
        final fraction = most <= 0
            ? 0.0
            : (scroll.offset / most).clamp(0.0, 1.0);
        return Positioned(
          right: 0,
          top: fraction * math.max(0, height - _size),
          child: Row(
            children: [
              if (active)
                IgnorePointer(
                  child: Material(
                    color: colors.inverseSurface,
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(
                        label(fraction),
                        style: TextStyle(color: colors.onInverseSurface),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              child!,
            ],
          ),
        );
      },
      child: ExcludeSemantics(
        child: GestureDetector(
          key: const ValueKey('place handle'),
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => onActive(true),
          onVerticalDragUpdate: _drag,
          onVerticalDragEnd: (_) => onActive(false),
          onVerticalDragCancel: () => onActive(false),
          child: SizedBox(
            width: 32,
            height: _size,
            child: Align(
              alignment: Alignment.centerRight,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: active ? 10 : 6,
                height: 40,
                margin: const EdgeInsets.only(right: 3),
                decoration: BoxDecoration(
                  color: active ? colors.primary : colors.outline,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One picture in a [PictureTimeline]: its cover, a star when it is a
/// favorite, and a mark while selecting.
class PictureCell extends StatelessWidget {
  const PictureCell({
    super.key,
    required this.reference,
    required this.label,
    required this.size,
    required this.cover,
    required this.selection,
    required this.onOpen,
    this.favorite = false,
    this.badge,
  });

  final Uri reference;

  /// Read out by a screen reader.
  final String label;
  final double size;
  final Widget cover;
  final PictureSelection selection;
  final VoidCallback onOpen;
  final bool favorite;

  /// Shown at the bottom right, where there is room.
  final Widget? badge;

  /// Where on the screen the picture last opened was, for the screen that
  /// grows out of it.
  static Alignment openedAt = Alignment.center;

  static void _remember(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final at = box.localToGlobal(box.size.center(Offset.zero));
    final screen = MediaQuery.sizeOf(context);
    openedAt = Alignment(
      (at.dx / screen.width * 2 - 1).clamp(-1, 1),
      (at.dy / screen.height * 2 - 1).clamp(-1, 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chosen = selection.contains(reference);
    final small = size < 80;
    return Semantics(
      // Or a picture alone on its row would take up all of it.
      container: true,
      label: label,
      image: true,
      button: true,
      selected: selection.active ? chosen : null,
      onLongPress: () => selection.toggle(reference),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedPadding(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.all(chosen ? size / 10 : 0),
            child: cover,
          ),
          if (badge case final badge? when !small)
            Align(
              alignment: Alignment.bottomRight,
              child: ExcludeSemantics(child: badge),
            ),
          if (favorite && !small && !selection.active)
            const Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: EdgeInsets.all(5),
                child: Icon(
                  Icons.star,
                  size: 16,
                  color: Colors.white,
                  shadows: [Shadow(blurRadius: 4)],
                ),
              ),
            ),
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () {
                if (selection.active) return selection.toggle(reference);
                _remember(context);
                onOpen();
              },
            ),
          ),
          if (selection.active)
            IgnorePointer(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: EdgeInsets.all(small ? 2 : 6),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Color(0x66000000),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      chosen
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: small ? 18 : 24,
                      color: chosen
                          ? Theme.of(context).colorScheme.primary
                          : Colors.white,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
