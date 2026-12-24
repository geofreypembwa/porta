import 'dart:async';

import 'package:porta/features/haven/haven_keys.dart';

/// Haven's keys without Android: a blob is the way in, written out.
class FakeHavenKeys implements HavenKeys {
  bool screenLock = true;
  bool fingerprint = true;
  Duration elapsed = const Duration(hours: 5);
  int boot = 7;

  bool open = false;
  bool secured = false;
  int pinChecks = 0;
  int _codes = 0;
  HavenKeyProblem? fingerprintProblem;
  HavenKeyProblem? screenLockProblem;

  /// Holds the next PIN check until it completes.
  Completer<void>? hold;

  void pass(Duration time) => elapsed += time;

  void restart({Duration on = Duration.zero}) {
    boot++;
    elapsed = on;
  }

  void _needOpen() {
    if (!open) throw const HavenKeyException(HavenKeyProblem.keystore);
  }

  @override
  Future<HavenPhone> phone() async => HavenPhone(
    screenLock: screenLock,
    fingerprint: fingerprint,
    elapsed: elapsed,
    boot: boot,
  );

  @override
  Future<HavenNewKeys> create(String pin) async {
    open = true;
    final (code, blob) = await newCode();
    return HavenNewKeys(
      pin: 'pin:$pin',
      code: code,
      codeBlob: blob,
      screenLock: screenLock ? 'screen' : null,
    );
  }

  @override
  Future<bool> openWithPin(String pin, String blob) async {
    pinChecks++;
    await hold?.future;
    if (blob != 'pin:$pin') return false;
    return open = true;
  }

  @override
  Future<bool> openWithCode(String code, String blob) async {
    if (blob != 'code:$code') return false;
    return open = true;
  }

  @override
  Future<void> openWithFingerprint(String blob) async {
    final problem = fingerprintProblem;
    if (problem != null) throw HavenKeyException(problem);
    open = true;
  }

  @override
  Future<void> openWithScreenLock(String blob) async {
    final problem = screenLockProblem;
    if (problem != null) throw HavenKeyException(problem);
    open = true;
  }

  @override
  Future<String> wrapPin(String pin) async {
    _needOpen();
    return 'pin:$pin';
  }

  @override
  Future<(String, String)> newCode() async {
    _needOpen();
    final code = 'AAAA-BBBB-CCCC-DDDD-EE0${++_codes}';
    return (code, 'code:$code');
  }

  @override
  Future<String> wrapFingerprint() async {
    _needOpen();
    return 'finger';
  }

  @override
  Future<String> wrapScreenLock() async {
    _needOpen();
    return 'screen';
  }

  @override
  Future<void> close() async => open = false;

  @override
  Future<void> secure(bool on) async => secured = on;
}
