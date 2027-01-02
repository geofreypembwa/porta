import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/online/online_store.dart';
import 'package:porta/features/online/presentation/online_settings_screen.dart';
import 'package:porta/features/updates/app_updater.dart';
import 'package:porta/features/updates/update_installer.dart';

import 'support/fake_online.dart';

Widget _screen(OnlineServices online) => MaterialApp(
  home: OnlineScope(services: online, child: const OnlineSettingsScreen()),
);

Future<void> _tapCheck(WidgetTester tester) async {
  final button = find.byKey(const Key('online-check-now'));
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
}

/// Answers the update check from its script and serves the APK bytes.
class _Host extends FakeTransport implements DownloadTransport {
  _Host(this.body);

  final List<int> body;

  @override
  Future<TransportResponse> download(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
    required File to,
    void Function(int received)? onProgress,
  }) async {
    to.writeAsBytesSync(body);
    onProgress?.call(body.length);
    return const TransportResponse(200, {}, []);
  }
}

class _NoInstaller implements UpdateInstaller {
  var metered = false;
  @override
  Future<bool> onMeteredNetwork() async => metered;
  @override
  Future<String?> installedApk() async => null;
  @override
  Future<bool> canInstall() async => true;
  @override
  Future<void> openInstallSettings() async {}
  @override
  Future<void> install(String path) async {}
}

void main() {
  group('Online features screen', () {
    testWidgets('starts off, and the feature switches wait for the master', (
      tester,
    ) async {
      final transport = FakeTransport();
      final online = OnlineServices.inMemory(transport: transport);
      addTearDown(online.dispose);
      await tester.pumpWidget(_screen(online));
      expect(online.store.enabled, isFalse);
      expect(
        find.textContaining('Off. PORTA makes no network requests.'),
        findsOneWidget,
      );
      final updates = tester.widget<SwitchListTile>(
        find.byKey(const Key('online-updates')),
      );
      expect(updates.onChanged, isNull);
      // Under an off master nothing reads as on.
      for (final tile in tester.widgetList<SwitchListTile>(
        find.byType(SwitchListTile),
      )) {
        expect(tile.value, isFalse, reason: '${tile.key}');
      }
      // The check button cannot be used either.
      await _tapCheck(tester);
      await tester.pump();
      expect(transport.requests, isEmpty);
    });

    testWidgets('has a lyrics switch that names its host and what it sends', (
      tester,
    ) async {
      final online = OnlineServices.inMemory();
      addTearDown(online.dispose);
      await tester.pumpWidget(_screen(online));
      final tile = find.byKey(const Key('online-lyrics'));
      await tester.scrollUntilVisible(tile, 200);
      expect(find.textContaining('lrclib.net'), findsOneWidget);
      expect(
        find.textContaining('title, artist, album and length'),
        findsOneWidget,
      );
      expect(tester.widget<SwitchListTile>(tile).onChanged, isNull);
      await online.store.setEnabled(true);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(tile).onChanged, isNotNull);
      await tester.tap(tile);
      await tester.pump();
      expect(online.store.featureOn(OnlineFeature.lyrics), isTrue);
    });

    testWidgets('names the host and what is sent', (tester) async {
      final online = OnlineServices.inMemory();
      addTearDown(online.dispose);
      await tester.pumpWidget(_screen(online));
      expect(find.textContaining('from GitHub'), findsOneWidget);
      expect(
        find.textContaining('PORTA’s name and version number only'),
        findsOneWidget,
      );
    });

    testWidgets('turning it on and checking shows a newer version', (
      tester,
    ) async {
      final transport = FakeTransport([releaseAnswer('v9.0.0')]);
      final online = OnlineServices.inMemory(transport: transport);
      addTearDown(online.dispose);
      await tester.pumpWidget(_screen(online));
      await online.store.setFeature(OnlineFeature.updates, true);
      await tester.tap(find.byKey(const Key('online-master')));
      await tester.pump();
      expect(online.store.enabled, isTrue);
      // Nothing is downloaded where PORTA cannot install it.
      expect(find.byKey(const Key('online-auto')), findsOneWidget);
      expect(find.textContaining('Wi-Fi'), findsNothing);
      await _tapCheck(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('online-update-available')), findsOneWidget);
      expect(find.textContaining('PORTA 9.0.0 is available'), findsOneWidget);
      expect(transport.requests, hasLength(1));
      // The request is on the activity list.
      expect(online.store.activity, hasLength(1));
      await tester.scrollUntilVisible(
        find.textContaining('api.github.com'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('api.github.com'), findsWidgets);
    });

    testWidgets('a newer release offers the update on Android', (tester) async {
      final transport = FakeTransport([
        jsonAnswer({
          'tag_name': 'v9.0.0',
          'body': 'Fixes and a faster start.',
          'assets': [
            {
              'name': 'PORTA-9.0.0-arm64-v8a.apk',
              'size': 4096,
              'digest': 'sha256:${'a' * 64}',
              'browser_download_url':
                  'https://github.com/geofreypembwa/porta/releases/download/'
                  'v9.0.0/PORTA-9.0.0-arm64-v8a.apk',
            },
          ],
        }),
      ]);
      final store = OnlineStore();
      await store.setEnabled(true);
      await store.setFeature(OnlineFeature.updates, true);
      final gateway = NetworkGateway(store: store, transport: transport);
      final updater = AppUpdater(
        gateway: gateway,
        installer: _NoInstaller(),
        abi: 'arm64-v8a',
        folder: () async => Directory.systemTemp,
      );
      final online = OnlineServices(
        store: store,
        gateway: gateway,
        updater: updater,
      );
      addTearDown(online.dispose);
      await tester.pumpWidget(_screen(online));
      expect(
        find.descendant(
          of: find.byKey(const Key('online-auto')),
          matching: find.text('Downloads on Wi-Fi only.'),
        ),
        findsOneWidget,
      );
      await _tapCheck(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-tile')), findsOneWidget);
      expect(find.byKey(const Key('update-download')), findsOneWidget);
      expect(find.textContaining('PORTA 9.0.0 is available'), findsOneWidget);
      expect(find.byKey(const Key('online-update-available')), findsNothing);
      expect(transport.requests, hasLength(1));
    });

    testWidgets('a background download shows Install without checking again', (
      tester,
    ) async {
      final body = List<int>.filled(128, 3);
      final transport = _Host(body)
        ..add(
          jsonAnswer({
            'tag_name': 'v9.0.0',
            'assets': [
              {
                'name': 'PORTA-9.0.0-arm64-v8a.apk',
                'size': body.length,
                'digest': 'sha256:${sha256.convert(body)}',
                'browser_download_url':
                    'https://github.com/geofreypembwa/porta/releases/download/'
                    'v9.0.0/PORTA-9.0.0-arm64-v8a.apk',
              },
            ],
          }),
        );
      final folder = Directory.systemTemp.createTempSync('porta-screen');
      final store = OnlineStore();
      await store.setEnabled(true);
      await store.setFeature(OnlineFeature.updates, true);
      await store.setAutoCheck(true);
      final gateway = NetworkGateway(store: store, transport: transport);
      final updater = AppUpdater(
        gateway: gateway,
        installer: _NoInstaller(),
        abi: 'arm64-v8a',
        folder: () async => Directory('${folder.path}/updates'),
      );
      final online = OnlineServices(
        store: store,
        gateway: gateway,
        updater: updater,
      );
      addTearDown(() {
        online.dispose();
        folder.deleteSync(recursive: true);
      });
      await tester.runAsync(() => online.checkForUpdateIfDue());
      expect(updater.stage, UpdateStage.ready);
      await tester.pumpWidget(_screen(online));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('update-tile')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('update-tile')), findsOneWidget);
      expect(find.byKey(const Key('update-install')), findsOneWidget);
      expect(find.byKey(const Key('online-update-available')), findsNothing);
      expect(transport.requests, hasLength(1));
    });

    testWidgets('on mobile data the daily check offers Download instead', (
      tester,
    ) async {
      final transport = _Host(const [])
        ..add(
          jsonAnswer({
            'tag_name': 'v9.0.0',
            'assets': [
              {
                'name': 'PORTA-9.0.0-arm64-v8a.apk',
                'size': 4096,
                'digest': 'sha256:${'a' * 64}',
                'browser_download_url':
                    'https://github.com/geofreypembwa/porta/releases/download/'
                    'v9.0.0/PORTA-9.0.0-arm64-v8a.apk',
              },
            ],
          }),
        );
      final folder = Directory.systemTemp.createTempSync('porta-screen');
      final store = OnlineStore();
      await store.setEnabled(true);
      await store.setFeature(OnlineFeature.updates, true);
      await store.setAutoCheck(true);
      final gateway = NetworkGateway(store: store, transport: transport);
      final updater = AppUpdater(
        gateway: gateway,
        installer: _NoInstaller()..metered = true,
        abi: 'arm64-v8a',
        folder: () async => Directory('${folder.path}/updates'),
      );
      final online = OnlineServices(
        store: store,
        gateway: gateway,
        updater: updater,
      );
      addTearDown(() {
        online.dispose();
        folder.deleteSync(recursive: true);
      });
      await tester.runAsync(() => online.checkForUpdateIfDue());
      expect(updater.stage, UpdateStage.idle);
      // The check itself, and nothing after it.
      expect(transport.requests, hasLength(1));
      expect(online.store.activity, hasLength(1));
      await tester.pumpWidget(_screen(online));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('update-tile')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('update-download')), findsOneWidget);
      expect(find.text('This uses mobile data.'), findsOneWidget);
    });

    testWidgets('an offline check shows a calm message', (tester) async {
      final transport = FakeTransport([
        const OnlineFailure(OnlineProblem.offline),
      ]);
      final online = OnlineServices.inMemory(transport: transport);
      addTearDown(online.dispose);
      await online.store.setEnabled(true);
      await online.store.setFeature(OnlineFeature.updates, true);
      await tester.pumpWidget(_screen(online));
      await _tapCheck(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Couldn’t connect'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Clear empties the activity list', (tester) async {
      final transport = FakeTransport([releaseAnswer('v1.0.0')]);
      final online = OnlineServices.inMemory(transport: transport);
      addTearDown(online.dispose);
      await online.store.setEnabled(true);
      await online.store.setFeature(OnlineFeature.updates, true);
      await tester.pumpWidget(_screen(online));
      await _tapCheck(tester);
      await tester.pumpAndSettle();
      expect(online.store.activity, isNotEmpty);
      await tester.scrollUntilVisible(
        find.byKey(const Key('online-clear-activity')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const Key('online-clear-activity')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('online-clear-activity')));
      await tester.pumpAndSettle();
      expect(online.store.activity, isEmpty);
      expect(find.text('Nothing has been sent.'), findsOneWidget);
    });
  });

  group('first launch', () {
    testWidgets('the welcome screen offers online features, off by default', (
      tester,
    ) async {
      final library = LocalLibrary(onboarded: false);
      final online = OnlineServices.inMemory();
      addTearDown(library.dispose);
      addTearDown(online.dispose);
      await tester.pumpWidget(
        PortaApp(library: library, online: online, pickFile: () async => null),
      );
      final toggle = tester.widget<SwitchListTile>(
        find.byKey(const Key('welcome-online')),
      );
      expect(toggle.value, isFalse);
      await tester.ensureVisible(find.text('Get started'));
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(online.store.asked, isTrue);
      expect(online.store.enabled, isFalse);
    });

    testWidgets('choosing it on the welcome screen turns it on', (
      tester,
    ) async {
      final library = LocalLibrary(onboarded: false);
      final online = OnlineServices.inMemory();
      addTearDown(library.dispose);
      addTearDown(online.dispose);
      await tester.pumpWidget(
        PortaApp(library: library, online: online, pickFile: () async => null),
      );
      await tester.tap(find.byKey(const Key('welcome-online')));
      await tester.pump();
      await tester.ensureVisible(find.text('Get started'));
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(online.store.asked, isTrue);
      expect(online.store.enabled, isTrue);
    });

    testWidgets('a start with online features off never makes a request', (
      tester,
    ) async {
      final transport = FakeTransport();
      final library = LocalLibrary();
      final online = OnlineServices.inMemory(transport: transport);
      addTearDown(library.dispose);
      addTearDown(online.dispose);
      await tester.pumpWidget(
        PortaApp(library: library, online: online, pickFile: () async => null),
      );
      await tester.pumpAndSettle();
      expect(transport.requests, isEmpty);
    });

    testWidgets('a start with online features on runs the daily check once', (
      tester,
    ) async {
      final transport = FakeTransport([releaseAnswer('v1.0.0')]);
      final library = LocalLibrary();
      final online = OnlineServices.inMemory(transport: transport);
      addTearDown(library.dispose);
      addTearDown(online.dispose);
      await online.store.setEnabled(true);
      await online.store.setFeature(OnlineFeature.updates, true);
      await online.store.setAutoCheck(true);
      await tester.pumpWidget(
        PortaApp(library: library, online: online, pickFile: () async => null),
      );
      await tester.pumpAndSettle();
      expect(transport.requests, hasLength(1));
      expect(online.store.lastCheck, isNotNull);
    });
  });
}
