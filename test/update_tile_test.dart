import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_store.dart';
import 'package:porta/features/online/update_checker.dart';
import 'package:porta/features/updates/app_updater.dart';
import 'package:porta/features/updates/presentation/update_tile.dart';
import 'package:porta/features/updates/release_asset.dart';
import 'package:porta/features/updates/update_installer.dart';

import 'support/fake_online.dart';

const _apkName = 'PORTA-9.0.0-arm64-v8a.apk';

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

class _Installer implements UpdateInstaller {
  var metered = false;
  @override
  Future<bool> onMeteredNetwork() async => metered;
  var allowed = false;
  final installed = <String>[];
  var settingsOpened = 0;

  @override
  Future<String?> installedApk() async => null;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => settingsOpened++;
  @override
  Future<void> install(String path) async => installed.add(path);
}

void _background(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void _foreground(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  late Directory folder;
  late _Host host;
  late _Installer installer;
  late AppUpdater updater;
  late UpdatePlan plan;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('porta-update-tile');
    final body = List<int>.filled(128, 7);
    host = _Host(body);
    installer = _Installer();
    final store = OnlineStore();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.updates, true);
    final gateway = NetworkGateway(store: store, transport: host);
    updater = AppUpdater(
      gateway: gateway,
      installer: installer,
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/updates'),
      retryDelay: Duration.zero,
    );
    final asset = ReleaseAsset(
      name: _apkName,
      size: body.length,
      sha256: '${sha256.convert(body)}',
      url: Uri.parse(
        'https://github.com/geofreypembwa/porta/releases/download/'
        'v9.0.0/$_apkName',
      ),
    );
    plan = UpdatePlan(version: const ReleaseVersion(9, 0, 0), whole: asset);
    await updater.download(plan);
    expect(updater.stage, UpdateStage.ready);
  });

  tearDown(() {
    updater.dispose();
    folder.deleteSync(recursive: true);
  });

  Widget screen() => MaterialApp(
    home: Scaffold(
      body: UpdateTile(updater: updater, plan: plan, current: '0.0.2'),
    ),
  );

  testWidgets('returning from Android settings continues the install', (
    tester,
  ) async {
    await tester.pumpWidget(screen());
    await tester.tap(find.byKey(const Key('update-install')));
    await tester.pumpAndSettle();
    expect(find.text('Allow PORTA to install updates'), findsOneWidget);
    await tester.tap(find.text('Open Android settings'));
    await tester.pumpAndSettle();
    expect(installer.settingsOpened, 1);
    expect(installer.installed, isEmpty);

    installer.allowed = true;
    _background(tester);
    _foreground(tester);
    await tester.pumpAndSettle();
    expect(installer.installed, ['${folder.path}/updates/$_apkName']);
  });

  testWidgets('returning without allowing installs does nothing', (
    tester,
  ) async {
    await tester.pumpWidget(screen());
    await tester.tap(find.byKey(const Key('update-install')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Android settings'));
    await tester.pumpAndSettle();
    _background(tester);
    _foreground(tester);
    await tester.pumpAndSettle();
    expect(installer.installed, isEmpty);
    expect(find.byKey(const Key('update-install')), findsOneWidget);
  });

  testWidgets('a resume without opening settings installs nothing', (
    tester,
  ) async {
    await tester.pumpWidget(screen());
    installer.allowed = true;
    _background(tester);
    _foreground(tester);
    await tester.pumpAndSettle();
    expect(installer.installed, isEmpty);
  });

  testWidgets('Download says when it would use mobile data', (tester) async {
    Widget tile(AppUpdater updater) => MaterialApp(
      home: Scaffold(
        body: UpdateTile(updater: updater, plan: plan, current: '0.0.2'),
      ),
    );
    // Not yet downloaded, so the button is Download.
    AppUpdater fresh() => AppUpdater(
      gateway: updater.gateway,
      installer: installer,
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/none'),
    );
    final onWifi = fresh();
    addTearDown(onWifi.dispose);
    await tester.pumpWidget(tile(onWifi));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-download')), findsOneWidget);
    expect(find.text('This uses mobile data.'), findsNothing);

    installer.metered = true;
    _background(tester);
    _foreground(tester);
    await tester.pumpAndSettle();
    expect(find.text('This uses mobile data.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('update-download')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('Android not opening the settings says so', (tester) async {
    final store = OnlineStore();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.updates, true);
    final other = AppUpdater(
      gateway: NetworkGateway(store: store, transport: host),
      installer: _FailingSettings(),
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/updates2'),
      retryDelay: Duration.zero,
    );
    addTearDown(other.dispose);
    await tester.runAsync(() => other.download(plan));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateTile(updater: other, plan: plan, current: '0.0.2'),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('update-install')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Android settings'));
    await tester.pumpAndSettle();
    expect(find.text('Android could not open the installer.'), findsOneWidget);
  });
}

class _FailingSettings extends _Installer {
  @override
  Future<void> openInstallSettings() =>
      Future.error(PlatformException(code: 'unavailable'));
}
