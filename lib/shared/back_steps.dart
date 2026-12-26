import 'package:material_ui/material_ui.dart';

/// Marks something Back closes before it moves anywhere else, such as a
/// selection. Its own [PopScope] does the closing.
class BackHold extends StatelessWidget {
  const BackHold({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Visits what is showing under [context]: hidden pages are left out.
void _onScreen(BuildContext context, void Function(Element) visit) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return;
  final bounds = box.localToGlobal(Offset.zero) & box.size;
  void walk(Element element) {
    final widget = element.widget;
    if (widget is Offstage && widget.offstage) return;
    if (widget is Visibility && !widget.visible) return;
    // A tab kept alive beside the one shown is laid out off to the side.
    if (element is StatefulElement && element.state is ScrollableState) {
      final render = element.renderObject;
      if (render is RenderBox && render.attached && render.hasSize) {
        final centre = render.localToGlobal(render.size.center(Offset.zero));
        if (centre.dx < bounds.left || centre.dx > bounds.right) return;
      }
    }
    visit(element);
    element.visitChildElements(walk);
  }

  (context as Element).visitChildElements(walk);
}

/// The vertical lists on screen that are not at their top, and what to scroll
/// to take them there. In a [NestedScrollView] the outermost scroll is only
/// the banner's: a hidden banner alone is not being away from the top, but
/// bringing a scrolled list back brings the banner with it.
List<ScrollPosition> _scrolled(BuildContext context) {
  final lists = <ScrollPosition>[];
  final banners = <ScrollPosition>[];
  _onScreen(context, (element) {
    if (element case StatefulElement(state: final ScrollableState scrollable)
        when scrollable.position.axis == Axis.vertical &&
            scrollable.position.hasPixels &&
            scrollable.position.pixels > 1) {
      (_isBanner(element) ? banners : lists).add(scrollable.position);
    }
  });
  if (lists.isEmpty) return lists;
  return banners.isEmpty ? lists : banners;
}

/// Whether [element] is the outer scroll of a [NestedScrollView].
bool _isBanner(Element element) {
  var outermost = false;
  element.visitAncestorElements((ancestor) {
    if (ancestor.widget is NestedScrollView) {
      outermost = true;
      return false;
    }
    return !(ancestor is StatefulElement && ancestor.state is ScrollableState);
  });
  return outermost;
}

/// Whether Back still has a step to take here before a screen moves: something
/// to close, or a list to bring back to its top.
bool backStepFirst(BuildContext context) {
  var held = false;
  _onScreen(context, (element) {
    if (element.widget case BackHold(active: true)) held = true;
  });
  return held || _scrolled(context).isNotEmpty;
}

/// The same order for Back in every section: the list goes to its top, then the
/// first tab is shown, and only then does the screen's own Back happen.
/// Selections and searches close before any of that.
class BackSteps extends StatefulWidget {
  const BackSteps({
    super.key,
    this.enabled = true,
    this.tabs,
    required this.child,
  });

  /// False while this part of a screen is not the one shown.
  final bool enabled;
  final TabController? tabs;
  final Widget child;

  @override
  State<BackSteps> createState() => _BackStepsState();
}

class _BackStepsState extends State<BackSteps> {
  bool _away = false;
  int _tab = 0;
  bool _pending = false;

  int get _index => widget.tabs?.index ?? 0;

  @override
  void initState() {
    super.initState();
    widget.tabs?.addListener(_look);
    _look();
  }

  @override
  void didUpdateWidget(BackSteps old) {
    super.didUpdateWidget(old);
    if (old.tabs != widget.tabs) {
      old.tabs?.removeListener(_look);
      widget.tabs?.addListener(_look);
    }
    _look();
  }

  @override
  void dispose() {
    widget.tabs?.removeListener(_look);
    super.dispose();
  }

  /// Looks once the frame is laid out, however often it is asked, and rebuilds
  /// only when what Back would do has changed.
  void _look() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _pending = false;
        if (!mounted) return;
        final away = _scrolled(context).isNotEmpty;
        if (away != _away || _index != _tab) setState(() => _away = away);
      })
      ..ensureVisualUpdate();
  }

  void _back() {
    var held = false;
    _onScreen(context, (element) {
      if (element.widget case BackHold(active: true)) held = true;
    });
    if (held) return;
    final scrolled = _scrolled(context);
    if (scrolled.isEmpty) {
      widget.tabs?.animateTo(0);
      return;
    }
    for (final position in scrolled) {
      position.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    _tab = _index;
    return PopScope(
      canPop: !widget.enabled || (!_away && _tab == 0),
      onPopInvokedWithResult: (popped, _) {
        if (!popped && widget.enabled) _back();
      },
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          _look();
          return false;
        },
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _look();
            return false;
          },
          child: widget.child,
        ),
      ),
    );
  }
}
