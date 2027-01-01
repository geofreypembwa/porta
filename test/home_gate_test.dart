import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/online/home_address.dart';
import 'package:porta/features/online/home_gate.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_store.dart';

import 'support/fake_home.dart';

Future<OnlineStore> _store({bool master = true, bool on = true}) async {
  final store = OnlineStore();
  await store.setEnabled(master);
  await store.setFeature(OnlineFeature.homeNetwork, on);
  return store;
}

Matcher _fails(OnlineProblem problem) =>
    throwsA(isA<OnlineFailure>().having((f) => f.problem, 'problem', problem));

final _server = Uri.parse('http://192.168.1.20:8200/dir');

String _reply(String location) =>
    'HTTP/1.1 200 OK\r\nST: x\r\nLocation: $location\r\n\r\n';

void main() {
  test('only home addresses count as home', () {
    for (final home in [
      '10.0.0.1',
      '172.16.0.1',
      '172.31.255.254',
      '192.168.1.20',
      '169.254.1.1',
      'fe80::1',
      'fd12::1',
      '::ffff:192.168.1.20',
    ]) {
      expect(isHomeAddress(InternetAddress(home)), isTrue, reason: home);
    }
    for (final other in [
      '8.8.8.8',
      '172.15.0.1',
      '172.32.0.1',
      '192.169.0.1',
      '100.64.0.1',
      '127.0.0.1',
      '0.0.0.0',
      '224.0.0.1',
      '::1',
      '2001:db8::1',
      '::ffff:8.8.8.8',
    ]) {
      expect(isHomeAddress(InternetAddress(other)), isFalse, reason: other);
    }
  });

  test('only Wi-Fi and cable interfaces lead home', () {
    for (final name in ['wlan0', 'swlan0', 'ap0', 'eth0', 'enp3s0', 'wlp2s0']) {
      expect(isHomeInterface(name), isTrue, reason: name);
    }
    for (final name in ['rmnet_data0', 'ccmni0', 'tun0', 'lo', 'dummy0']) {
      expect(isHomeInterface(name), isFalse, reason: name);
    }
  });

  test('nothing is sent until the switch and the master are on', () async {
    for (final (master, on) in [(false, true), (true, false)]) {
      final transport = FakeHome();
      final gate = HomeGate(
        store: await _store(master: master, on: on),
        transport: transport,
      )..choose(_server);
      await expectLater(gate.search('x'), _fails(OnlineProblem.disabled));
      await expectLater(
        gate.send(_server, sends: 'a request'),
        _fails(OnlineProblem.disabled),
      );
      await expectLater(gate.resolve(_server), _fails(OnlineProblem.disabled));
      expect(transport.searches, isEmpty);
      expect(transport.sent, isEmpty);
    }
  });

  test('a request goes only to a server the person chose', () async {
    final transport = FakeHome();
    final gate = HomeGate(store: await _store(), transport: transport);
    await expectLater(
      gate.send(_server, sends: 'a request'),
      _fails(OnlineProblem.blocked),
    );
    gate.choose(_server);
    await gate.send(_server.resolve('/other'), sends: 'a request');
    // Another device is not chosen with it.
    await expectLater(
      gate.send(_server.replace(host: '192.168.1.21'), sends: 'a request'),
      _fails(OnlineProblem.blocked),
    );
    gate.forget(_server);
    await expectLater(
      gate.send(_server, sends: 'a request'),
      _fails(OnlineProblem.blocked),
    );
    expect(transport.sent.map((s) => s.uri.path), ['/other']);
  });

  test('a chosen address outside the home network is refused', () async {
    final transport = FakeHome()
      ..names['nas.local'] = ['192.168.1.5']
      ..names['sneaky.local'] = ['192.168.1.5', '8.8.8.8'];
    final gate = HomeGate(store: await _store(), transport: transport);
    for (final address in [
      'http://8.8.8.8/x',
      'http://127.0.0.1/x',
      'http://sneaky.local/x',
      'https://192.168.1.5/x',
      'http://me:secret@192.168.1.5/x',
      'file:///etc/passwd',
    ]) {
      final uri = Uri.parse(address);
      gate.choose(uri);
      await expectLater(
        gate.send(uri, sends: 'a request'),
        _fails(OnlineProblem.blocked),
        reason: address,
      );
    }
    expect(transport.sent, isEmpty);

    // A name goes to the address that was checked.
    final nas = Uri.parse('http://nas.local:8200/a');
    gate.choose(nas);
    await gate.send(nas, sends: 'a request');
    expect(transport.sent.single.address.address, '192.168.1.5');
    expect('${await gate.resolve(nas)}', 'http://192.168.1.5:8200/a');
  });

  test('without Wi-Fi or a cable nothing is sent', () async {
    final transport = FakeHome()..local = [];
    final gate = HomeGate(store: await _store(), transport: transport)
      ..choose(_server);
    await expectLater(gate.search('x'), _fails(OnlineProblem.offline));
    await expectLater(
      gate.send(_server, sends: 'a request'),
      _fails(OnlineProblem.offline),
    );
    expect(transport.sent, isEmpty);
    expect(transport.searches, isEmpty);
  });

  test('a search keeps only answers that point back at their sender', () async {
    final transport = FakeHome()
      ..replies = [
        reply('192.168.1.20', _reply('http://192.168.1.20:8200/desc.xml')),
        // The same device answering twice.
        reply('192.168.1.20', _reply('http://192.168.1.20:8200/desc.xml')),
        reply('192.168.1.21', _reply('http://192.168.1.99/desc.xml')),
        reply('192.168.1.22', _reply('https://192.168.1.22/desc.xml')),
        reply('192.168.1.23', _reply('http://example.com/desc.xml')),
        reply('8.8.8.8', _reply('http://8.8.8.8/desc.xml')),
        reply('192.168.1.24', 'NOTIFY * HTTP/1.1\r\n\r\n'),
      ];
    final gate = HomeGate(store: await _store(), transport: transport);
    final found = await gate.search('urn:x:device:MediaServer:1');
    expect(found.map((f) => '${f.description}'), [
      'http://192.168.1.20:8200/desc.xml',
    ]);
    expect(transport.searches.single, contains('ssdp:discover'));
    expect(
      transport.searches.single,
      contains('ST: urn:x:device:MediaServer:1\r\n'),
    );
  });

  test('a description may be read before the server is chosen', () async {
    final transport = FakeHome()
      ..replies = [
        reply('192.168.1.20', _reply('http://192.168.1.20:8200/desc.xml')),
      ]
      ..answers.add(homeAnswer('<root/>'));
    final gate = HomeGate(store: await _store(), transport: transport);
    final find = (await gate.search('x')).single;
    expect(utf8.decode((await gate.describe(find)).body), '<root/>');
    // Reading it chose nothing.
    await expectLater(
      gate.send(find.description, sends: 'a request'),
      _fails(OnlineProblem.blocked),
    );
  });

  test('errors and oversized answers fail, and all is listed', () async {
    final store = await _store();
    final transport = FakeHome()
      ..answers.addAll([
        homeAnswer('', status: 302),
        homeAnswer('far too long for this'),
        homeAnswer('ok'),
      ]);
    final gate = HomeGate(store: store, transport: transport)..choose(_server);
    await expectLater(
      gate.send(_server, sends: 'a folder listing request'),
      _fails(OnlineProblem.http),
    );
    await expectLater(
      gate.send(_server, sends: 'a folder listing request', maxBytes: 4),
      _fails(OnlineProblem.tooLarge),
    );
    await gate.send(_server, sends: 'a folder listing request');
    expect(store.activity.map((a) => a.ok), [true, false, false]);
    expect(store.activity.map((a) => a.host).toSet(), {'192.168.1.20'});
    expect(store.activity.first.sent, 'a folder listing request');
    expect(transport.sent.first.headers['user-agent'], startsWith('PORTA/'));
  });
}
