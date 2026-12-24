import 'package:flutter/widgets.dart';

import 'haven_lock.dart';

/// Haven for the screens below. The lock is null where Haven is not offered,
/// and then PORTA does not mention it.
class HavenScope extends InheritedWidget {
  const HavenScope({super.key, required this.lock, required super.child});

  final HavenLock? lock;

  static HavenLock? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HavenScope>()?.lock;

  @override
  bool updateShouldNotify(HavenScope oldWidget) => lock != oldWidget.lock;
}
