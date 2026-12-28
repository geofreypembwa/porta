import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/keep_awake.dart';
import '../../shared/porta_motion.dart';
import '../documents/document_services.dart';

/// The frame of a reading screen: the document fills it, and a top and bottom
/// bar lie over it. One tap shows or hides the bars, reading on hides them,
/// scrolling back shows them, and they leave by themselves after a while.
class ReaderShell extends StatefulWidget {
  const ReaderShell({
    super.key,
    required this.top,
    required this.body,
    this.bottom,
    this.under,
    this.badge,
    this.rest,
    this.pinned = false,
  });

  final PreferredSizeWidget top;

  /// Shown under [top]; the same rules hide and show it.
  final Widget? bottom;

  /// The document. It is given the room the bars take, for views that can
  /// scroll their start out from under the top bar.
  final Widget Function(BuildContext context, EdgeInsets bars) body;

  /// Belongs to the top bar, such as a find field.
  final Widget? under;

  /// Such as "3 / 12", shown while the bars are hidden.
  final String? badge;

  /// Stays at the bottom while the bars are hidden, such as a progress line.
  final Widget? rest;

  /// Keeps the bars up: while loading, searching or selecting.
  final bool pinned;

  static const hideAfter = Duration(seconds: 5);

  @override
  State<ReaderShell> createState() => _ReaderShellState();
}

class _ReaderShellState extends State<ReaderShell> {
  /// How far a finger travels before it counts as reading on or going back.
  static const _travel = 32.0;

  bool _shown = true;
  Timer? _hide;
  Timer? _tap;
  int _fingers = 0;
  bool _several = false;
  Offset? _down;
  Duration _downAt = Duration.zero;
  double _from = 0;

  /// Measured heights of [ReaderShell.under] and the bottom bar.
  double _underHeight = 0;
  double _bottomHeight = 0;

  bool get _phone => Platform.isAndroid || Platform.isIOS;

  bool get _screenReader => MediaQuery.accessibleNavigationOf(context);

  bool get _visible => _shown || widget.pinned || _screenReader;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedule();
  }

  @override
  void didUpdateWidget(ReaderShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pinned != widget.pinned) {
      if (!widget.pinned) _shown = true;
      _schedule();
      _syncSystemBars();
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _tap?.cancel();
    if (!_shown && !widget.pinned) _systemBars(true);
    super.dispose();
  }

  /// A screen reader needs the controls to stay where they are.
  bool get _mayHide => !widget.pinned && !_screenReader;

  void _schedule() {
    _hide?.cancel();
    _hide = null;
    if (!_shown || !_mayHide) return;
    _hide = Timer(ReaderShell.hideAfter, () {
      if (!mounted) return;
      // A menu, sheet or dialog is open: wait for it to close.
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
        _schedule();
        return;
      }
      _setShown(false);
    });
  }

  void _setShown(bool shown) {
    if (!shown && !_mayHide) return;
    if (_shown != shown) setState(() => _shown = shown);
    _schedule();
    _syncSystemBars();
  }

  /// The phone's own bars come and go with the reader's.
  void _syncSystemBars() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _systemBars(_visible);
    });
  }

  void _systemBars(bool shown) {
    if (!_phone) return;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        shown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  void _pointerDown(PointerDownEvent event) {
    _fingers++;
    if (_fingers > 1) {
      _several = true;
      return;
    }
    _several = false;
    _down = event.position;
    _downAt = event.timeStamp;
    _from = event.position.dy;
  }

  void _pointerMove(PointerMoveEvent event) {
    if (_several) return;
    final moved = event.position.dy - _from;
    if (moved.abs() < _travel) return;
    _from = event.position.dy;
    _setShown(moved > 0);
  }

  void _pointerUp(PointerUpEvent event) {
    _fingers = math.max(0, _fingers - 1);
    final down = _down;
    _down = null;
    if (_several ||
        down == null ||
        (event.position - down).distance > kTouchSlop ||
        event.timeStamp - _downAt > kLongPressTimeout) {
      return;
    }
    // A second tap makes it a double tap, which zooms and leaves the bars.
    if (_tap?.isActive ?? false) {
      _tap!.cancel();
      return;
    }
    _tap = Timer(kDoubleTapTimeout, () {
      // A tap that opened something, such as a link, was not for the bars.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        _setShown(!_shown);
      }
    });
  }

  void _pointerCancel(PointerCancelEvent event) {
    _fingers = math.max(0, _fingers - 1);
    _down = null;
  }

  @override
  Widget build(BuildContext context) {
    final store = DocumentScope.read(context)?.store;
    final padding = MediaQuery.paddingOf(context);
    final colors = Theme.of(context).colorScheme;
    final topHeight = widget.top.preferredSize.height;
    // Bars lie over the document, which scrolls out from under them. A screen
    // reader keeps them up, so then the document goes between them instead.
    final between = _screenReader;
    final top =
        topHeight + padding.top + (widget.under == null ? 0 : _underHeight);
    final bottomBar = widget.bottom == null ? 0.0 : _bottomHeight;
    final shell = ColoredBox(
      color: colors.surface,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              // The phone's bars return over the page, so nothing jumps.
              padding: EdgeInsets.only(
                left: padding.left,
                right: padding.right,
                top: between ? top : 0,
                bottom: between ? bottomBar : 0,
              ),
              child: Listener(
                // The margin around a small page takes a tap too.
                behavior: HitTestBehavior.opaque,
                onPointerDown: _pointerDown,
                onPointerMove: _pointerMove,
                onPointerUp: _pointerUp,
                onPointerCancel: _pointerCancel,
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    _setShown(event.scrollDelta.dy < 0);
                  }
                },
                child: widget.body(
                  context,
                  EdgeInsets.only(top: between ? 0 : top),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _bar(
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: topHeight + padding.top, child: widget.top),
                  if (widget.under case final under?)
                    _Measured(
                      onHeight: (height) =>
                          setState(() => _underHeight = height),
                      child: Material(
                        color: colors.surfaceContainer,
                        child: under,
                      ),
                    ),
                ],
              ),
              -1,
            ),
          ),
          if (widget.bottom case final bottom?)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: _bar(
                _Measured(
                  onHeight: (height) => setState(() => _bottomHeight = height),
                  child: Material(
                    elevation: 3,
                    color: colors.surfaceContainer,
                    child: SafeArea(top: false, child: bottom),
                  ),
                ),
                1,
              ),
            ),
          if (!_visible && widget.rest != null)
            Positioned(
              left: padding.left,
              right: padding.right,
              bottom: padding.bottom,
              child: IgnorePointer(child: widget.rest),
            ),
          if (!_visible && widget.badge != null)
            Positioned(
              right: 12 + padding.right,
              bottom: 12 + padding.bottom,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.inverseSurface.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Text(
                      widget.badge!,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: colors.onInverseSurface),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return KeepAwake(enabled: store?.keepScreenOn ?? false, child: shell);
  }

  /// A bar that slides away past its own edge. Touching it keeps it longer.
  Widget _bar(Widget child, int edge) {
    final duration = PortaMotion.of(context, PortaMotion.quick);
    return IgnorePointer(
      ignoring: !_visible,
      child: ExcludeSemantics(
        excluding: !_visible,
        child: ExcludeFocus(
          excluding: !_visible,
          child: AnimatedSlide(
            offset: _visible ? Offset.zero : Offset(0, edge.toDouble()),
            duration: duration,
            curve: PortaMotion.enter,
            child: Listener(
              onPointerDown: (_) => _hide?.cancel(),
              onPointerUp: (_) => _schedule(),
              onPointerCancel: (_) => _schedule(),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Says how tall its child turned out, once the frame is done.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  _RenderMeasured createRenderObject(BuildContext context) =>
      _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) =>
      renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;
  double? _told;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height == _told) return;
    _told = height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onHeight(height);
    });
  }
}

/// One labelled button of a reading screen's bottom bar.
class ReaderAction extends StatelessWidget {
  const ReaderAction({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = onPressed == null
        ? colors.onSurface.withValues(alpha: 0.38)
        : selected
        ? colors.primary
        : colors.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        selected: selected,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 44),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
