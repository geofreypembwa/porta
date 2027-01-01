@TestOn('linux')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/haven/haven_keys.dart';
import 'package:porta/features/haven/linux/haven_cipher.dart';
import 'package:porta/features/haven/linux/keyring.dart';
import 'package:porta/features/haven/linux/libcrypto.dart';
import 'package:porta/features/haven/linux/linux_haven_keys.dart';

/// A stand-in for GNOME Keyring or KWallet: one collection of items.
class _Secrets extends DBusObject {
  _Secrets() : super(DBusObjectPath('/org/freedesktop/secrets'));

  static final collection = DBusObjectPath(
    '/org/freedesktop/secrets/collection/login',
  );

  /// Each item's secret, by the entry name PORTA gave it.
  final items = <String, DBusValue>{};

  static DBusObjectPath item(String id) =>
      DBusObjectPath('${collection.value}/i$id');

  static String idOf(DBusValue attributes) =>
      attributes.asDict()[const DBusString('id')]!.asString();

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    switch (methodCall.name) {
      case 'OpenSession':
        return DBusMethodSuccessResponse([
          const DBusVariant(DBusString('')),
          DBusObjectPath('/org/freedesktop/secrets/session/1'),
        ]);
      case 'SearchItems':
        final id = idOf(methodCall.values.first);
        return DBusMethodSuccessResponse([
          DBusArray.objectPath([if (items.containsKey(id)) item(id)]),
          DBusArray.objectPath([]),
        ]);
      case 'ReadAlias':
        return DBusMethodSuccessResponse([collection]);
      case 'Unlock':
        return DBusMethodSuccessResponse([
          methodCall.values.first,
          DBusObjectPath('/'),
        ]);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }
}

class _Collection extends DBusObject {
  _Collection(this.secrets) : super(_Secrets.collection);
  final _Secrets secrets;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    final properties = methodCall.values.first.asStringVariantDict();
    final id = _Secrets.idOf(
      properties['org.freedesktop.Secret.Item.Attributes']!,
    );
    secrets.items[id] = methodCall.values[1];
    await client!.registerObject(_Item(secrets, id));
    return DBusMethodSuccessResponse([_Secrets.item(id), DBusObjectPath('/')]);
  }
}

class _Item extends DBusObject {
  _Item(this.secrets, this.id) : super(_Secrets.item(id));
  final _Secrets secrets;
  final String id;

  @override
  Future<DBusMethodResponse> handleMethodCall(
    DBusMethodCall methodCall,
  ) async => DBusMethodSuccessResponse([secrets.items[id]!]);
}

void main() {
  late Directory folder;
  late DBusServer server;
  late DBusClient service;
  late _Secrets secrets;
  late LinuxHavenKeys keys;

  setUp(() async {
    // A bus of the test's own: the person's keyring is never touched.
    folder = await Directory.systemTemp.createTemp('porta-ring-');
    server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: folder));
    secrets = _Secrets();
    service = DBusClient(address);
    await service.registerObject(secrets);
    await service.registerObject(_Collection(secrets));
    await service.requestName('org.freedesktop.secrets');
    keys = LinuxHavenKeys(
      cipher: HavenCipher(LibCrypto.load()!),
      keyring: Keyring(bus: () => DBusClient(address)),
      // Small, so the tests are quick.
      memory: 64,
    );
  });

  tearDown(() async {
    await service.close();
    await server.close();
    await folder.delete(recursive: true);
  });

  final refused = throwsA(isA<HavenKeyException>());

  test('the right PIN opens the same key, a wrong one nothing', () async {
    final made = await keys.create('4826');
    final key = Uint8List.fromList(keys.key);
    await keys.close();
    expect(() => keys.key, refused);

    expect(await keys.openWithPin('4827', made.pin), isFalse);
    expect(keys.isOpen, isFalse);
    expect(await keys.openWithPin('4826', made.pin), isTrue);
    expect(keys.key, key);
    // Neither the key nor the PIN is in what gets saved.
    expect(made.pin, isNot(contains('4826')));
  });

  test('the recovery code works without the keyring', () async {
    final made = await keys.create('4826');
    final key = Uint8List.fromList(keys.key);
    await keys.close();
    secrets.items.clear();

    await expectLater(keys.openWithPin('4826', made.pin), refused);
    expect(made.code, matches(r'^[0-9A-Z]{4}(-[0-9A-Z]{4}){4}$'));
    expect(
      await keys.openWithCode(made.code.toLowerCase(), made.codeBlob),
      isTrue,
    );
    expect(keys.key, key);
    await keys.close();
    expect(await keys.openWithCode('AAAA-AAAA', made.codeBlob), isFalse);
  });

  test('after the keyring is lost, a new PIN can be set', () async {
    final made = await keys.create('4826');
    final key = Uint8List.fromList(keys.key);
    await keys.close();
    secrets.items.clear();

    expect(await keys.openWithCode(made.code, made.codeBlob), isTrue);
    final next = await keys.wrapPin('7391');
    await keys.close();
    expect(await keys.openWithPin('7391', next), isTrue);
    expect(keys.key, key);
  });

  test('a new PIN that is not saved leaves the old one working', () async {
    final made = await keys.create('4826');
    await keys.wrapPin('7391');
    await keys.close();
    expect(await keys.openWithPin('4826', made.pin), isTrue);
  });

  test('a copy of the saved lock is no use with another keyring', () async {
    final made = await keys.create('4826');
    await keys.close();
    // The same entry name, holding another computer's secret.
    final id = made.pin.split('.').last;
    final other = Uint8List.fromList((await keys.keyring.read(id))!);
    await keys.keyring.write(id, other..[0] ^= 1);
    expect(await keys.openWithPin('4826', made.pin), isFalse);
  });

  test('without a keyring no Haven is made', () async {
    await service.releaseName('org.freedesktop.secrets');
    await expectLater(keys.create('4826'), refused);
    expect(keys.isOpen, isFalse);
  });

  test('a saved lock that asks for too much memory is refused', () async {
    final made = await keys.create('4826');
    final parts = made.pin.split('.')..[1] = '99999999';
    await expectLater(keys.openWithPin('4826', parts.join('.')), refused);
  });

  test('the computer says how long it has been on', () async {
    final now = await keys.phone();
    expect(now.elapsed, greaterThan(Duration.zero));
    expect(now.screenLock || now.fingerprint, isFalse);
    expect((await keys.phone()).boot, now.boot);
  });
}
