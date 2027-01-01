import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Argon2id;

import '../haven_keys.dart';
import 'haven_cipher.dart';
import 'keyring.dart';
import 'libcrypto.dart';

/// Haven's keys on a Linux desktop. There is no key store that keeps a key to
/// itself, so the Haven key is held here while Haven is open, and wiped when it
/// closes. It is saved only wrapped: by the PIN together with a secret in the
/// keyring, and by the recovery code alone, which must keep working when the
/// keyring is lost.
///
/// Every PIN set gets a secret of its own, so a lost keyring does not stop a
/// new PIN, and a change that is not saved leaves the old PIN working.
class LinuxHavenKeys implements HavenComputerKeys {
  LinuxHavenKeys({
    required this.cipher,
    required this.keyring,
    this.memory = _argonMemory,
  });

  final HavenCipher cipher;
  final Keyring keyring;

  /// How much memory Argon2id uses, in KiB; smaller only in tests.
  final int memory;

  static const _argonMemory = 19456, _argonRounds = 2;
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  Uint8List? _key;

  /// The Haven key while Haven is open.
  Uint8List get key =>
      _key ?? (throw const HavenKeyException(HavenKeyProblem.keystore));

  bool get isOpen => _key != null;

  @override
  Future<HavenPhone> phone() async {
    try {
      // The time since the computer started, sleep included, and a number
      // that is another one after each start.
      final up = await File('/proc/uptime').readAsString();
      final boot = await File('/proc/sys/kernel/random/boot_id').readAsString();
      return HavenPhone(
        screenLock: false,
        fingerprint: false,
        elapsed: Duration(
          milliseconds: (double.parse(up.split(' ').first) * 1000).round(),
        ),
        boot: int.parse(
          sha256.convert(utf8.encode(boot.trim())).toString().substring(0, 12),
          radix: 16,
        ),
      );
    } on Exception {
      throw const HavenKeyException(HavenKeyProblem.keystore);
    }
  }

  @override
  Future<HavenNewKeys> create(String pin) async {
    _key = cipher.randomBytes(LibCrypto.keyBytes);
    final String wrapped;
    try {
      // Without a keyring there is no Haven.
      wrapped = await wrapPin(pin);
    } on HavenKeyException {
      await close();
      rethrow;
    }
    final (code, blob) = await newCode();
    return HavenNewKeys(pin: wrapped, code: code, codeBlob: blob);
  }

  /// `L1.memory.rounds.salt.sealed.keyring-entry`
  @override
  Future<bool> openWithPin(String pin, String blob) {
    final dot = blob.lastIndexOf('.');
    final id = blob.substring(dot + 1);
    if (dot < 0 || !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
      throw const HavenKeyException(HavenKeyProblem.keystore);
    }
    return _open(blob.substring(0, dot), 'pin', (salt, memory, rounds) async {
      final pepper = await _ring(() => keyring.read(id));
      if (pepper == null) {
        throw const HavenKeyException(HavenKeyProblem.keystore);
      }
      final stretched = await _stretch(pin, salt, memory, rounds);
      return Uint8List.fromList(Hmac(sha256, pepper).convert(stretched).bytes);
    });
  }

  @override
  Future<bool> openWithCode(String code, String blob) {
    // People write 0 as O and 1 as I or L; the alphabet has none of those.
    final clean = code
        .toUpperCase()
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1')
        .split('')
        .where(_alphabet.contains)
        .join();
    if (clean.length != 20) return Future.value(false);
    return _open(
      blob,
      'code',
      (salt, memory, rounds) => _stretch(clean, salt, memory, rounds),
    );
  }

  @override
  Future<String> wrapPin(String pin) async {
    final id = [
      for (final byte in cipher.randomBytes(16))
        byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    final pepper = cipher.randomBytes(LibCrypto.keyBytes);
    await _ring(() => keyring.write(id, pepper));
    final wrapped = await _wrap('pin', (salt) async {
      final stretched = await _stretch(pin, salt, memory, _argonRounds);
      return Uint8List.fromList(Hmac(sha256, pepper).convert(stretched).bytes);
    });
    return '$wrapped.$id';
  }

  /// 100 random bits as five groups of four letters and digits.
  @override
  Future<(String, String)> newCode() async {
    final random = cipher.randomBytes(20);
    // 32 letters divide 256 evenly, so none is likelier than another.
    final code = [for (final byte in random) _alphabet[byte % 32]].join();
    final blob = await _wrap(
      'code',
      (salt) => _stretch(code, salt, memory, _argonRounds),
    );
    return (
      [for (var i = 0; i < 20; i += 4) code.substring(i, i + 4)].join('-'),
      blob,
    );
  }

  @override
  Future<void> openWithFingerprint(String blob) => _none();

  @override
  Future<void> openWithScreenLock(String blob) => _none();

  @override
  Future<String> wrapFingerprint() => _none();

  @override
  Future<String> wrapScreenLock() => _none();

  static Future<Never> _none() async =>
      throw const HavenKeyException(HavenKeyProblem.unavailable);

  @override
  Future<void> close() async {
    _key?.fillRange(0, _key!.length, 0);
    _key = null;
  }

  /// A desktop offers no way to keep its window out of screenshots.
  @override
  Future<void> secure(bool on) async {}

  /// `L1.memory.rounds.salt.sealed`, the recovery code's form.
  Future<String> _wrap(
    String use,
    Future<Uint8List> Function(Uint8List salt) derive,
  ) async {
    final salt = cipher.randomBytes(16);
    final wrapping = await derive(salt);
    final sealed = cipher.sealBytes(wrapping, key, use: use);
    return [
      'L1',
      memory,
      _argonRounds,
      base64.encode(salt),
      base64.encode(sealed),
    ].join('.');
  }

  /// False when the PIN or code is wrong.
  Future<bool> _open(
    String blob,
    String use,
    Future<Uint8List> Function(Uint8List salt, int memory, int rounds) derive,
  ) async {
    const damaged = HavenKeyException(HavenKeyProblem.keystore);
    final parts = blob.split('.');
    if (parts.length != 5 || parts[0] != 'L1') throw damaged;
    final size = int.tryParse(parts[1]), rounds = int.tryParse(parts[2]);
    // Read from a file, so not allowed to ask for all of the memory.
    if (size == null || rounds == null || size < 8 || size > 1 << 18) {
      throw damaged;
    }
    if (rounds < 1 || rounds > 10) throw damaged;
    final Uint8List salt, sealed;
    try {
      salt = base64.decode(parts[3]);
      sealed = base64.decode(parts[4]);
    } on FormatException {
      throw damaged;
    }
    final wrapping = await derive(salt, size, rounds);
    try {
      _key = cipher.openBytes(wrapping, sealed, use: use);
    } on CryptoMismatch {
      return false;
    }
    return true;
  }

  /// Argon2id, away from the screen's thread.
  static Future<Uint8List> _stretch(
    String text,
    Uint8List salt,
    int memory,
    int rounds,
  ) => Isolate.run(() async {
    final key = await Argon2id(
      parallelism: 1,
      memory: memory,
      iterations: rounds,
      hashLength: 32,
    ).deriveKeyFromPassword(password: text, nonce: salt);
    return Uint8List.fromList(await key.extractBytes());
  });

  static Future<T> _ring<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on KeyringUnavailable {
      throw const HavenKeyException(HavenKeyProblem.keystore);
    }
  }
}
