import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/haven/haven_keys.dart';
import 'package:porta/features/haven/haven_lock.dart';

import 'support/fake_haven_keys.dart';

const pin = '493817';
const wrong = '000111';

void main() {
  late Directory folder;
  late FakeHavenKeys keys;
  late DateTime now;

  File file(String name) => File('${folder.path}/$name');
  HavenLock build() => HavenLock(
    keys: keys,
    data: JsonFile(() async => file('lock.json'), maxBytes: 1 << 16),
    spare: JsonFile(() async => file('copy.json'), maxBytes: 1 << 16),
    clock: () => now,
  );

  /// PORTA closed and started again.
  Future<HavenLock> reopen() async {
    final lock = build();
    await lock.load();
    await lock.refresh();
    return lock;
  }

  Future<HavenLock> setUpHaven() async {
    final lock = build();
    await lock.load();
    await lock.refresh();
    await lock.begin(pin);
    expect(await lock.confirmCode('EE01'), isTrue);
    return lock;
  }

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta-haven');
    keys = FakeHavenKeys();
    now = DateTime(2026, 12, 24, 12);
  });
  tearDown(() => folder.delete(recursive: true));

  test('PINs need 4 to 12 digits and not a simple row', () {
    for (final bad in ['', '123', '1234', '4321', '0000', '12a4', '1' * 13]) {
      expect(HavenLock.checkPin(bad), isNotNull, reason: bad);
    }
    for (final good in ['1357', '4938', pin, '493817493817']) {
      expect(HavenLock.checkPin(good), isNull, reason: good);
    }
  });

  test('the PINs people choose most are refused', () {
    for (final bad in [
      '1212',
      '6969',
      '123123',
      '1122',
      '1998',
      '2026',
      '2580',
    ]) {
      expect(HavenLock.checkPin(bad), contains('easy to guess'), reason: bad);
    }
  });

  group('setup', () {
    test('saves nothing until the recovery code is confirmed', () async {
      final lock = build();
      await lock.load();
      await lock.begin(pin);
      expect(lock.state, HavenState.confirmingCode);
      expect(file('lock.json').existsSync(), isFalse);
      expect(await lock.confirmCode('XXXX'), isFalse);
      expect(file('lock.json').existsSync(), isFalse);
      expect(await lock.confirmCode(' ee01 '), isTrue);
      expect(lock.state, HavenState.open);
      expect(lock.codeToConfirm, isNull);
      expect((await reopen()).state, HavenState.locked);
    });

    test('leaving PORTA half way starts over', () async {
      final lock = build();
      await lock.load();
      await lock.begin(pin);
      lock.handleLifecycle(AppLifecycleState.hidden);
      expect(lock.state, HavenState.fresh);
      expect(lock.codeToConfirm, isNull);
      expect(await lock.confirmCode('EE01'), isFalse);
      expect(keys.open, isFalse);
    });
  });

  group('opening', () {
    test('the right PIN opens, a wrong one does not', () async {
      await setUpHaven();
      final lock = await reopen();
      expect(await lock.openWithPin(wrong), PinResult.wrong);
      expect(lock.isOpen, isFalse);
      expect(await lock.openWithPin(pin), PinResult.opened);
      expect(lock.isOpen, isTrue);
      expect(lock.triesLeft, HavenLock.freeTries);
    });

    test(
      'waits grow after five wrong tries, and block the right PIN',
      () async {
        await setUpHaven();
        final lock = await reopen();
        for (var i = 0; i < 4; i++) {
          expect(await lock.openWithPin(wrong), PinResult.wrong);
        }
        for (final wait in const [
          Duration(seconds: 30),
          Duration(minutes: 1),
          Duration(minutes: 5),
          Duration(minutes: 15),
          Duration(hours: 1),
          Duration(hours: 1),
        ]) {
          expect(await lock.openWithPin(wrong), PinResult.waiting);
          expect(lock.pinWait, wait);
          final checks = keys.pinChecks;
          keys.pass(wait - const Duration(seconds: 1));
          expect(await lock.openWithPin(pin), PinResult.waiting);
          expect(keys.pinChecks, checks, reason: 'not even checked');
          keys.pass(const Duration(seconds: 1));
        }
        expect(await lock.openWithPin(pin), PinResult.opened);
      },
    );

    test('closing PORTA during a check does not give the try back', () async {
      await setUpHaven();
      final lock = await reopen();
      keys.hold = Completer();
      unawaited(lock.openWithPin(wrong));
      while (keys.pinChecks == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect((await reopen()).triesLeft, HavenLock.freeTries - 1);
      keys.hold!.complete();
      await lock.refresh();
    });

    test(
      'changing the date does not shorten a wait; a restart keeps it',
      () async {
        await setUpHaven();
        var lock = await reopen();
        for (var i = 0; i < 7; i++) {
          await lock.openWithPin(wrong);
          if (i < 6) keys.pass(lock.pinWait);
        }
        expect(lock.pinWait, const Duration(minutes: 5));
        now = now.add(const Duration(days: 400));
        keys.pass(const Duration(minutes: 1));
        await lock.refresh();
        expect(lock.pinWait, const Duration(minutes: 4));
        keys.restart(on: const Duration(minutes: 1));
        lock = await reopen();
        expect(lock.pinWait, const Duration(minutes: 3));
      },
    );

    test('a lock during the check wins over the right PIN', () async {
      final lock = await setUpHaven();
      lock.lock();
      // The PIN pad is up and PORTA leaves while the key is being worked out.
      final again = await reopen();
      keys.hold = Completer();
      final settings = again.openWithPin(pin);
      while (keys.pinChecks == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      again.handleLifecycle(AppLifecycleState.hidden);
      keys.hold!.complete();
      expect(await settings, isNot(PinResult.opened));
      expect(again.isOpen, isFalse);
      expect(keys.open, isFalse);
    });
  });

  group('fingerprint', () {
    test('opens only when it was turned on', () async {
      final lock = await setUpHaven();
      lock.lock();
      await lock.openWithFingerprint();
      expect(lock.isOpen, isFalse);
      await lock.openWithPin(pin);
      await lock.setFingerprint(true);
      lock.lock();
      await lock.openWithFingerprint();
      expect(lock.isOpen, isTrue);
    });

    test('is turned off when the phone’s fingerprints change', () async {
      final lock = await setUpHaven();
      await lock.setFingerprint(true);
      lock.lock();
      keys.fingerprintProblem = HavenKeyProblem.stale;
      await expectLater(
        lock.openWithFingerprint(),
        throwsA(isA<HavenFailure>()),
      );
      expect(lock.isOpen, isFalse);
      expect(lock.fingerprintOn, isFalse);
      expect(lock.fingerprintStale, isTrue);
      expect((await reopen()).fingerprintOn, isFalse);
    });

    test('a closed prompt is not an error', () async {
      final lock = await setUpHaven();
      await lock.setFingerprint(true);
      lock.lock();
      keys.fingerprintProblem = HavenKeyProblem.cancelled;
      await lock.openWithFingerprint();
      expect(lock.state, HavenState.locked);
      expect(lock.fingerprintOn, isTrue);
    });
  });

  group('a forgotten PIN', () {
    test('the recovery code works once and gives a new PIN and code', () async {
      await setUpHaven();
      final lock = await reopen();
      const old = 'AAAA-BBBB-CCCC-DDDD-EE01';
      expect(await lock.useCode('AAAA-BBBB-CCCC-DDDD-EE09'), isFalse);
      expect(await lock.useCode(old), isTrue);
      expect(lock.state, HavenState.choosingPin);
      final code = await lock.choosePin('860213');
      expect(code, isNot(old));
      expect(lock.isOpen, isTrue);
      lock.lock();
      expect(await lock.useCode(old), isFalse);
      expect(await lock.openWithPin(pin), PinResult.wrong);
      expect(await lock.openWithPin('860213'), PinResult.opened);
    });

    test('leaving before the new PIN is chosen leaves the old one', () async {
      await setUpHaven();
      final lock = await reopen();
      await lock.useCode('AAAA-BBBB-CCCC-DDDD-EE01');
      lock.handleLifecycle(AppLifecycleState.hidden);
      expect(lock.state, HavenState.locked);
      await expectLater(lock.choosePin('860213'), throwsA(isA<HavenFailure>()));
      expect(await lock.openWithPin(pin), PinResult.opened);
    });

    test('the screen lock resets only after 24 hours', () async {
      await setUpHaven();
      var lock = await reopen();
      await lock.startReset();
      expect(lock.state, HavenState.locked);
      expect(keys.open, isFalse, reason: 'starting must not leave it open');
      expect(lock.resetLeft, const Duration(hours: 24));
      keys.pass(const Duration(hours: 23, minutes: 59));
      now = now.add(const Duration(days: 30));
      await lock.finishReset();
      expect(lock.state, HavenState.locked);
      // The phone restarts; the progress seen so far is kept.
      keys.restart();
      lock = await reopen();
      expect(lock.resetLeft, const Duration(minutes: 1));
      keys.pass(const Duration(minutes: 1));
      await lock.finishReset();
      expect(lock.state, HavenState.choosingPin);
      await lock.choosePin('860213');
      expect(lock.resetLeft, isNull);
    });

    test(
      'the right PIN cancels a reset; closing the prompt starts none',
      () async {
        await setUpHaven();
        final lock = await reopen();
        keys.screenLockProblem = HavenKeyProblem.cancelled;
        await lock.startReset();
        expect(lock.resetLeft, isNull);
        keys.screenLockProblem = null;
        await lock.startReset();
        expect(lock.resetLeft, isNotNull);
        await lock.openWithPin(pin);
        expect(lock.resetLeft, isNull);
        expect((await reopen()).resetLeft, isNull);
      },
    );

    test('a fingerprint leaves the reset for the person to cancel', () async {
      final lock = await setUpHaven();
      await lock.setFingerprint(true);
      lock.lock();
      await lock.startReset();
      await lock.openWithFingerprint();
      expect(lock.isOpen, isTrue);
      expect(lock.resetLeft, isNotNull);
      await lock.cancelReset();
      expect(lock.resetLeft, isNull);
    });

    test(
      'a removed screen lock ends the reset until the PIN is used',
      () async {
        await setUpHaven();
        final lock = await reopen();
        await lock.startReset();
        keys.screenLockProblem = HavenKeyProblem.stale;
        keys.pass(const Duration(hours: 25));
        await expectLater(lock.finishReset(), throwsA(isA<HavenFailure>()));
        expect(lock.screenLockCanReset, isFalse);
        expect(lock.state, HavenState.locked);
        await lock.openWithPin(pin);
        expect(lock.screenLockCanReset, isTrue);
      },
    );
  });

  group('auto-lock', () {
    test(
      'locks at once by default, but not for the notification shade',
      () async {
        final lock = await setUpHaven();
        lock.handleLifecycle(AppLifecycleState.inactive);
        expect(lock.isOpen, isTrue);
        lock.handleLifecycle(AppLifecycleState.hidden);
        expect(lock.state, HavenState.locked);
        expect(keys.open, isFalse);
      },
    );

    test('a delay is kept, and a clock set back locks', () async {
      final lock = await setUpHaven();
      await lock.setAutoLock(HavenAutoLock.oneMinute);
      void trip(Duration away) {
        lock.handleLifecycle(AppLifecycleState.hidden);
        now = now.add(away);
        lock.handleLifecycle(AppLifecycleState.resumed);
      }

      trip(const Duration(seconds: 59));
      expect(lock.isOpen, isTrue);
      trip(const Duration(seconds: 60));
      expect(lock.isOpen, isFalse);
      await lock.openWithPin(pin);
      expect(lock.isOpen, isTrue);
      trip(const Duration(hours: -1));
      expect(lock.isOpen, isFalse);
      expect((await reopen()).autoLock, HavenAutoLock.oneMinute);
    });
  });

  group('settings', () {
    test('nothing changes while Haven is locked', () async {
      final lock = await setUpHaven();
      lock.lock();
      final before = file('lock.json').readAsStringSync();
      for (final change in <Future<Object?> Function()>[
        () => lock.changePin('860213'),
        lock.renewCode,
        () => lock.setFingerprint(true),
        () => lock.setAutoLock(HavenAutoLock.fiveMinutes),
      ]) {
        await expectLater(change(), throwsA(isA<HavenFailure>()));
      }
      expect(file('lock.json').readAsStringSync(), before);
    });

    test('a changed PIN replaces the old one', () async {
      final lock = await setUpHaven();
      await lock.changePin('860213');
      lock.lock();
      expect(await lock.openWithPin(pin), PinResult.wrong);
      expect(await lock.openWithPin('860213'), PinResult.opened);
    });
  });

  group('the saved lock', () {
    test('a damaged file falls back to the copy', () async {
      await setUpHaven();
      file('lock.json').writeAsStringSync('{"version":1,"pin":');
      final lock = await reopen();
      expect(lock.state, HavenState.locked);
      expect(await lock.openWithPin(pin), PinResult.opened);
    });

    test('a missing file with a copy is not a new Haven', () async {
      await setUpHaven();
      file('lock.json').deleteSync();
      expect((await reopen()).state, HavenState.locked);
    });

    test('when both are damaged nothing is written over them', () async {
      await setUpHaven();
      for (final name in ['lock.json', 'copy.json']) {
        file(name).writeAsStringSync('{"version":1,"pin":5}');
      }
      final lock = await reopen();
      expect(lock.state, HavenState.damaged);
      await lock.begin(pin);
      expect(lock.state, HavenState.damaged);
      expect(file('lock.json').readAsStringSync(), '{"version":1,"pin":5}');
    });

    test(
      'holds neither the recovery code nor a plain field for the PIN',
      () async {
        await setUpHaven();
        final text = file('lock.json').readAsStringSync();
        // The fake writes its blobs out; what must not appear is anything else.
        expect(text.replaceAll('"pin:$pin"', ''), isNot(contains(pin)));
        expect(
          text.replaceAll('"code:AAAA-BBBB-CCCC-DDDD-EE01"', ''),
          isNot(contains('EE01')),
        );
      },
    );
  });
}
