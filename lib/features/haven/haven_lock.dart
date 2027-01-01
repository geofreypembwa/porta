import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:path_provider/path_provider.dart';

import '../audio/data/json_file.dart';
import 'haven_keys.dart';
import 'haven_wait.dart';

enum HavenState {
  /// No Haven yet.
  fresh,

  /// The keys are made and the recovery code is on screen, not confirmed yet.
  confirmingCode,
  locked,

  /// Opened by the recovery code or a finished reset: a new PIN comes first.
  choosingPin,
  open,

  /// The saved lock cannot be read. Nothing is written over it.
  damaged,
}

/// How soon Haven locks after PORTA leaves the screen.
enum HavenAutoLock {
  atOnce('At once', Duration.zero),
  halfMinute('After 30 seconds', Duration(seconds: 30)),
  oneMinute('After 1 minute', Duration(minutes: 1)),
  fiveMinutes('After 5 minutes', Duration(minutes: 5));

  const HavenAutoLock(this.label, this.delay);

  final String label;
  final Duration delay;
}

enum PinResult { opened, wrong, waiting }

/// A lock change that did not happen, in words for the person.
class HavenFailure implements Exception {
  const HavenFailure(this.message);

  final String message;
}

/// Haven's lock: the PIN, its waits, the ways back in and when it closes.
///
/// This class saves only wrapped keys and counters. No PIN and no recovery
/// code is stored or logged.
class HavenLock extends ChangeNotifier {
  HavenLock({
    required this.keys,
    this._data,
    this._spare,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  factory HavenLock.persistent({required HavenKeys keys}) {
    JsonFile file(String name) => JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('haven/$name'));
    }, maxBytes: 64 << 10);
    return HavenLock(
      keys: keys,
      data: file('lock-v1.json'),
      // The lock is the only way to the files, so a second copy is kept.
      spare: file('lock-v1-copy.json'),
    );
  }

  static const minPin = 4;
  static const maxPin = 12;
  static const freeTries = 5;
  static const resetWait = Duration(hours: 24);
  static const _waits = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(hours: 1),
  ];

  final HavenKeys keys;
  final JsonFile? _data;
  final JsonFile? _spare;
  final DateTime Function() _clock;

  HavenState _state = HavenState.fresh;
  _Saved? _saved;
  HavenNewKeys? _setup;
  HavenPhone? _phone;
  bool _fingerprintStale = false;
  bool _disposed = false;

  /// Goes up on every lock, so work begun before a lock cannot reopen it.
  int _session = 0;
  int _prompts = 0;
  int _secureScreens = 0;
  DateTime? _leftAt;
  Timer? _leaving;
  Future<void> _turn = Future.value();

  /// Whether Haven is on a computer rather than a phone.
  bool get onComputer => keys is HavenComputerKeys;

  HavenState get state => _state;
  bool get isOpen => _state == HavenState.open;
  bool get exists => _saved != null;
  bool get fingerprintOn => _saved?.fingerprint != null;
  bool get fingerprintOffered => _phone?.fingerprint ?? false;

  /// A fingerprint was added to the phone since it was turned on here.
  bool get fingerprintStale => _fingerprintStale;
  bool get screenLockCanReset => _saved?.screenLock != null;
  HavenAutoLock get autoLock => _saved?.autoLock ?? HavenAutoLock.atOnce;

  /// The recovery code, only while setup shows it.
  String? get codeToConfirm => _setup?.code;

  /// How long until the PIN can be tried again.
  Duration get pinWait => _saved?.wait?.left ?? Duration.zero;

  /// How long until a forgotten PIN can be replaced; null when no reset runs.
  Duration? get resetLeft => _saved?.reset?.left;

  /// Tries left before the next wait.
  int get triesLeft => freeTries - (_saved?.tries ?? 0);

  Future<void> load() async {
    try {
      _saved = await _read();
      _state = _saved == null ? HavenState.fresh : HavenState.locked;
    } on Exception {
      _state = HavenState.damaged;
    }
    _notify();
  }

  Future<_Saved?> _read() async {
    Object? problem;
    for (final file in [_data, _spare]) {
      if (file == null) continue;
      try {
        final map = await file.read();
        if (map.isNotEmpty) return _Saved.decode(map);
      } on Exception catch (error) {
        problem = error;
      }
    }
    if (problem != null) throw const FormatException('Damaged lock');
    return null;
  }

  /// What [pin] breaks, or null when it can be used.
  static String? checkPin(String pin) {
    if (!RegExp('^[0-9]{$minPin,$maxPin}\$').hasMatch(pin)) {
      return 'Use $minPin to $maxPin digits.';
    }
    final steps = {
      for (var i = 1; i < pin.length; i++)
        pin.codeUnitAt(i) - pin.codeUnitAt(i - 1),
    };
    final row = steps.length == 1 && steps.single.abs() <= 1;
    if (row || _common.hasMatch(pin)) {
      return 'That PIN is easy to guess. Choose one that is not a row such as '
          '1234, a repeat such as 1212 or a year.';
    }
    return null;
  }

  /// What people choose most after rows: a repeated block, two pairs, a year,
  /// and lines drawn on the keypad.
  static final _common = RegExp(
    r'^(?:(\d{2,4})\1+|(\d)\2(\d)\3|19[4-9]\d|20[0-3]\d|'
    r'1004|2580|0852|8520|5683|112233|147258|159753|789456)$',
  );

  // Setting up ---------------------------------------------------------------

  /// Makes Haven's keys. Nothing is saved until [confirmCode].
  Future<void> begin(String pin) => _inTurn(() async {
    if (_state != HavenState.fresh) return;
    _requirePin(pin);
    final session = _session;
    final made = await _tryKeys(() => keys.create(pin));
    if (session != _session) return _closeKeys();
    _setup = made;
    _state = HavenState.confirmingCode;
    _notify();
  });

  /// Finishes setup when [lastGroup] is the end of the recovery code.
  Future<bool> confirmCode(String lastGroup) => _inTurn(() async {
    final made = _setup;
    if (made == null || !_endsWith(made.code, lastGroup)) return false;
    final session = _session;
    await _save(
      _Saved(pin: made.pin, code: made.codeBlob, screenLock: made.screenLock),
    );
    _setup = null;
    _state = session == _session ? HavenState.open : HavenState.locked;
    _notify();
    return true;
  });

  static bool _endsWith(String code, String group) =>
      group.trim().toUpperCase() == code.split('-').last;

  // Opening ------------------------------------------------------------------

  /// Reads the phone's clock and what it offers, and saves how far any wait
  /// has come.
  Future<void> refresh() => _inTurn(_refresh);

  Future<void> _refresh() async {
    final phone = await _tryKeys(keys.phone);
    _phone = phone;
    final saved = _saved;
    if (saved != null && (saved.wait != null || saved.reset != null)) {
      await _save(
        saved.copy(
          wait: () => saved.wait?.at(phone),
          reset: () => saved.reset?.at(phone),
        ),
      );
    }
    _notify();
  }

  Future<PinResult> openWithPin(String pin) => _inTurn(() async {
    final result = await _checkPin(pin);
    if (result == PinResult.opened) await _afterPin();
    return result;
  });

  /// The same check, waits included, for a change made while Haven is open.
  Future<PinResult> confirmPin(String pin) => _inTurn(() => _checkPin(pin));

  Future<PinResult> _checkPin(String pin) async {
    if (_saved == null) return PinResult.wrong;
    await _refresh();
    var saved = _saved!;
    if (saved.wait != null && !saved.wait!.over) return PinResult.waiting;
    // Counted before it is checked, so closing PORTA half way does not give
    // the try back.
    final tries = saved.tries + 1;
    saved = saved.copy(
      tries: tries,
      wait: () => tries < freeTries
          ? null
          : HavenWait.start(
              _waits[(tries - freeTries).clamp(0, _waits.length - 1)],
              _phone!,
            ),
    );
    await _save(saved);
    final session = _session;
    final right = await _tryKeys(() => keys.openWithPin(pin, saved.pin));
    if (!right) {
      _notify();
      return saved.wait == null ? PinResult.wrong : PinResult.waiting;
    }
    await _save(
      // The right PIN also ends a reset someone else may have started.
      saved.copy(tries: 0, wait: () => null, reset: () => null),
    );
    if (session != _session) {
      await _closeKeys();
      return PinResult.wrong;
    }
    return PinResult.opened;
  }

  Future<void> _afterPin() async {
    final saved = _saved!;
    _state = HavenState.open;
    // A screen lock set up since, or changed, gets its copy of the key now.
    if ((_phone?.screenLock ?? false) != (saved.screenLock != null)) {
      await _renewScreenLock();
    }
    _notify();
  }

  Future<void> _renewScreenLock() async {
    String? blob;
    try {
      if (_phone?.screenLock ?? false) blob = await keys.wrapScreenLock();
    } on HavenKeyException {
      // The recovery code still works.
    }
    await _save(_saved!.copy(screenLock: () => blob));
  }

  Future<void> openWithFingerprint() => _inTurn(() async {
    final blob = _saved?.fingerprint;
    if (blob == null || _state != HavenState.locked) return;
    final session = _session;
    try {
      await _prompt(() => keys.openWithFingerprint(blob));
    } on HavenKeyException catch (error) {
      if (error.problem == HavenKeyProblem.stale) {
        _fingerprintStale = true;
        await _save(_saved!.copy(fingerprint: () => null));
        _notify();
      }
      if (error.problem == HavenKeyProblem.cancelled) return;
      throw HavenFailure(_words(error.problem));
    }
    if (session != _session) return _closeKeys();
    _state = HavenState.open;
    _notify();
  });

  // A forgotten PIN ----------------------------------------------------------

  /// Opens with the recovery code. A new PIN and a new code come next.
  Future<bool> useCode(String code) => _inTurn(() async {
    final saved = _saved;
    if (saved == null || _state != HavenState.locked) return false;
    final session = _session;
    if (!await _tryKeys(() => keys.openWithCode(code, saved.code))) {
      return false;
    }
    if (session != _session) {
      await _closeKeys();
      return false;
    }
    _state = HavenState.choosingPin;
    _notify();
    return true;
  });

  /// Starts the 24-hour wait after the phone's screen lock is shown.
  Future<void> startReset() => _inTurn(() async {
    if (_state != HavenState.locked || _saved?.reset != null) return;
    if (!await _showScreenLock()) return;
    await _closeKeys();
    await _refresh();
    await _save(_saved!.copy(reset: () => HavenWait.start(resetWait, _phone!)));
    _notify();
  });

  /// Ends the wait: the screen lock once more, then a new PIN.
  Future<void> finishReset() => _inTurn(() async {
    if (_state != HavenState.locked) return;
    await _refresh();
    if (!(_saved?.reset?.over ?? false)) return;
    final session = _session;
    if (!await _showScreenLock()) return;
    if (session != _session) return _closeKeys();
    _state = HavenState.choosingPin;
    _notify();
  });

  Future<void> cancelReset() => _inTurn(() async {
    if (_state != HavenState.open) return;
    await _save(_saved!.copy(reset: () => null));
    _notify();
  });

  Future<bool> _showScreenLock() async {
    final blob = _saved?.screenLock;
    if (blob == null) {
      throw const HavenFailure(
        'This phone’s screen lock cannot reset Haven. Use your recovery code.',
      );
    }
    try {
      await _prompt(() => keys.openWithScreenLock(blob));
      return true;
    } on HavenKeyException catch (error) {
      if (error.problem == HavenKeyProblem.cancelled) return false;
      if (error.problem == HavenKeyProblem.stale) {
        // Opening with the PIN makes a new copy.
        await _save(_saved!.copy(screenLock: () => null, reset: () => null));
        _notify();
      }
      throw HavenFailure(
        error.problem == HavenKeyProblem.stale
            ? 'This phone’s screen lock was changed or removed, so it can no '
                  'longer reset Haven. Use your recovery code.'
            : _words(error.problem),
      );
    }
  }

  /// Sets the PIN after a code or a reset, and returns a new recovery code:
  /// the old one stops working.
  Future<String> choosePin(String pin) => _inTurn(() async {
    if (_state != HavenState.choosingPin) throw const HavenFailure(_closed);
    _requirePin(pin);
    final session = _session;
    final wrapped = await _tryKeys(() => keys.wrapPin(pin));
    final (code, blob) = await _tryKeys(keys.newCode);
    await _save(
      _saved!.copy(
        pin: wrapped,
        code: blob,
        tries: 0,
        wait: () => null,
        reset: () => null,
      ),
    );
    if (session != _session) throw const HavenFailure(_closed);
    _state = HavenState.open;
    _notify();
    return code;
  });

  // Settings -----------------------------------------------------------------

  Future<void> changePin(String pin) => _whileOpen(() async {
    _requirePin(pin);
    final wrapped = await _tryKeys(() => keys.wrapPin(pin));
    await _save(_saved!.copy(pin: wrapped));
  });

  /// A new recovery code. The old one stops working.
  Future<String> renewCode() => _whileOpen(() async {
    final (code, blob) = await _tryKeys(keys.newCode);
    await _save(_saved!.copy(code: blob));
    return code;
  });

  Future<void> setFingerprint(bool on) => _whileOpen(() async {
    final blob = on ? await _tryKeys(keys.wrapFingerprint) : null;
    await _save(_saved!.copy(fingerprint: () => blob));
    _fingerprintStale = false;
  });

  Future<void> setAutoLock(HavenAutoLock value) =>
      _whileOpen(() => _save(_saved!.copy(autoLock: value)));

  Future<T> _whileOpen<T>(Future<T> Function() change) => _inTurn(() async {
    if (!isOpen) throw const HavenFailure(_closed);
    final result = await change();
    _notify();
    return result;
  });

  // Closing ------------------------------------------------------------------

  /// Closes Haven at once. Screens leave on the next frame.
  void lock() {
    _leaving?.cancel();
    _leaving = null;
    _leftAt = null;
    // Also when already locked: a PIN still being checked must not open it.
    _session++;
    final was = _state;
    if (was != HavenState.open &&
        was != HavenState.choosingPin &&
        was != HavenState.confirmingCode) {
      return;
    }
    _setup = null;
    _state = _saved == null ? HavenState.fresh : HavenState.locked;
    unawaited(_closeKeys());
    _notify();
  }

  /// Told by the app when PORTA leaves or returns to the screen.
  void handleLifecycle(AppLifecycleState lifecycle) {
    switch (lifecycle) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        // Haven's own screen lock prompt can cover PORTA. It is not leaving.
        if (_prompts > 0 || _leftAt != null) return;
        final delay = isOpen ? autoLock.delay : Duration.zero;
        if (delay == Duration.zero) return lock();
        _leftAt = _clock();
        // Android may hold timers back, so the return checks the time too.
        _leaving = Timer(delay, lock);
      case AppLifecycleState.resumed:
        final left = _leftAt;
        _leaving?.cancel();
        _leaving = null;
        _leftAt = null;
        if (left == null) return;
        final away = _clock().difference(left);
        // A clock set back must not keep Haven open.
        if (away.isNegative || away >= autoLock.delay) lock();
      case AppLifecycleState.detached:
        lock();
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// Called by each Haven screen while it is shown.
  void enterScreen() {
    if (_secureScreens++ == 0) unawaited(_secure(true));
  }

  void leaveScreen() {
    if (--_secureScreens == 0) unawaited(_secure(false));
  }

  Future<void> _secure(bool on) async {
    try {
      await keys.secure(on);
    } on HavenKeyException {
      // Screenshots stay possible; the lock itself is not affected.
    }
  }

  // Helpers ------------------------------------------------------------------

  static const _closed =
      'Haven locked before that was done. Open it and try again.';

  static void _requirePin(String pin) {
    final problem = checkPin(pin);
    if (problem != null) throw HavenFailure(problem);
  }

  String _words(HavenKeyProblem problem) => switch (problem) {
    HavenKeyProblem.keystore || HavenKeyProblem.unavailable when onComputer =>
      'PORTA could not use this computer’s keyring. Unlock it, or set up '
          'GNOME Keyring or KWallet, then try again. If you already have a '
          'Haven, your recovery code opens it without the keyring.',
    HavenKeyProblem.cancelled => 'Cancelled.',
    HavenKeyProblem.stale =>
      'The fingerprints on this phone changed. Use your PIN.',
    HavenKeyProblem.lockout =>
      'Too many wrong fingerprints. Use your PIN, or wait a little.',
    HavenKeyProblem.unavailable =>
      'This phone has no fingerprint or screen lock ready to use.',
    HavenKeyProblem.keystore =>
      'This phone’s key store did not answer. Restart the phone and try '
          'again, or use your recovery code.',
  };

  Future<T> _tryKeys<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on HavenKeyException catch (error) {
      throw HavenFailure(_words(error.problem));
    }
  }

  Future<T> _prompt<T>(Future<T> Function() ask) async {
    _prompts++;
    try {
      return await ask();
    } finally {
      _prompts--;
    }
  }

  Future<void> _closeKeys() async {
    try {
      await keys.close();
    } on HavenKeyException {
      // The native side forgets the key when the activity goes as well.
    }
  }

  /// One change at a time, so two quick tries both count.
  Future<T> _inTurn<T>(Future<T> Function() work) {
    final next = _turn.then((_) => work());
    _turn = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _save(_Saved next) async {
    final json = next.toJson();
    try {
      await _data?.write(json);
    } on Exception {
      throw const HavenFailure(
        'PORTA could not save this. Free some space and try again.',
      );
    }
    _saved = next;
    try {
      await _spare?.write(json);
    } on Exception {
      // The main copy is saved; the spare catches up on the next change.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _leaving?.cancel();
    super.dispose();
  }
}

/// What is on disk: wrapped keys, counters and one setting.
class _Saved {
  const _Saved({
    required this.pin,
    required this.code,
    this.screenLock,
    this.fingerprint,
    this.tries = 0,
    this.wait,
    this.reset,
    this.autoLock = HavenAutoLock.atOnce,
  });

  final String pin;
  final String code;
  final String? screenLock;
  final String? fingerprint;
  final int tries;
  final HavenWait? wait;
  final HavenWait? reset;
  final HavenAutoLock autoLock;

  _Saved copy({
    String? pin,
    String? code,
    String? Function()? screenLock,
    String? Function()? fingerprint,
    int? tries,
    HavenWait? Function()? wait,
    HavenWait? Function()? reset,
    HavenAutoLock? autoLock,
  }) => _Saved(
    pin: pin ?? this.pin,
    code: code ?? this.code,
    screenLock: screenLock == null ? this.screenLock : screenLock(),
    fingerprint: fingerprint == null ? this.fingerprint : fingerprint(),
    tries: tries ?? this.tries,
    wait: wait == null ? this.wait : wait(),
    reset: reset == null ? this.reset : reset(),
    autoLock: autoLock ?? this.autoLock,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'pin': pin,
    'code': code,
    'screenLock': screenLock,
    'fingerprint': fingerprint,
    'tries': tries,
    'wait': wait?.toJson(),
    'reset': reset?.toJson(),
    'autoLock': autoLock.name,
  };

  static _Saved decode(Map<String, dynamic> map) {
    if (map
        case {
          'version': 1,
          'pin': final String pin,
          'code': final String code,
          'tries': final int tries,
        }
        when tries >= 0) {
      return _Saved(
        pin: pin,
        code: code,
        screenLock: _optional(map['screenLock']),
        fingerprint: _optional(map['fingerprint']),
        tries: tries,
        wait: HavenWait.decode(map['wait']),
        reset: HavenWait.decode(map['reset']),
        autoLock:
            HavenAutoLock.values.asNameMap()[map['autoLock']] ??
            HavenAutoLock.atOnce,
      );
    }
    throw const FormatException('Damaged lock');
  }

  static String? _optional(Object? value) => switch (value) {
    null => null,
    final String text => text,
    _ => throw const FormatException('Damaged lock'),
  };
}
