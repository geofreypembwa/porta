import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_store.dart';
import 'package:porta/features/online/update_checker.dart';

import 'support/fake_online.dart';

void main() {
  const repo = 'geofreypembwa/porta';
  late OnlineStore store;
  late FakeTransport transport;
  var now = DateTime(2026, 12, 21, 12);

  UpdateChecker checker({String current = '1.0.0'}) {
    final gateway = NetworkGateway(
      store: store,
      transport: transport,
      clock: () => now,
    );
    return UpdateChecker(
      gateway: gateway,
      store: store,
      currentVersion: current,
      repository: repo,
      clock: () => now,
    );
  }

  setUp(() async {
    store = OnlineStore();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.updates, true);
    await store.setAutoCheck(true);
    transport = FakeTransport();
    now = DateTime(2026, 12, 21, 12);
  });

  group('ReleaseVersion', () {
    test('reads tags with or without a v', () {
      expect('${ReleaseVersion.tryParse('v1.2.3')}', '1.2.3');
      expect('${ReleaseVersion.tryParse('1.2.3')}', '1.2.3');
      expect('${ReleaseVersion.tryParse('v2.0.0-rc1')}', '2.0.0-rc1');
      expect('${ReleaseVersion.tryParse('v2.0.0+5')}', '2.0.0');
    });

    test('rejects anything else', () {
      for (final bad in [
        '',
        'latest',
        '1.2',
        '1.2.3.4',
        'v1.x.3',
        '1.2.3 ',
        '9' * 20,
      ]) {
        final parsed = ReleaseVersion.tryParse(bad);
        if (bad == '1.2.3 ') {
          expect(parsed, isNotNull, reason: 'trimmed');
        } else {
          expect(parsed, isNull, reason: bad);
        }
      }
    });

    test('compares numbers, not text', () {
      int cmp(String a, String b) =>
          ReleaseVersion.tryParse(a)!.compareTo(ReleaseVersion.tryParse(b)!);
      expect(cmp('1.10.0', '1.9.0'), greaterThan(0));
      expect(cmp('1.0.1', '1.0.0'), greaterThan(0));
      expect(cmp('2.0.0', '1.99.99'), greaterThan(0));
      expect(cmp('1.0.0', '1.0.0'), 0);
      expect(cmp('1.0.0-rc1', '1.0.0'), lessThan(0));
    });
  });

  test('a newer release is reported with its page', () async {
    transport.add(releaseAnswer('v1.1.0', body: 'Faster start.\n\nMore.'));
    final info = await checker().check();
    expect(info.isNewer, isTrue);
    expect('${info.latest}', '1.1.0');
    expect(info.pageUrl.toString(), endsWith('/releases/tag/v1.1.0'));
    expect(info.notes, startsWith('Faster start.'));
    expect(
      transport.requests.single.toString(),
      'https://api.github.com/repos/$repo/releases/latest',
    );
  });

  test('the same or an older release is not an update', () async {
    transport
      ..add(releaseAnswer('v1.0.0'))
      ..add(releaseAnswer('v0.9.0'));
    expect((await checker().check()).isNewer, isFalse);
    expect((await checker().check()).isNewer, isFalse);
  });

  test('a pre-release of the running number is not an update', () async {
    transport.add(releaseAnswer('v1.0.0-rc1'));
    expect((await checker().check()).isNewer, isFalse);
  });

  test('no published release is a calm answer, not an error', () async {
    transport.add(jsonAnswer({'message': 'Not Found'}, status: 404));
    final info = await checker().check();
    expect(info.latest, isNull);
    expect(info.isNewer, isFalse);
    expect(store.lastCheck, now);
  });

  test('the result is remembered for the Settings screen', () async {
    transport.add(releaseAnswer('v1.3.0'));
    await checker().check();
    expect(store.latestVersion, '1.3.0');
    expect(store.lastCheck, now);
    expect(store.latestUrl?.host, 'github.com');
  });

  test(
    'a link that is not this repository on github.com is replaced',
    () async {
      for (final bad in [
        'https://evil.example/geofreypembwa/porta/releases/tag/v9.0.0',
        'http://github.com/geofreypembwa/porta/releases/tag/v9.0.0',
        'https://github.com/other/repo/releases/tag/v9.0.0',
        'https://github.com.evil.example/geofreypembwa/porta/releases',
        'https://u:p@github.com/geofreypembwa/porta/releases/tag/v9.0.0',
        'javascript:alert(1)',
      ]) {
        transport.add(releaseAnswer('v9.0.0', url: bad));
        final info = await checker().check();
        expect(
          info.pageUrl.toString(),
          'https://github.com/$repo/releases/latest',
          reason: bad,
        );
      }
    },
  );

  test('notes are capped', () async {
    transport.add(releaseAnswer('v1.1.0', body: 'a' * 5000));
    expect((await checker().check()).notes!.length, 2000);
  });

  test('unreadable answers are bad data', () async {
    for (final answer in [
      TransportResponse(200, const {}, 'not json'.codeUnits),
      jsonAnswer(['a list']),
      jsonAnswer({'tag_name': 7}),
      jsonAnswer({'tag_name': 'nightly'}),
      jsonAnswer({}),
    ]) {
      transport.add(answer);
      try {
        await checker().check();
        fail('expected bad data');
      } on OnlineFailure catch (f) {
        expect(f.problem, OnlineProblem.badData);
      }
    }
  });

  test('an unreadable running version is bad data and sends nothing', () async {
    try {
      await checker(current: 'dev').check();
      fail('expected bad data');
    } on OnlineFailure catch (f) {
      expect(f.problem, OnlineProblem.badData);
    }
    expect(transport.requests, isEmpty);
  });

  group('the daily automatic check', () {
    test('is never due while online features are off', () async {
      await store.setEnabled(false);
      expect(checker().due, isFalse);
    });

    test('is due when never run, and not again for a day', () async {
      final c = checker();
      expect(c.due, isTrue);
      transport.add(releaseAnswer('v1.0.0'));
      await c.check();
      expect(c.due, isFalse);
      now = now.add(const Duration(hours: 23));
      expect(c.due, isFalse);
      now = now.add(const Duration(hours: 2));
      expect(c.due, isTrue);
    });

    test('respects its own switch', () async {
      await store.setAutoCheck(false);
      expect(checker().due, isFalse);
    });
  });
}
