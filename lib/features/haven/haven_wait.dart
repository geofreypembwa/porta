import 'haven_keys.dart';

/// A wait measured by the phone's running clock, so changing the date does
/// not shorten it.
///
/// Across a restart it counts what was last saved plus the time the phone has
/// been on since. The time it was off is not counted.
class HavenWait {
  const HavenWait({
    required this.total,
    required this.served,
    required this.boot,
    required this.mark,
  });

  HavenWait.start(this.total, HavenPhone now)
    : served = Duration.zero,
      boot = now.boot,
      mark = now.elapsed;

  final Duration total;
  final Duration served;

  /// The start of the phone, and the moment in it, that [served] runs up to.
  final int boot;
  final Duration mark;

  Duration get left => served >= total ? Duration.zero : total - served;
  bool get over => served >= total;

  HavenWait at(HavenPhone now) {
    final since = now.boot == boot ? now.elapsed - mark : now.elapsed;
    return HavenWait(
      total: total,
      served: since.isNegative ? served : served + since,
      boot: now.boot,
      mark: now.elapsed,
    );
  }

  Map<String, Object?> toJson() => {
    'total': total.inMilliseconds,
    'served': served.inMilliseconds,
    'boot': boot,
    'mark': mark.inMilliseconds,
  };

  static HavenWait? decode(Object? value) {
    if (value == null) return null;
    if (value
        case {
          'total': final int total,
          'served': final int served,
          'boot': final int boot,
          'mark': final int mark,
        }
        when total >= 0 && served >= 0) {
      return HavenWait(
        total: Duration(milliseconds: total),
        served: Duration(milliseconds: served),
        boot: boot,
        mark: Duration(milliseconds: mark),
      );
    }
    throw const FormatException('Damaged wait');
  }
}
