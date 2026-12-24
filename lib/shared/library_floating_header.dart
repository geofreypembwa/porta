import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A library page laid out like this, from the top of the list:
///
/// * the [banner], which is the start of the list: it scrolls away with the
///   first scroll down and comes back only when the list is at its top;
/// * the [floating] tabs and chips (and status), which slide away as the list
///   is scrolled down and, as soon as it is scrolled up again, slide back in
///   by exactly as far as the finger moves, wherever in the list that is;
/// * the open list's own count, sort, view and select row, which moves on its
///   own: it leaves after the tabs on the way down and, on the way up, comes
///   out from under the tabs once they are back. That is what lets a
///   selection start from any point of a long list.
///
/// While the list is selecting, its selection bar takes the place of the row
/// and stays at the top; only the tabs and chips go with the content.
///
/// Everything floats over the lists instead of pushing them, so the content
/// moves with the finger and nothing else. Each list leaves the controls'
/// height free at its top and hands its row up through [LibraryHeaderScope].
///
/// [body] must contain vertical scrollables that use the primary scroll
/// controller, such as [DocumentListView].
class FloatingHeaderScrollView extends StatefulWidget {
  const FloatingHeaderScrollView({
    super.key,
    required this.banner,
    required this.floating,
    required this.body,
    required this.onRefresh,
    required this.controller,
  });

  /// Null where there is no room for a banner, such as a phone held sideways.
  final Widget? banner;
  final Widget floating;
  final Widget body;
  final Future<void> Function() onRefresh;

  /// The tabs: its index says whose controls to show, and when it changes the
  /// controls are shown again.
  final TabController controller;

  @override
  State<FloatingHeaderScrollView> createState() =>
      _FloatingHeaderScrollViewState();
}

class _FloatingHeaderScrollViewState extends State<FloatingHeaderScrollView> {
  /// How far the tabs and chips have slid up and out of view, 0 to
  /// [_topHeight].
  final _hidden = ValueNotifier<double>(0);

  /// How far the count and buttons row has slid up, behind the tabs, 0 to
  /// [_rowHeight].
  final _rowHidden = ValueNotifier<double>(0);

  /// How far the list itself has been scrolled, up to [_height]: where the
  /// controls are when they only travel with the content.
  final _scrolled = ValueNotifier<double>(0);
  final _controls = LibraryControls();

  /// The height of the tabs, chips and status, and of the open list's row.
  double _topHeight = 0;
  double _rowHeight = 0;
  int _tab = 0;
  bool _wasSelecting = false;

  ({Widget widget, bool selecting})? get _entry => _controls.entry(_tab);
  bool get _selecting => _entry?.selecting ?? false;

  /// The height of the open list's row, or 0 when it has none.
  double get _row => _entry == null ? 0 : _rowHeight;

  /// Everything that floats, which a list leaves room for.
  double get _height => _topHeight + _row;

  @override
  void initState() {
    super.initState();
    _tab = widget.controller.index;
    widget.controller.addListener(_changed);
    _controls.addListener(_changed);
  }

  @override
  void didUpdateWidget(FloatingHeaderScrollView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _controls.removeListener(_changed);
    _controls.dispose();
    _hidden.dispose();
    _rowHidden.dispose();
    _scrolled.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final tab = widget.controller.index;
    if (tab != _tab) {
      _tab = tab;
      // The other list starts wherever it was left: show the controls.
      _hidden.value = 0;
      _rowHidden.value = 0;
    }
    final selecting = _selecting;
    if (_wasSelecting && !selecting) {
      // Leaving a selection, the controls pick up where the content is: the
      // tabs have gone first, then the row.
      final scrolled = _scrolled.value;
      _hidden.value = math.min(_topHeight, scrolled);
      _rowHidden.value = (scrolled - _hidden.value).clamp(0.0, _row);
    }
    _wasSelecting = selecting;
    setState(() {});
    _hidden.value = _hidden.value.clamp(0.0, _topHeight);
    _rowHidden.value = _rowHidden.value.clamp(0.0, _row);
  }

  void _measuredTop(double height) {
    if ((height - _topHeight).abs() < 0.5 || !mounted) return;
    setState(() => _topHeight = height);
  }

  void _measuredRow(double height) {
    if ((height - _rowHeight).abs() < 0.5 || !mounted) return;
    setState(() => _rowHeight = height);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical ||
        notification is! ScrollUpdateNotification ||
        _height <= 0) {
      return false;
    }
    // Down slides the tabs out first and then the row; up slides the tabs back
    // first and then the row, one pixel for one pixel. They start in place
    // and the list starts at its top, so they are never further out than the
    // list has been scrolled: at the very top they are exactly where the list
    // leaves room for them.
    final pixels = math.max(0.0, notification.metrics.pixels);
    _scrolled.value = math.min(_height, pixels);
    final delta = notification.scrollDelta ?? 0;
    var tabs = _hidden.value;
    var row = _rowHidden.value;
    if (delta > 0) {
      final byTabs = math.min(delta, _topHeight - tabs);
      tabs += byTabs;
      row += delta - byTabs;
    } else if (delta < 0) {
      final byTabs = math.min(-delta, tabs);
      tabs -= byTabs;
      row += delta + byTabs;
    }
    _hidden.value = tabs.clamp(0.0, _topHeight);
    _rowHidden.value = row.clamp(0.0, _row);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return NestedScrollView(
      // The banner is the first thing of the list: it leaves first when the
      // list is scrolled towards its end, and the list is scrolled back to its
      // top before the banner moves again.
      headerSliverBuilder: (context, _) => [
        SliverToBoxAdapter(child: widget.banner ?? const SizedBox.shrink()),
      ],
      body: Stack(
        children: [
          Positioned.fill(
            child: LibraryHeaderScope(
              height: _height,
              controls: _controls,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                // Pulling a list down while it is at the top refreshes the
                // library, like "Refresh library" in the menu. Only vertical
                // scrolling counts, so swiping between the tabs does not. The
                // spinner appears under the controls.
                child: RefreshIndicator(
                  edgeOffset: _height,
                  notificationPredicate: (notification) =>
                      notification.metrics.axis == Axis.vertical,
                  onRefresh: widget.onRefresh,
                  child: widget.body,
                ),
              ),
            ),
          ),
          // The row sits behind the tabs: it slides out from under them, and
          // goes off the top with them.
          if (_entry case final entry?)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ListenableBuilder(
                listenable: Listenable.merge([_hidden, _rowHidden, _scrolled]),
                builder: (context, child) => Transform.translate(
                  offset: Offset(
                    0,
                    _topHeight -
                        (entry.selecting
                            ? math.min(_topHeight, _scrolled.value)
                            : _hidden.value + _rowHidden.value),
                  ),
                  child: child,
                ),
                child: Material(
                  color: colors.surface,
                  child: _Measured(
                    // A selection bar is not as tall as the row it replaces:
                    // the list keeps the row's height and the bar sits at the
                    // top of it.
                    onHeight: entry.selecting ? (_) {} : _measuredRow,
                    child: entry.widget,
                  ),
                ),
              ),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ListenableBuilder(
              listenable: Listenable.merge([_hidden, _scrolled]),
              // While a list is selecting, its bar stays at the top and only
              // the tabs and chips go with the content.
              builder: (context, child) => Transform.translate(
                offset: Offset(
                  0,
                  -(_selecting
                      ? math.min(_topHeight, _scrolled.value)
                      : _hidden.value),
                ),
                child: child,
              ),
              child: Material(
                color: colors.surface,
                child: _Measured(
                  onHeight: _measuredTop,
                  child: widget.floating,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reports the height of [child] after layout, and again whenever it changes.
class _Measured extends StatefulWidget {
  const _Measured({required this.onHeight, required this.child});

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  State<_Measured> createState() => _MeasuredState();
}

class _MeasuredState extends State<_Measured> {
  final _key = GlobalKey();

  void _measure() {
    if (!mounted) return;
    final box = _key.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) widget.onHeight(box.size.height);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

/// What a list of the Library hands up to the floating header: its count, sort,
/// view and select row, or its selection bar while it is selecting. The header
/// shows the row of the tab that is open under the tabs and chips, so the
/// buttons come back with them whenever the list is scrolled up.
class LibraryControls extends ChangeNotifier {
  final _entries = <int, ({Widget widget, bool selecting})>{};

  ({Widget widget, bool selecting})? entry(int tab) => _entries[tab];

  bool _disposed = false;

  /// Lists hand their row up and take it back after a frame, which can be
  /// after the whole Library has gone; that is then nothing to do.
  void publish(int tab, Widget widget, {required bool selecting}) {
    if (_disposed) return;
    _entries[tab] = (widget: widget, selecting: selecting);
    notifyListeners();
  }

  void withdraw(int tab) {
    if (_disposed) return;
    if (_entries.remove(tab) != null) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// What the Library tells its lists about the tabs, chips and controls that
/// float over them: how tall they are together, so a list leaves that much
/// room at its top, and where to hand up its own controls. Outside the Library
/// there is none and lists start at the top.
class LibraryHeaderScope extends InheritedWidget {
  const LibraryHeaderScope({
    super.key,
    required this.height,
    required this.controls,
    required super.child,
  });

  final double height;
  final LibraryControls controls;

  static LibraryHeaderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryHeaderScope>();

  @override
  bool updateShouldNotify(LibraryHeaderScope old) => old.height != height;
}

/// Tells a tab body which tab of the Library it is, so its [LibraryTabTop] can
/// hand its controls up to the right place. Wrap every page of the tab view.
class LibraryTab extends InheritedWidget {
  const LibraryTab({super.key, required this.index, required super.child});

  final int index;

  static int? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryTab>()?.index;

  @override
  bool updateShouldNotify(LibraryTab old) => old.index != index;
}

/// Whether [context] is a tab body of a [FloatingHeaderScrollView], whose
/// controls float over it instead of being part of the list.
bool inFloatingLibrary(BuildContext context) =>
    LibraryHeaderScope.maybeOf(context) != null &&
    LibraryTab.maybeOf(context) != null;

/// The first sliver of a tab body inside a [FloatingHeaderScrollView]: it
/// leaves room for the tabs, chips and controls that float over the list, and
/// hands the list's own [row] (its count and buttons, or its selection bar
/// while [selecting]) up to be floated with them. Outside a
/// [FloatingHeaderScrollView] it is nothing.
class LibraryTabTop extends StatefulWidget {
  const LibraryTabTop({super.key, this.row, this.selecting = false});

  final Widget? row;
  final bool selecting;

  @override
  State<LibraryTabTop> createState() => _LibraryTabTopState();
}

class _LibraryTabTopState extends State<LibraryTabTop> {
  LibraryControls? _handedTo;
  int? _handedTab;

  void _handUp(LibraryControls controls, int tab, Widget? row) {
    _handedTo = controls;
    _handedTab = tab;
    final selecting = widget.selecting;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_handedTo, controls)) return;
      if (row == null) {
        controls.withdraw(tab);
      } else {
        controls.publish(tab, row, selecting: selecting);
      }
    });
  }

  @override
  void dispose() {
    final controls = _handedTo;
    final tab = _handedTab;
    if (controls != null && tab != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => controls.withdraw(tab),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = LibraryHeaderScope.maybeOf(context);
    final tab = LibraryTab.maybeOf(context);
    if (scope == null || tab == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    _handUp(scope.controls, tab, widget.row);
    return SliverToBoxAdapter(child: SizedBox(height: scope.height));
  }
}
