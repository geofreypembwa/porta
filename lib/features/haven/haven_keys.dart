import 'package:flutter/services.dart';

/// Why Haven's keys could not do what was asked.
enum HavenKeyProblem {
  /// The person closed the fingerprint or screen lock prompt.
  cancelled,

  /// The saved copy no longer works, because a fingerprint was added or the
  /// phone's screen lock was removed.
  stale,

  /// Too many wrong fingerprints; Android wants a pause.
  lockout,

  /// This phone has no fingerprint or screen lock set up.
  unavailable,

  /// The phone's key store failed or lost its key.
  keystore,
}

class HavenKeyException implements Exception {
  const HavenKeyException(this.problem);

  final HavenKeyProblem problem;
}

/// What the phone offers now, and its running clock.
class HavenPhone {
  const HavenPhone({
    required this.screenLock,
    required this.fingerprint,
    required this.elapsed,
    required this.boot,
  });

  final bool screenLock;
  final bool fingerprint;

  /// Time since the phone started, sleep included. Changing the date does not
  /// change it.
  final Duration elapsed;

  /// Goes up each time the phone starts.
  final int boot;
}

/// A new Haven key, wrapped for each way in.
class HavenNewKeys {
  const HavenNewKeys({
    required this.pin,
    required this.code,
    required this.codeBlob,
    this.screenLock,
  });

  final String pin;

  /// The recovery code itself, to show once and never save.
  final String code;
  final String codeBlob;
  final String? screenLock;
}

/// The keys behind Haven's lock. The Haven key itself never reaches Dart:
/// this side saves only wrapped copies of it.
abstract interface class HavenKeys {
  Future<HavenPhone> phone();
  Future<HavenNewKeys> create(String pin);

  /// Whether the PIN was right. The key is then open until [close].
  Future<bool> openWithPin(String pin, String blob);
  Future<bool> openWithCode(String code, String blob);
  Future<void> openWithFingerprint(String blob);
  Future<void> openWithScreenLock(String blob);

  // These need an open key.
  Future<String> wrapPin(String pin);
  Future<(String code, String blob)> newCode();
  Future<String> wrapFingerprint();
  Future<String> wrapScreenLock();

  Future<void> close();

  /// Blocks screenshots and blanks PORTA in the app switcher.
  Future<void> secure(bool on);
}

/// Keys on a computer, where files are encrypted and there is no fingerprint
/// or screen lock. Screens and messages say so.
abstract interface class HavenComputerKeys implements HavenKeys {}

class AndroidHavenKeys implements HavenKeys {
  const AndroidHavenKeys();

  static const _channel = MethodChannel('porta/haven');

  Future<T> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments) as T;
    } on PlatformException catch (error) {
      throw HavenKeyException(
        HavenKeyProblem.values.asNameMap()[error.code] ??
            HavenKeyProblem.keystore,
      );
    } on MissingPluginException {
      throw const HavenKeyException(HavenKeyProblem.unavailable);
    }
  }

  @override
  Future<HavenPhone> phone() async {
    final map = await _call<Map<Object?, Object?>>('status');
    return HavenPhone(
      screenLock: map['screenLock'] == true,
      fingerprint: map['fingerprint'] == true,
      elapsed: Duration(milliseconds: map['elapsed']! as int),
      boot: map['boot']! as int,
    );
  }

  @override
  Future<HavenNewKeys> create(String pin) async {
    final map = await _call<Map<Object?, Object?>>('create', {'pin': pin});
    return HavenNewKeys(
      pin: map['pin']! as String,
      code: map['code']! as String,
      codeBlob: map['codeBlob']! as String,
      screenLock: map['screenLock'] as String?,
    );
  }

  @override
  Future<bool> openWithPin(String pin, String blob) =>
      _call('openWithPin', {'pin': pin, 'blob': blob});

  @override
  Future<bool> openWithCode(String code, String blob) =>
      _call('openWithCode', {'code': code, 'blob': blob});

  @override
  Future<void> openWithFingerprint(String blob) =>
      _call<Object?>('openWithFingerprint', {'blob': blob});

  @override
  Future<void> openWithScreenLock(String blob) =>
      _call<Object?>('openWithScreenLock', {'blob': blob});

  @override
  Future<String> wrapPin(String pin) => _call('wrapPin', {'pin': pin});

  @override
  Future<(String, String)> newCode() async {
    final map = await _call<Map<Object?, Object?>>('newCode');
    return (map['code']! as String, map['blob']! as String);
  }

  @override
  Future<String> wrapFingerprint() => _call('wrapFingerprint');

  @override
  Future<String> wrapScreenLock() => _call('wrapScreenLock');

  @override
  Future<void> close() => _call<Object?>('close');

  @override
  Future<void> secure(bool on) => _call<Object?>('secure', {'on': on});
}
