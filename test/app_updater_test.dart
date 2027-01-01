import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/app/app_info.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/online/online_store.dart';
import 'package:porta/features/online/update_checker.dart';
import 'package:porta/features/updates/app_updater.dart';
import 'package:porta/features/updates/release_asset.dart';
import 'package:porta/features/updates/update_installer.dart';

import '../tool/update_patch_builder.dart';
import 'support/fake_online.dart';

const _repo = 'geofreypembwa/porta';
const _base = 'https://github.com/$_repo/releases/download/v0.0.3';
const _storage = 'https://release-assets.githubusercontent.com/file';

/// A fake release host: the check is answered from the script, downloads from
/// [files] by address, after one redirect as GitHub does.
class _Host extends FakeTransport implements DownloadTransport {
  final files = <String, List<int>>{};
  final downloads = <Uri>[];
  final failures = <OnlineFailure>[];

  /// Called as each request starts, to change the network under it.
  void Function()? onDownload;

  @override
  Future<TransportResponse> download(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
    required File to,
    void Function(int received)? onProgress,
  }) async {
    downloads.add(uri);
    onDownload?.call();
    if (failures.isNotEmpty) throw failures.removeAt(0);
    if (uri.host == 'github.com') {
      return redirectTo('$_storage/${uri.pathSegments.last}');
    }
    final body = files[uri.pathSegments.last];
    if (body == null) return const TransportResponse(404, {}, []);
    if (body.length > maxBytes) {
      throw const OnlineFailure(OnlineProblem.tooLarge);
    }
    to.writeAsBytesSync(body);
    onProgress?.call(body.length);
    return const TransportResponse(200, {}, []);
  }
}

class _Installer implements UpdateInstaller {
  var metered = false;
  @override
  Future<bool> onMeteredNetwork() async => metered;
  String? apk;
  var allowed = true;
  final installed = <String>[];
  var settingsOpened = 0;

  @override
  Future<String?> installedApk() async => apk;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => settingsOpened++;
  @override
  Future<void> install(String path) async => installed.add(path);
}

Uint8List _random(int length, int seed) {
  final random = Random(seed);
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

void main() {
  late Directory folder;
  late _Host host;
  late _Installer installer;
  late OnlineStore store;
  late NetworkGateway gateway;
  late AppUpdater updater;

  final old = _random(20000, 1);
  final next = Uint8List.fromList([...old, ..._random(300, 2)]);
  final patch = buildPatch(old, next);
  const apkName = 'PORTA-0.0.3-arm64-v8a.apk';
  const patchName = 'PORTA-0.0.3-arm64-v8a-from-0.0.2.patch';

  Map<String, Object?> asset(
    String name,
    List<int> bytes, {
    String? url,
    String? digest,
  }) => {
    'name': name,
    'size': bytes.length,
    'digest': digest ?? 'sha256:${sha256.convert(bytes)}',
    'browser_download_url': url ?? '$_base/$name',
  };

  Future<UpdateInfo> info([List<Object?>? assets]) {
    host.add(
      jsonAnswer({
        'tag_name': 'v0.0.3',
        'assets': assets ?? [asset(apkName, next), asset(patchName, patch)],
      }),
    );
    return UpdateChecker(
      gateway: gateway,
      store: store,
      currentVersion: '0.0.2',
      repository: _repo,
    ).check();
  }

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('porta-update');
    File('${folder.path}/installed.apk').writeAsBytesSync(old);
    host = _Host()
      ..files[apkName] = next
      ..files[patchName] = patch;
    installer = _Installer()..apk = '${folder.path}/installed.apk';
    store = OnlineStore();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.updates, true);
    gateway = NetworkGateway(store: store, transport: host);
    updater = AppUpdater(
      gateway: gateway,
      installer: installer,
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/updates'),
      retryDelay: Duration.zero,
    );
  });
  tearDown(() {
    updater.dispose();
    folder.deleteSync(recursive: true);
  });

  File downloaded(String name) => File('${folder.path}/updates/$name');

  test('only the patch is downloaded, and it rebuilds the new APK', () async {
    final plan = updater.planFor(await info())!;
    expect(plan.downloadSize, patch.length);
    await updater.download(plan);
    expect(updater.stage, UpdateStage.ready);
    expect(downloaded(apkName).readAsBytesSync(), next);
    expect(downloaded(patchName).existsSync(), isFalse);
    expect(host.downloads.map((u) => u.pathSegments.last), [
      patchName,
      patchName,
    ]);
    expect(await updater.install(), isTrue);
    expect(installer.installed, [downloaded(apkName).path]);
  });

  test('a release without a patch for this version sends the whole', () async {
    final plan = updater.planFor(
      await info([
        asset(apkName, next),
        asset('PORTA-0.0.3-arm64-v8a-from-0.0.1.patch', patch),
        asset('PORTA-0.0.3-x86_64-from-0.0.2.patch', patch),
      ]),
    )!;
    expect(plan.patch, isNull);
    await updater.download(plan);
    expect(updater.stage, UpdateStage.ready);
    expect(downloaded(apkName).readAsBytesSync(), next);
  });

  test('a changed installed APK offers the whole app instead', () async {
    File(installer.apk!).writeAsBytesSync(_random(20000, 7));
    final plan = updater.planFor(await info())!;
    await updater.download(plan);
    expect(updater.stage, UpdateStage.failed);
    expect(updater.offerWhole, isTrue);
    expect(downloaded(apkName).existsSync(), isFalse);
    expect(await updater.install(), isTrue);
    expect(installer.installed, isEmpty, reason: 'nothing to install');

    await updater.download(plan, whole: true);
    expect(updater.stage, UpdateStage.ready);
    expect(downloaded(apkName).readAsBytesSync(), next);
  });

  test('a download that does not match its digest is not installed', () async {
    final wrong = 'sha256:${'0' * 64}';
    for (final assets in [
      [asset(apkName, next, digest: wrong)],
      [asset(apkName, next), asset(patchName, patch, digest: wrong)],
    ]) {
      await updater.download(updater.planFor(await info(assets))!);
      expect(updater.stage, UpdateStage.failed);
      expect(downloaded(apkName).existsSync(), isFalse);
      await updater.install();
      expect(installer.installed, isEmpty);
    }
  });

  test('a dropped or slow download is tried once more', () async {
    for (final problem in [OnlineProblem.offline, OnlineProblem.timeout]) {
      host.failures.add(OnlineFailure(problem));
      host.downloads.clear();
      // Nothing kept from the round before, which would not be fetched again.
      final kept = Directory('${folder.path}/updates');
      if (kept.existsSync()) kept.deleteSync(recursive: true);
      await updater.download(updater.planFor(await info())!);
      expect(updater.stage, UpdateStage.ready, reason: '$problem');
      expect(host.downloads, hasLength(3), reason: '$problem');
      expect(downloaded(apkName).readAsBytesSync(), next);
    }
  });

  test('a server error is not retried', () async {
    host.failures.add(const OnlineFailure(OnlineProblem.http, status: 500));
    await updater.download(updater.planFor(await info())!);
    expect(updater.stage, UpdateStage.failed);
    expect(host.downloads, hasLength(1));
    expect(updater.problem, contains('500'));
  });

  test('the daily check downloads an update in the background', () async {
    // Far ahead of this build, so a release version bump cannot hide it.
    const latest = '9.9.9';
    const newer = 'PORTA-$latest-arm64-v8a.apk';
    final newerPatch = 'PORTA-$latest-arm64-v8a-from-$portaVersion.patch';
    host.files[newer] = next;
    host.files[newerPatch] = patch;
    String url(String name) =>
        'https://github.com/$_repo/releases/download/v$latest/$name';
    await store.setAutoCheck(true);
    host.add(
      jsonAnswer({
        'tag_name': 'v$latest',
        'assets': [
          asset(newer, next, url: url(newer)),
          asset(newerPatch, patch, url: url(newerPatch)),
        ],
      }),
    );
    final online = OnlineServices(
      store: store,
      gateway: gateway,
      updater: updater,
    );
    await online.checkForUpdateIfDue();
    expect(updater.stage, UpdateStage.ready);
    expect(downloaded(newer).readAsBytesSync(), next);
    expect(installer.installed, isEmpty, reason: 'still waits for Install');
  });

  test('the daily check downloads nothing when its switch is off', () async {
    host.add(
      jsonAnswer({
        'tag_name': 'v0.0.3',
        'assets': [asset(apkName, next), asset(patchName, patch)],
      }),
    );
    final online = OnlineServices(
      store: store,
      gateway: gateway,
      updater: updater,
    );
    await online.checkForUpdateIfDue();
    expect(updater.stage, UpdateStage.idle);
    expect(host.requests, isEmpty);
    expect(host.downloads, isEmpty);
  });

  test('nothing is downloaded once updates are switched off', () async {
    final plan = updater.planFor(await info())!;
    await store.setFeature(OnlineFeature.updates, false);
    await updater.download(plan);
    expect(updater.stage, UpdateStage.failed);
    expect(host.downloads, isEmpty);
  });

  test('a redirect to another host is not followed', () async {
    final plan = updater.planFor(await info())!;
    host.files.clear();
    final elsewhere = _Elsewhere();
    final careful = AppUpdater(
      gateway: NetworkGateway(store: store, transport: elsewhere),
      installer: installer,
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/updates'),
    );
    addTearDown(careful.dispose);
    await careful.download(plan);
    expect(careful.stage, UpdateStage.failed);
    expect(elsewhere.asked.map((u) => u.host), ['github.com']);
  });

  test('a phone that may not install yet is told so', () async {
    await updater.download(updater.planFor(await info())!);
    installer.allowed = false;
    expect(await updater.install(), isFalse);
    expect(installer.installed, isEmpty);
  });

  test('an update not yet installed is kept and not fetched again', () async {
    final plan = updater.planFor(await info())!;
    await updater.download(plan);
    final fetched = host.downloads.length;

    // The next start of the app.
    final later = AppUpdater(
      gateway: gateway,
      installer: installer,
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/updates'),
    );
    addTearDown(later.dispose);
    await later.cleanUp(installed: ReleaseVersion.tryParse('0.0.2'));
    await later.download(plan);
    expect(later.stage, UpdateStage.ready);
    expect(host.downloads, hasLength(fetched));
    expect(await later.install(), isTrue);
    expect(installer.installed, [downloaded(apkName).path]);
  });

  test('clean-up removes an installed update and half a download', () async {
    Directory('${folder.path}/updates').createSync();
    downloaded(apkName).writeAsBytesSync(next);
    downloaded(patchName).writeAsBytesSync(patch);
    await updater.cleanUp(installed: ReleaseVersion.tryParse('0.0.3'));
    expect(downloaded(apkName).existsSync(), isFalse);
    expect(downloaded(patchName).existsSync(), isFalse);
  });

  test('a kept file that is not the release is downloaded again', () async {
    Directory('${folder.path}/updates').createSync();
    downloaded(apkName).writeAsBytesSync(List.filled(next.length, 0));
    await updater.download(updater.planFor(await info())!);
    expect(updater.stage, UpdateStage.ready);
    expect(host.downloads, isNotEmpty);
    expect(downloaded(apkName).readAsBytesSync(), next);
  });

  test('a download Android cleared can be fetched again', () async {
    final plan = updater.planFor(await info())!;
    await updater.download(plan);
    downloaded(apkName).deleteSync();
    expect(await updater.install(), isTrue);
    expect(installer.installed, isEmpty);
    expect(updater.stage, UpdateStage.failed);
    expect(updater.problem, contains('Download it again'));
    await updater.download(plan);
    expect(updater.stage, UpdateStage.ready);
  });

  test(
    'the daily check downloads nothing on mobile data and offers it',
    () async {
      installer.metered = true;
      final plan = updater.planFor(await info())!;
      await updater.download(plan, byItself: true);
      expect(updater.stage, UpdateStage.idle);
      expect(updater.plan, same(plan));
      expect(host.downloads, isEmpty);

      // A tap is the person's own choice.
      await updater.download(plan);
      expect(updater.stage, UpdateStage.ready);
      expect(host.downloads, isNotEmpty);
    },
  );

  test('an update already downloaded is ready on mobile data too', () async {
    final plan = updater.planFor(await info())!;
    await updater.download(plan);
    final fetched = host.downloads.length;
    final later = AppUpdater(
      gateway: gateway,
      installer: installer..metered = true,
      abi: 'arm64-v8a',
      folder: () async => Directory('${folder.path}/updates'),
    );
    addTearDown(later.dispose);
    await later.download(plan, byItself: true);
    expect(later.stage, UpdateStage.ready);
    expect(host.downloads, hasLength(fetched));
  });

  test('a download nobody tapped is not retried over mobile data', () async {
    final plan = updater.planFor(await info())!;
    // Wi-Fi is left behind as the first request drops.
    host
      ..failures.add(const OnlineFailure(OnlineProblem.offline))
      ..onDownload = () => installer.metered = true;
    await updater.download(plan, byItself: true);
    expect(updater.stage, UpdateStage.failed);
    expect(host.downloads, hasLength(1));

    // A tapped one is.
    host.failures.add(const OnlineFailure(OnlineProblem.offline));
    await updater.download(plan);
    expect(updater.stage, UpdateStage.ready);
  });

  test('a network Android cannot describe counts as metered', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('porta/updater');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const android = AndroidUpdateInstaller();
    // Nothing on the other side, as on a computer.
    expect(await android.onMeteredNetwork(), isTrue);
    for (final (answer, metered) in [(false, false), (true, true)]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'metered');
        return answer;
      });
      expect(await android.onMeteredNetwork(), metered);
    }
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'gone'),
    );
    expect(await android.onMeteredNetwork(), isTrue);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('only PORTA files of this repository on github.com are listed', () {
    final good = asset(apkName, next);
    expect(ReleaseAsset.tryParse(good, _repo), isNotNull);
    for (final bad in [
      asset(apkName, next, url: 'http://github.com/$_repo/releases/download/x'),
      asset(
        apkName,
        next,
        url: 'https://evil.example/$_repo/releases/download',
      ),
      asset(apkName, next, url: 'https://github.com/other/porta/releases/x'),
      asset(
        apkName,
        next,
        url: 'https://a@github.com/$_repo/releases/download',
      ),
      asset('../PORTA-1.apk', next, url: '$_base/x'),
      asset('notes.txt', next),
      asset(apkName, next, digest: 'md5:abc'),
      {...good, 'size': ReleaseAsset.maxSize + 1},
      {...good, 'digest': null},
    ]) {
      expect(ReleaseAsset.tryParse(bad, _repo), isNull, reason: '$bad');
    }
  });

  test('there is nothing to install without a build for this phone', () async {
    final other = AppUpdater(
      gateway: gateway,
      installer: installer,
      abi: 'riscv64',
    );
    addTearDown(other.dispose);
    expect(other.planFor(await info()), isNull);
  });
}

class _Elsewhere extends FakeTransport implements DownloadTransport {
  final asked = <Uri>[];

  @override
  Future<TransportResponse> download(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
    required File to,
    void Function(int received)? onProgress,
  }) async {
    asked.add(uri);
    return redirectTo('https://evil.example/porta.apk');
  }
}
