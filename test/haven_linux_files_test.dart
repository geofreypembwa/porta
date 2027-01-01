@TestOn('linux')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/haven/haven.dart';
import 'package:porta/features/haven/haven_files.dart';
import 'package:porta/features/haven/haven_lock.dart';
import 'package:porta/features/haven/linux/haven_cipher.dart';
import 'package:porta/features/haven/linux/keyring.dart';
import 'package:porta/features/haven/linux/libcrypto.dart';
import 'package:porta/features/haven/linux/linux_haven.dart';
import 'package:porta/features/haven/linux/linux_haven_keys.dart';
import 'package:porta/features/haven/linux/sealed_vault.dart';

class _Ring extends Keyring {
  final secrets = <String, Uint8List>{};

  @override
  Future<Uint8List?> read(String id) async => secrets[id];

  @override
  Future<void> write(String id, Uint8List secret) async =>
      secrets[id] = Uint8List.fromList(secret);
}

class _Storage extends HavenPhoneStorage {
  var forgotten = 0;

  @override
  Future<int?> freeBytes() async => null;

  @override
  Future<void> forgetThumbnails() async => forgotten++;

  @override
  Future<void> mediaChanged(List<String> paths) async {}
}

/// A disk that does not give back what was written to it.
class _Corrupting extends HavenCipher {
  _Corrupting() : super(LibCrypto.load()!);

  @override
  Future<void> encryptFile(
    File source,
    File target,
    Uint8List key, {
    void Function(int bytes)? onBytes,
  }) async {
    await super.encryptFile(source, target, key, onBytes: onBytes);
    final bytes = await target.readAsBytes();
    await target.writeAsBytes(bytes..[bytes.length - 1] ^= 1);
  }
}

void main() {
  late Directory root, home, inside;
  late _Ring ring;
  late LinuxHavenKeys keys;
  late _Storage storage;
  late Bin bin;
  late Haven haven;

  final content = Uint8List.fromList([
    for (var i = 0; i < 3 << 19; i++) i * 7 % 251,
  ]);

  Haven build({Bin? with_}) => linuxHaven(
    bin: with_ ?? bin,
    keys: keys,
    lock: HavenLock(keys: keys),
    storage: storage,
    folder: () async => inside,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('porta-haven-');
    home = await Directory('${root.path}/home').create();
    inside = Directory('${root.path}/haven');
    ring = _Ring();
    keys = LinuxHavenKeys(
      cipher: HavenCipher(LibCrypto.load()!),
      keyring: ring,
      memory: 64,
    );
    storage = _Storage();
    bin = Bin();
    haven = build();
    await haven.lock.begin('4826');
    await haven.lock.confirmCode(haven.lock.codeToConfirm!.split('-').last);
    expect(haven.lock.isOpen, isTrue);
  });

  tearDown(() async {
    haven.dispose();
    await root.delete(recursive: true);
  });

  Future<File> secret() =>
      File('${home.path}/secret plan.txt').writeAsBytes(content);

  List<File> kept() => inside.listSync().whereType<File>().toList();

  Future<void> unlock() async {
    expect(await haven.lock.openWithPin('4826'), PinResult.opened);
  }

  test('what is kept says nothing without the key', () async {
    final file = await secret();
    await haven.files.moveIn(file.uri);

    expect(file.existsSync(), isFalse);
    expect(storage.forgotten, 1);
    for (final one in kept()) {
      final text = String.fromCharCodes(one.readAsBytesSync());
      expect(text, isNot(contains('secret')), reason: one.path);
      expect(text, isNot(contains(home.path)), reason: one.path);
    }
    final data = kept().singleWhere((f) => f.path.endsWith('.data'));
    expect(
      data.readAsBytesSync().sublist(40, 140),
      isNot(content.sublist(0, 100)),
    );
    expect(haven.files.items.single.bytes, content.length);
  });

  test('locking forgets the names, and opening reads them again', () async {
    final file = await secret();
    await haven.files.moveIn(file.uri);
    haven.lock.lock();
    await haven.files.closeViews();
    expect(haven.files.items, isEmpty);
    expect(haven.files.loaded, isFalse);
    // PORTA still knows the file is away, and keeps what it knows of it.
    expect(bin.isElsewhere!(file.uri), isTrue);
    expect(bin.isElsewhere!(File('${home.path}/other').uri), isFalse);

    // A new start, still locked: the same.
    final again = Bin();
    final next = build(with_: again);
    await next.files.load();
    expect(next.files.items, isEmpty);
    expect(again.isElsewhere!(file.uri), isTrue);

    await unlock();
    await haven.files.load();
    expect(haven.files.items.single.name, 'secret plan.txt');
  });

  test('a file is unlocked only to view, and moves out whole', () async {
    final file = await secret();
    final item = await haven.files.moveIn(file.uri);
    final views = Directory('${inside.path}/open');

    final viewed = await haven.files.open(item);
    final copies = views.listSync().whereType<File>().toList();
    expect(copies.single.readAsBytesSync(), content);
    expect(copies.single.path, endsWith('.txt'));
    expect(copies.single.path, isNot(contains('secret')));
    expect(viewed.private, isTrue);
    await haven.files.closeViews();
    expect(views.existsSync(), isFalse);

    // Locking removes it too.
    await haven.files.open(item);
    haven.lock.lock();
    await haven.files.closeViews();
    expect(views.existsSync(), isFalse);

    await unlock();
    await haven.files.load();
    final landed = await haven.files.moveOut(haven.files.items.single);
    expect(File.fromUri(landed).readAsBytesSync(), content);
    expect(kept(), isEmpty);
  });

  test('a changed file is refused and kept', () async {
    final file = await secret();
    final item = await haven.files.moveIn(file.uri);
    final data = kept().singleWhere((f) => f.path.endsWith('.data'));
    data.writeAsBytesSync(data.readAsBytesSync()..[1000] ^= 1);

    await expectLater(
      haven.files.moveOut(item),
      throwsA(isA<HavenMoveFailure>()),
    );
    await expectLater(haven.files.open(item), throwsException);
    expect(data.existsSync(), isTrue);
    expect(home.listSync(), isEmpty);
    expect(Directory('${inside.path}/open').listSync(), isEmpty);
  });

  test('a copy that does not read back keeps the original', () async {
    final files = HavenFiles(
      bin: Bin(),
      folder: () async => inside,
      phone: storage,
      vault: SealedVault(cipher: _Corrupting(), key: () => keys.key),
    );
    final file = await secret();
    await expectLater(files.moveIn(file.uri), throwsA(isA<HavenMoveFailure>()));
    expect(file.readAsBytesSync(), content);
    expect(kept(), isEmpty);
  });

  test('locking half way through a move keeps the original', () async {
    final file = await secret();
    await expectLater(
      haven.files.moveIn(file.uri, onProgress: (_) => haven.lock.lock()),
      throwsA(isA<HavenMoveFailure>()),
    );
    expect(file.readAsBytesSync(), content);
    await haven.files.closeViews();
    expect(kept(), isEmpty);
  });
}
