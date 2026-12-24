import 'package:flutter/widgets.dart';

import 'haven.dart';

/// Haven for the screens below. It is null where Haven is not offered, and
/// then PORTA does not mention it.
class HavenScope extends InheritedWidget {
  const HavenScope({super.key, required this.haven, required super.child});

  final Haven? haven;

  static Haven? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HavenScope>()?.haven;

  /// For actions, which run once and do not rebuild.
  static Haven? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<HavenScope>()?.haven;

  @override
  bool updateShouldNotify(HavenScope oldWidget) => haven != oldWidget.haven;
}
