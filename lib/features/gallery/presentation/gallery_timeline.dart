import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../../library/local_library.dart';
import '../data/gallery_store.dart';
import '../domain/gallery_item.dart';
import '../../video/presentation/clip_cover.dart';
import 'gallery_cover.dart';
import '../../../shared/file_labels.dart';

/// What is selected, or null while nothing is being selected.
class GallerySelection extends ValueNotifier<Set<Uri>?> {
  GallerySelection() : super(null);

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

/// One line of the timeline: a heading, or pictures side by side.
class _Line {
  const _Line(this.section, this.offset, {this.first = -1, this.count = 0});

  final GallerySection section;

  /// Distance from the top of the list.
  final double offset;

  /// Where its pictures start in the section, or -1 for the heading.
  final int first;
  final int count;
  bool get heading => first < 0;
}

/// Where everything is, worked out at once. Only the lines on screen are
/// built, and any date can be reached directly in a list of thousands.
class _Layout {
  _Layout(this.sections, this.width, this.density, this.headingHeight) {
    columns = math.max(2, (width / _extents[density]).round());
    cell = (width - gap * (columns - 1)) / columns;
    var offset = 0.0;
    for (final section in sections) {
      lines.add(_Line(section, offset));
      offset += headingHeight;
      for (var i = 0; i < section.items.length; i += columns) {
        lines.add(
          _Line(
            section,
            offset,
            first: i,
            count: math.min(columns, section.items.length - i),
          ),
        );
        offset += cell + gap;
      }
    }
    height = offset;
  }

  static const gap = 2.0;
  static const _extents = [132.0, 98.0, 60.0];

  final List<GallerySection> sections;
  final double width;
  final int density;
  final double headingHeight;
  late final int columns;
  late final double cell;
  late final double height;
  final lines = <_Line>[];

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

  double? offsetOf(Uri reference) {
    for (final line in lines) {
      if (line.heading) continue;
      for (var i = line.first; i < line.first + line.count; i++) {
        if (line.section.items[i].reference == reference) return line.offset;
      }
    }
    return null;
  }
}

/// Photos and clips from edge to edge, newest first, under day headings.
/// Pinching changes their size; a handle at the side jumps between months.
class GalleryTimeline extends StatefulWidget {
  const GalleryTimeline({
    super.key,
    required this.items,
    required this.library,
    required this.store,
    required this.selection,
    required this.onOpen,
    required this.onRefresh,
    this.header,
    this.now,
  });

  /// In order, newest first.
  final List<GalleryItem> items;
  final LocalLibrary library;
  final GalleryStore store;
  final GallerySelection selection;
  final ValueChanged<GalleryItem> onOpen;
  final Future<void> Function() onRefresh;

  /// Shown above the first day.
  final Widget? header;
  final DateTime? now;

  @override
  State<GalleryTimeline> createState() => _GalleryTimelineState();
}

class _GalleryTimelineState extends State<GalleryTimeline> {
  final _scroll = ScrollController();
  final _headerKey = GlobalKey();
  final _fingers = <int, Offset>{};
  double? _spread;
  Object? _layoutKey;
  _Layout? _layout;
  bool _jumping = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  _Layout _layoutFor(double width, double heading) {
    final now = widget.now ?? DateTime.now();
    final density = widget.store.density;
    final today = (now.year, now.month, now.day);
    final key = (widget.items, width, density, heading, today);
    if (key == _layoutKey) return _layout!;
    _layoutKey = key;
    return _layout = _Layout(
      gallerySections(
        widget.items,
        now: now,
        // Tiny pictures fill a month at a glance; days would break them up.
        byMonth: density == GalleryStore.densities - 1,
      ),
      width,
      density,
      heading,
    );
  }

  double get _headerHeight =>
      (_headerKey.currentContext?.findRenderObject() as RenderBox?)
          ?.size
          .height ??
      0;

  // Pinching ------------------------------------------------------------------

  void _finger(PointerEvent event) {
    final before = _fingers.length;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _fingers.remove(event.pointer);
    } else {
      _fingers[event.pointer] = event.localPosition;
    }
    if (_fingers.length != 2) {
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
    final layout = _layout;
    GalleryItem? anchor;
    if (layout != null && layout.lines.isNotEmpty && _scroll.hasClients) {
      final top = _scroll.offset - _headerHeight;
      if (top > 0) {
        final line = layout.lines[layout.lineAt(top)];
        anchor = line.section.items[math.max(0, line.first)];
      }
    }
    unawaited(widget.store.setDensity(widget.store.density + step));
    if (anchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final offset = _layout?.offsetOf(anchor!.reference);
      if (!mounted || offset == null || !_scroll.hasClients) return;
      final position = _scroll.position;
      position.jumpTo(
        (offset + _headerHeight).clamp(0, position.maxScrollExtent),
      );
    });
  }

  // Building ------------------------------------------------------------------

  Widget _heading(GallerySection section) {
    final theme = Theme.of(context);
    final references = section.items.map((item) => item.reference);
    final all =
        widget.selection.active && references.every(widget.selection.contains);
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                section.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
          if (widget.selection.active)
            IconButton(
              tooltip: all
                  ? 'Deselect ${section.title}'
                  : 'Select ${section.title}',
              icon: Icon(
                all ? Icons.check_circle : Icons.radio_button_unchecked,
                color: all ? theme.colorScheme.primary : null,
              ),
              onPressed: () => widget.selection.toggleAll(references),
            ),
        ],
      ),
    );
  }

  Widget _line(_Layout layout, int index) {
    final line = layout.lines[index];
    if (line.heading) return _heading(line.section);
    return Padding(
      padding: const EdgeInsets.only(bottom: _Layout.gap),
      child: Row(
        spacing: _Layout.gap,
        children: [
          for (var i = line.first; i < line.first + line.count; i++)
            SizedBox.square(
              dimension: layout.cell,
              child: _GalleryCell(
                key: ValueKey(line.section.items[i].reference),
                item: line.section.items[i],
                size: layout.cell,
                favorite: widget.library.isFavorite(line.section.items[i].file),
                selection: widget.selection,
                onOpen: widget.onOpen,
              ),
            ),
        ],
      ),
    );
  }

  /// The month at [fraction] of the way down.
  String _monthAt(_Layout layout, double fraction) {
    if (layout.lines.isEmpty) return '';
    final line = layout.lines[layout.lineAt(fraction * layout.height)];
    return monthTitle(line.section.items.first.date);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => ListenableBuilder(
      listenable: Listenable.merge([
        widget.store,
        widget.selection,
        widget.library,
      ]),
      builder: (context, _) {
        final heading = 32 + MediaQuery.textScalerOf(context).scale(16);
        final layout = _layoutFor(bounds.maxWidth, heading);
        final header = widget.selection.active ? null : widget.header;
        return Listener(
          onPointerDown: _finger,
          onPointerMove: _finger,
          onPointerUp: _finger,
          onPointerCancel: _finger,
          child: Stack(
            children: [
              RefreshIndicator(
                onRefresh: widget.onRefresh,
                child: CustomScrollView(
                  controller: _scroll,
                  physics: _fingers.length == 2
                      ? const NeverScrollableScrollPhysics()
                      : const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: KeyedSubtree(
                        key: _headerKey,
                        child: header ?? const SizedBox(width: double.infinity),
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
                      child: SizedBox(height: bottomOverlayClearance(context)),
                    ),
                  ],
                ),
              ),
              if (layout.height > bounds.maxHeight * 3)
                _DateHandle(
                  scroll: _scroll,
                  height: bounds.maxHeight,
                  label: (fraction) => _monthAt(layout, fraction),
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
/// shows the month it has reached.
class _DateHandle extends StatelessWidget {
  const _DateHandle({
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
          key: const ValueKey('gallery date handle'),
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

class _GalleryCell extends StatelessWidget {
  const _GalleryCell({
    super.key,
    required this.item,
    required this.size,
    required this.favorite,
    required this.selection,
    required this.onOpen,
  });

  final GalleryItem item;
  final double size;
  final bool favorite;
  final GallerySelection selection;
  final ValueChanged<GalleryItem> onOpen;

  String get _label {
    final date = item.date;
    return [
      item.isClip ? 'Clip' : 'Photo',
      if (date != null)
        '${date.day} ${monthNames[date.month - 1]} ${date.year}',
      if (item.clip?.duration case final length?) clipTime(length),
      if (favorite) 'favorite',
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final chosen = selection.contains(item.reference);
    final small = size < 80;
    return Semantics(
      label: _label,
      image: true,
      button: true,
      selected: selection.active ? chosen : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedPadding(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.all(chosen ? size / 10 : 0),
            child: GalleryCover(item: item),
          ),
          if (item.isClip && !small)
            Align(
              alignment: Alignment.bottomRight,
              child: ExcludeSemantics(
                child: ClipBadge(duration: item.clip!.duration),
              ),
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
              onTap: () => selection.active
                  ? selection.toggle(item.reference)
                  : onOpen(item),
              onLongPress: () => selection.toggle(item.reference),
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
