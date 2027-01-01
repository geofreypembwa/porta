import 'dart:async';
import 'dart:typed_data';

import 'package:dbus/dbus.dart';

/// The desktop has no keyring that answers, or the person did not unlock it.
class KeyringUnavailable implements Exception {
  const KeyringUnavailable();
}

/// Random secrets kept in the desktop's keyring (the Secret Service, which
/// GNOME Keyring and KWallet provide). Haven's PIN only works together with
/// one, so a copy of Haven's folder taken elsewhere cannot be tried PIN by PIN.
///
/// It is no defence against another program run by the same person while the
/// keyring is unlocked: Linux gives every such program the same access.
class Keyring {
  Keyring({DBusClient Function()? bus}) : _bus = bus ?? DBusClient.session;

  final DBusClient Function() _bus;

  static const _name = 'org.freedesktop.secrets';
  static const _service = 'org.freedesktop.Secret.Service';
  static Map<String, String> _attributes(String id) => {
    'application': 'com.brisk.porta',
    'use': 'haven',
    'id': id,
  };

  /// The secret stored as [id], or null when there is none.
  Future<Uint8List?> read(String id) =>
      _session((client, session) => _read(client, session, id));

  /// Stores [secret] as [id].
  Future<void> write(String id, Uint8List secret) =>
      _session((client, session) => _write(client, session, id, secret));

  Future<T> _session<T>(
    Future<T> Function(DBusClient client, DBusObjectPath session) work,
  ) async {
    DBusClient? client;
    try {
      client = _bus();
      final opened = await _call(
        client,
        '/org/freedesktop/secrets',
        _service,
        'OpenSession',
        // "plain": the secret crosses the person's own session bus only.
        [const DBusString('plain'), const DBusVariant(DBusString(''))],
        'vo',
      );
      return await work(client, opened[1].asObjectPath());
    } on Object {
      // Errors from the bus are not all Exceptions.
      throw const KeyringUnavailable();
    } finally {
      await client?.close();
    }
  }

  Future<Uint8List?> _read(
    DBusClient client,
    DBusObjectPath session,
    String id,
  ) async {
    final found = await _call(
      client,
      '/org/freedesktop/secrets',
      _service,
      'SearchItems',
      [_dictionary(_attributes(id))],
      'aoao',
    );
    final unlocked = found[0].asObjectPathArray().toList();
    final locked = found[1].asObjectPathArray().toList();
    if (unlocked.isEmpty && locked.isNotEmpty) {
      await _unlock(client, locked);
      unlocked.addAll(locked);
    }
    if (unlocked.isEmpty) return null;
    final secret = await _call(
      client,
      unlocked.first.value,
      'org.freedesktop.Secret.Item',
      'GetSecret',
      [session],
      '(oayays)',
    );
    return Uint8List.fromList(
      secret.single.asStruct()[2].asByteArray().toList(),
    );
  }

  Future<void> _write(
    DBusClient client,
    DBusObjectPath session,
    String id,
    Uint8List secret,
  ) async {
    final collection = (await _call(
      client,
      '/org/freedesktop/secrets',
      _service,
      'ReadAlias',
      [const DBusString('default')],
      'o',
    )).single.asObjectPath();
    if (collection.value == '/') throw const KeyringUnavailable();
    await _unlock(client, [collection]);
    final made = await _call(
      client,
      collection.value,
      'org.freedesktop.Secret.Collection',
      'CreateItem',
      [
        DBusDict.stringVariant({
          'org.freedesktop.Secret.Item.Label': const DBusString('PORTA Haven'),
          'org.freedesktop.Secret.Item.Attributes': _dictionary(
            _attributes(id),
          ),
        }),
        DBusStruct([
          session,
          DBusArray.byte(const []),
          DBusArray.byte(secret),
          const DBusString('application/octet-stream'),
        ]),
        const DBusBoolean(true),
      ],
      'oo',
    );
    await _answer(client, made[1].asObjectPath());
  }

  Future<void> _unlock(DBusClient client, List<DBusObjectPath> objects) async {
    final answer = await _call(
      client,
      '/org/freedesktop/secrets',
      _service,
      'Unlock',
      [DBusArray.objectPath(objects)],
      'aoo',
    );
    await _answer(client, answer[1].asObjectPath());
  }

  /// Shows the keyring's own question, when it has one, and waits for it.
  Future<void> _answer(DBusClient client, DBusObjectPath prompt) async {
    if (prompt.value == '/') return;
    final done = DBusSignalStream(
      client,
      sender: _name,
      interface: 'org.freedesktop.Secret.Prompt',
      name: 'Completed',
      path: prompt,
    ).first;
    await _call(
      client,
      prompt.value,
      'org.freedesktop.Secret.Prompt',
      'Prompt',
      [const DBusString('')],
      '',
    );
    final signal = await done.timeout(const Duration(minutes: 2));
    if (signal.values.first.asBoolean()) throw const KeyringUnavailable();
  }

  Future<List<DBusValue>> _call(
    DBusClient client,
    String path,
    String interface,
    String name,
    List<DBusValue> values,
    String reply,
  ) async =>
      (await client
              .callMethod(
                destination: _name,
                path: DBusObjectPath(path),
                interface: interface,
                name: name,
                values: values,
                replySignature: DBusSignature(reply),
              )
              .timeout(const Duration(seconds: 10)))
          .returnValues;

  static DBusDict _dictionary(Map<String, String> values) =>
      DBusDict(DBusSignature('s'), DBusSignature('s'), {
        for (final entry in values.entries)
          DBusString(entry.key): DBusString(entry.value),
      });
}
