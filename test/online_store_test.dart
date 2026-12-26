import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_store.dart';

void main() {
  late Directory dir;
  late File file;
  OnlineStore open() =>
      OnlineStore(file: JsonFile(() async => file, maxBytes: 256 << 10));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('porta_online_');
    file = File('${dir.path}/online.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a fresh store is off, unasked and allows nothing', () {
    final store = OnlineStore();
    expect(store.enabled, isFalse);
    expect(store.asked, isFalse);
    for (final feature in OnlineFeature.values) {
      expect(store.allows(feature), isFalse);
    }
  });

  test(
    'answering the first-launch question is remembered either way',
    () async {
      final store = open();
      await store.answer(enabled: false);
      final again = open();
      await again.load();
      expect(again.asked, isTrue);
      expect(again.enabled, isFalse);
    },
  );

  test('settings and the last check survive a restart', () async {
    final store = open();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.updates, false);
    await store.setAutoCheck(false);
    await store.recordUpdateCheck(
      at: DateTime(2026, 12, 21, 9, 30),
      latestVersion: '1.2.0',
      latestUrl: Uri.parse('https://github.com/o/p/releases/tag/v1.2.0'),
    );
    final again = open();
    await again.load();
    expect(again.enabled, isTrue);
    expect(again.featureOn(OnlineFeature.updates), isFalse);
    expect(again.allows(OnlineFeature.updates), isFalse);
    expect(again.autoCheck, isFalse);
    expect(again.lastCheck, DateTime(2026, 12, 21, 9, 30));
    expect(again.latestVersion, '1.2.0');
    expect(again.latestUrl?.host, 'github.com');
  });

  test('the master switch alone turns nothing on', () async {
    final store = open();
    await store.setEnabled(true);
    final again = open();
    await again.load();
    for (final store in [store, again]) {
      expect(store.autoCheck, isFalse);
      for (final feature in OnlineFeature.values) {
        expect(store.allows(feature), isFalse, reason: feature.name);
      }
    }
  });

  test('what was running before an update stays running', () async {
    Future<OnlineStore> saved(Map<String, Object?> data) async {
      file.writeAsStringSync(jsonEncode(data));
      final store = open();
      await store.load();
      return store;
    }

    // As 0.0.1 wrote it for someone who switched Online on and touched nothing.
    final on = await saved({
      'asked': true,
      'enabled': true,
      'autoCheck': true,
      'features': <String, Object?>{},
    });
    expect(on.allows(OnlineFeature.updates), isTrue);
    expect(on.allows(OnlineFeature.lyrics), isTrue);
    expect(on.allows(OnlineFeature.filmDetails), isFalse);
    expect(on.autoCheck, isTrue);

    // Their own choice to leave something off is kept.
    final chosen = await saved({
      'enabled': true,
      'autoCheck': false,
      'features': {'lyrics': false},
    });
    expect(chosen.featureOn(OnlineFeature.lyrics), isFalse);
    expect(chosen.featureOn(OnlineFeature.updates), isTrue);
    expect(chosen.autoCheck, isFalse);

    // Online was off: nothing ran, so nothing starts when it is switched on.
    final off = await saved({'enabled': false, 'autoCheck': true});
    await off.setEnabled(true);
    expect(off.autoCheck, isFalse);
    expect(off.allows(OnlineFeature.updates), isFalse);

    // And it is remembered that way.
    final again = open();
    await again.load();
    expect(again.allows(OnlineFeature.updates), isFalse);
  });

  test('damaged data leaves everything off', () async {
    file.writeAsStringSync('{ not json');
    final store = open();
    await store.load();
    expect(store.enabled, isFalse);
    expect(store.storageFailed, isTrue);
  });

  test('hostile stored values are ignored or clamped', () async {
    file.writeAsStringSync(
      jsonEncode({
        'enabled': 'yes',
        'autoCheck': 'no',
        'features': {'updates': 'nope', 'unknown': true},
        'lastCheck': 'today',
        'latestVersion': 'x' * 500,
        'latestUrl': 'y' * 500,
        'activity': [
          'junk',
          {'at': 1, 'feature': 'nonsense', 'host': 'h', 'sent': 's'},
          {'at': 1, 'feature': 'updates', 'host': 'h' * 500, 'sent': 's'},
          for (var i = 0; i < 500; i++)
            {
              'at': i,
              'feature': 'updates',
              'host': 'h',
              'sent': 's',
              'ok': true,
            },
        ],
      }),
    );
    final store = open();
    await store.load();
    expect(store.enabled, isFalse);
    expect(store.autoCheck, isFalse);
    expect(store.featureOn(OnlineFeature.updates), isFalse);
    expect(store.lastCheck, isNull);
    expect(store.latestVersion, isNull);
    expect(store.latestUrl, isNull);
    expect(store.activity.length, lessThanOrEqualTo(OnlineStore.maxActivity));
    expect(store.activity.every((e) => e.host.length <= 100), isTrue);
  });

  test('clearing the activity list empties it on disk too', () async {
    final store = open();
    await store.setEnabled(true);
    await store.addActivity(
      OnlineActivity(
        at: DateTime(2026),
        feature: OnlineFeature.updates,
        host: 'api.github.com',
        sent: 'x',
        ok: true,
      ),
    );
    await store.clearActivity();
    final again = open();
    await again.load();
    expect(again.activity, isEmpty);
  });

  test('every feature that is reserved has hosts decided or none at all', () {
    for (final feature in OnlineFeature.values) {
      expect(feature.allowsHost('example.com'), isFalse, reason: feature.name);
    }
    expect(OnlineFeature.covers.allowsHost('ia800.us.archive.org'), isTrue);
    expect(
      OnlineFeature.covers.allowsHost('archive.org.evil.example'),
      isFalse,
    );
    expect(OnlineFeature.updates.allowsHost('API.GitHub.com'), isTrue);
  });
}
