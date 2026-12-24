import 'dart:ui' show VoidCallback;

/// Lets a few thumbnails load at once and serves the newest request first:
/// after a fast scroll that is what is on screen.
class LoadGate {
  LoadGate(this.limit);

  final int limit;
  final _waiting = <VoidCallback>[];
  int _active = 0;

  void enter(VoidCallback start) {
    if (_active < limit) {
      _active++;
      start();
    } else {
      _waiting.add(start);
    }
  }

  /// Forgets a request that has not started.
  void cancel(VoidCallback start) => _waiting.remove(start);

  /// Every started request calls this once, when it ends.
  void leave() {
    if (_waiting.isEmpty) {
      _active--;
    } else {
      _waiting.removeLast()();
    }
  }
}
