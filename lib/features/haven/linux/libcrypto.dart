import 'dart:ffi';
import 'dart:typed_data';

/// The system's OpenSSL could not be loaded or refused a call.
class CryptoUnavailable implements Exception {
  const CryptoUnavailable();
}

/// Bytes that do not decrypt: a wrong key, or data that was changed.
class CryptoMismatch implements Exception {
  const CryptoMismatch();
}

final class _Context extends Opaque {}

final class _Cipher extends Opaque {}

/// AES-256-GCM from the system's `libcrypto`, which every Linux desktop has.
/// It is about a hundred times faster than doing the same in Dart, and Haven
/// encrypts whole videos.
class LibCrypto {
  LibCrypto._(DynamicLibrary library)
    : _new = library
          .lookupFunction<
            Pointer<_Context> Function(),
            Pointer<_Context> Function()
          >('EVP_CIPHER_CTX_new'),
      _free = library
          .lookupFunction<
            Void Function(Pointer<_Context>),
            void Function(Pointer<_Context>)
          >('EVP_CIPHER_CTX_free'),
      _gcm = library
          .lookupFunction<
            Pointer<_Cipher> Function(),
            Pointer<_Cipher> Function()
          >('EVP_aes_256_gcm'),
      _encryptInit = library.lookupFunction<_InitC, _Init>(
        'EVP_EncryptInit_ex',
      ),
      _encrypt = library.lookupFunction<_UpdateC, _Update>('EVP_EncryptUpdate'),
      _encryptFinal = library.lookupFunction<_FinalC, _Final>(
        'EVP_EncryptFinal_ex',
      ),
      _decryptInit = library.lookupFunction<_InitC, _Init>(
        'EVP_DecryptInit_ex',
      ),
      _decrypt = library.lookupFunction<_UpdateC, _Update>('EVP_DecryptUpdate'),
      _decryptFinal = library.lookupFunction<_FinalC, _Final>(
        'EVP_DecryptFinal_ex',
      ),
      _control = library
          .lookupFunction<
            Int32 Function(Pointer<_Context>, Int32, Int32, Pointer<Uint8>),
            int Function(Pointer<_Context>, int, int, Pointer<Uint8>)
          >('EVP_CIPHER_CTX_ctrl');

  /// The names OpenSSL 4 and 3 are installed under.
  static const libraryNames = ['libcrypto.so.4', 'libcrypto.so.3'];

  /// The system's library, or null when there is none PORTA can use.
  static LibCrypto? load([List<String> names = libraryNames]) {
    for (final name in names) {
      try {
        return LibCrypto._(DynamicLibrary.open(name));
      } on ArgumentError {
        // Not installed, or without what is needed: try the next.
      }
    }
    return null;
  }

  static const keyBytes = 32;
  static const nonceBytes = 12;
  static const tagBytes = 16;
  static const _getTag = 0x10, _setTag = 0x11;

  final Pointer<_Context> Function() _new;
  final void Function(Pointer<_Context>) _free;
  final Pointer<_Cipher> Function() _gcm;
  final _Init _encryptInit, _decryptInit;
  final _Update _encrypt, _decrypt;
  final _Final _encryptFinal, _decryptFinal;
  final int Function(Pointer<_Context>, int, int, Pointer<Uint8>) _control;

  /// [plain] encrypted, followed by the tag that proves it unchanged. A
  /// [nonce] must never be used twice with the same [key].
  Uint8List seal(Uint8List key, Uint8List nonce, Uint8List plain) =>
      _run(key, nonce, plain, encrypt: true);

  /// What [seal] was given. Throws [CryptoMismatch] for a wrong key or nonce,
  /// or when a single bit of [sealed] differs.
  Uint8List open(Uint8List key, Uint8List nonce, Uint8List sealed) {
    if (sealed.length < tagBytes) throw const CryptoMismatch();
    return _run(key, nonce, sealed, encrypt: false);
  }

  Uint8List _run(
    Uint8List key,
    Uint8List nonce,
    Uint8List input, {
    required bool encrypt,
  }) {
    if (key.length != keyBytes || nonce.length != nonceBytes) {
      throw ArgumentError('A 32-byte key and a 12-byte nonce are needed');
    }
    final length = encrypt ? input.length : input.length - tagBytes;
    // One block for everything: key, nonce, the count OpenSSL writes back,
    // the input with its tag, and the output with its tag.
    const head = keyBytes + nonceBytes + 4;
    final size = head + 2 * (length + tagBytes);
    final memory = _Memory.allocate(size);
    final context = _new();
    try {
      if (context == nullptr) throw const CryptoUnavailable();
      final bytes = memory.asTypedList(size)
        ..setAll(0, key)
        ..setAll(keyBytes, nonce);
      final keyAt = memory;
      final nonceAt = memory + keyBytes;
      final count = (memory + keyBytes + nonceBytes).cast<Int32>();
      final from = memory + head;
      final to = from + length + tagBytes;
      bytes.setAll(head, input);

      final init = encrypt ? _encryptInit : _decryptInit;
      _must(init(context, _gcm(), nullptr, keyAt, nonceAt));
      if (length > 0) {
        final update = encrypt ? _encrypt : _decrypt;
        _must(update(context, to, count, from, length));
      }
      if (encrypt) {
        _must(_encryptFinal(context, to + length, count));
        _must(_control(context, _getTag, tagBytes, to + length));
      } else {
        _must(_control(context, _setTag, tagBytes, from + length));
        if (_decryptFinal(context, to + length, count) <= 0) {
          throw const CryptoMismatch();
        }
      }
      return Uint8List.fromList(
        to.asTypedList(encrypt ? length + tagBytes : length),
      );
    } finally {
      if (context != nullptr) _free(context);
      // Nothing readable is left behind in freed memory.
      memory.asTypedList(size).fillRange(0, size, 0);
      _Memory.free(memory);
    }
  }

  static void _must(int result) {
    if (result <= 0) throw const CryptoUnavailable();
  }
}

typedef _InitC = Int32 Function(
  Pointer<_Context>,
  Pointer<_Cipher>,
  Pointer<Void>,
  Pointer<Uint8>,
  Pointer<Uint8>,
);
typedef _Init = int Function(
  Pointer<_Context>,
  Pointer<_Cipher>,
  Pointer<Void>,
  Pointer<Uint8>,
  Pointer<Uint8>,
);
typedef _UpdateC = Int32 Function(
  Pointer<_Context>,
  Pointer<Uint8>,
  Pointer<Int32>,
  Pointer<Uint8>,
  Int32,
);
typedef _Update = int Function(
  Pointer<_Context>,
  Pointer<Uint8>,
  Pointer<Int32>,
  Pointer<Uint8>,
  int,
);
typedef _FinalC = Int32 Function(
  Pointer<_Context>,
  Pointer<Uint8>,
  Pointer<Int32>,
);
typedef _Final = int Function(
  Pointer<_Context>,
  Pointer<Uint8>,
  Pointer<Int32>,
);

/// The C runtime's own `malloc`, so that no package is needed for it.
abstract final class _Memory {
  static final _malloc = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Uint8> Function(IntPtr),
        Pointer<Uint8> Function(int)
      >('malloc');
  static final free = DynamicLibrary.process()
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');

  static Pointer<Uint8> allocate(int size) {
    final memory = _malloc(size);
    if (memory == nullptr) throw const CryptoUnavailable();
    return memory;
  }
}
