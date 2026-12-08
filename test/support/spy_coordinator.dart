import 'package:porta/features/media/media_coordinator.dart';

/// Records the last kind released or removed from the shared media coordinator.
class SpyMediaCoordinator extends MediaCoordinator {
  MediaKind? released;
  MediaKind? unregistered;

  @override
  Future<void> release(MediaKind kind) {
    released = kind;
    return super.release(kind);
  }

  @override
  void unregister(MediaKind kind) {
    unregistered = kind;
    super.unregister(kind);
  }
}
