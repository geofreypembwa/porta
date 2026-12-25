import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps the screen lit while this widget is shown and [enabled]. Several may
/// be shown at once; the screen may sleep again when the last one goes.
class KeepAwake extends StatefulWidget {
  const KeepAwake({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  /// How the screen is held on. Tests replace it.
  static Future<void> Function(bool on) apply = _wakelock;

  static int _holders = 0;

  static Future<void> _wakelock(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } on Object {
      // A system that cannot do it lets the screen sleep as usual.
    }
  }

  static void _hold(int change) {
    final before = _holders;
    _holders += change;
    if (before == 0 && _holders > 0) unawaited(apply(true));
    if (before > 0 && _holders == 0) unawaited(apply(false));
  }

  @override
  State<KeepAwake> createState() => _KeepAwakeState();
}

class _KeepAwakeState extends State<KeepAwake> {
  bool _holding = false;

  void _sync(bool wanted) {
    if (wanted == _holding) return;
    _holding = wanted;
    KeepAwake._hold(wanted ? 1 : -1);
  }

  @override
  void initState() {
    super.initState();
    _sync(widget.enabled);
  }

  @override
  void didUpdateWidget(KeepAwake oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(widget.enabled);
  }

  @override
  void dispose() {
    _sync(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
