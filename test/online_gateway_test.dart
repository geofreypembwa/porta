import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_store.dart';

import 'support/fake_online.dart';

void main() {
  late OnlineStore store;
  late FakeTransport transport;
  late NetworkGateway gateway;
  final updates = Uri.https('api.github.com', '/repos/o/p/releases/latest');

  setUp(() async {
    store = OnlineStore();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.updates, true);
    transport = FakeTransport();
    gateway = NetworkGateway(store: store, transport: transport);
  });

  Future<OnlineFailure> failure(Future<Object?> call) async {
    try {
      await call;
    } on OnlineFailure catch (f) {
      return f;
    }
    fail('expected an OnlineFailure');
  }

  test('nothing is sent while online features are off', () async {
    await store.setEnabled(false);
    final f = await failure(gateway.get(OnlineFeature.updates, updates));
    expect(f.problem, OnlineProblem.disabled);
    expect(transport.requests, isEmpty);
    expect(store.activity, isEmpty);
  });

  test(
    'a feature switched off sends nothing even when the master is on',
    () async {
      await store.setFeature(OnlineFeature.updates, false);
      final f = await failure(gateway.get(OnlineFeature.updates, updates));
      expect(f.problem, OnlineProblem.disabled);
      expect(transport.requests, isEmpty);
    },
  );

  test(
    'a successful request is answered and written to the activity list',
    () async {
      transport.add(jsonAnswer({'ok': true}));
      final answer = await gateway.get(
        OnlineFeature.updates,
        updates,
        sends: 'the version number',
      );
      expect(answer.status, 200);
      expect(answer.text, contains('ok'));
      expect(store.activity, hasLength(1));
      final entry = store.activity.single;
      expect(entry.host, 'api.github.com');
      expect(entry.sent, 'the version number');
      expect(entry.ok, isTrue);
    },
  );

  test('it sends only a plain PORTA user agent and no cookies', () async {
    transport.add(jsonAnswer({}));
    await gateway.get(OnlineFeature.updates, updates);
    final headers = transport.sentHeaders.single;
    expect(headers['user-agent'], startsWith('PORTA/'));
    expect(headers.keys, isNot(contains('cookie')));
    expect(headers.keys, isNot(contains('authorization')));
  });

  for (final (name, uri) in <(String, Uri)>[
    ('plain http', Uri.parse('http://api.github.com/x')),
    ('another host', Uri.https('example.com', '/x')),
    ('a look-alike host', Uri.https('api.github.com.evil.example', '/x')),
    ('a non-standard port', Uri.parse('https://api.github.com:8443/x')),
    ('user info in the address', Uri.parse('https://u:p@api.github.com/x')),
    ('an address with no host', Uri.parse('https:///x')),
  ]) {
    test('refuses $name without sending anything', () async {
      final f = await failure(gateway.get(OnlineFeature.updates, uri));
      expect(f.problem, OnlineProblem.blocked);
      expect(transport.requests, isEmpty);
    });
  }

  test('a host of another feature is not allowed for this one', () async {
    final f = await failure(
      gateway.get(OnlineFeature.updates, Uri.https('lrclib.net', '/api')),
    );
    expect(f.problem, OnlineProblem.blocked);
    expect(transport.requests, isEmpty);
  });

  test('a redirect inside the allowed hosts is followed', () async {
    transport
      ..add(redirectTo('https://api.github.com/second'))
      ..add(jsonAnswer({'ok': true}));
    final answer = await gateway.get(OnlineFeature.updates, updates);
    expect(answer.status, 200);
    expect(transport.requests.last.path, '/second');
  });

  test(
    'a redirect to another host is refused before it is requested',
    () async {
      transport.add(redirectTo('https://evil.example/steal'));
      final f = await failure(gateway.get(OnlineFeature.updates, updates));
      expect(f.problem, OnlineProblem.blocked);
      expect(transport.requests, hasLength(1));
      expect(store.activity.single.ok, isFalse);
    },
  );

  test('a redirect down to plain http is refused', () async {
    transport.add(redirectTo('http://api.github.com/plain'));
    final f = await failure(gateway.get(OnlineFeature.updates, updates));
    expect(f.problem, OnlineProblem.blocked);
    expect(transport.requests, hasLength(1));
  });

  test('a redirect loop stops after three hops', () async {
    for (var i = 0; i < 6; i++) {
      transport.add(redirectTo('https://api.github.com/loop$i'));
    }
    final f = await failure(gateway.get(OnlineFeature.updates, updates));
    expect(f.problem, OnlineProblem.blocked);
    expect(transport.requests.length, NetworkGateway.maxRedirects + 1);
  });

  test('an error status becomes a failure carrying the status', () async {
    transport.add(jsonAnswer({}, status: 503));
    final f = await failure(gateway.get(OnlineFeature.updates, updates));
    expect(f.problem, OnlineProblem.http);
    expect(f.status, 503);
  });

  test('an answer over the limit is dropped', () async {
    transport.add(TransportResponse(200, const {}, List.filled(1000, 65)));
    final f = await failure(
      gateway.get(OnlineFeature.updates, updates, maxBytes: 100),
    );
    expect(f.problem, OnlineProblem.tooLarge);
  });

  test('transport failures pass through and are recorded', () async {
    transport.add(const OnlineFailure(OnlineProblem.offline));
    final f = await failure(gateway.get(OnlineFeature.updates, updates));
    expect(f.problem, OnlineProblem.offline);
    expect(store.activity.single.ok, isFalse);
    expect(store.activity.single.problem, contains('connect'));
  });

  test('the activity list keeps only the newest entries', () async {
    for (var i = 0; i < OnlineStore.maxActivity + 5; i++) {
      transport.add(jsonAnswer({}));
      await gateway.get(OnlineFeature.updates, updates);
    }
    expect(store.activity, hasLength(OnlineStore.maxActivity));
  });

  test('the activity entry never holds the address path or query', () async {
    transport.add(jsonAnswer({}));
    await gateway.get(
      OnlineFeature.updates,
      Uri.https('api.github.com', '/repos/o/p', {'q': 'secret title'}),
    );
    final entry = store.activity.single;
    expect('${entry.toJson()}', isNot(contains('secret title')));
    expect('${entry.toJson()}', isNot(contains('/repos')));
  });
}
