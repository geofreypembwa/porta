import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../online/network_gateway.dart';
import '../online/online_feature.dart';
import '../online/update_checker.dart';
import 'apk_patch.dart';
import 'release_asset.dart';
import 'update_installer.dart';

/// What one update would download: the patch from this version when the
/// release has one, and the whole APK as the way back.
class UpdatePlan {
  const UpdatePlan({required this.version, required this.whole, this.patch});

  final ReleaseVersion version;
  final ReleaseAsset whole;
  final ReleaseAsset? patch;

  int get downloadSize => patch?.size ?? whole.size;
}

enum UpdateStage { idle, downloading, preparing, ready, failed }

/// Downloads the next PORTA, only when the person asks, checks it against the
/// release's SHA-256 and hands it to Android to install.
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    required this.gateway,
    this.installer = const AndroidUpdateInstaller(),
    String? abi,
    Future<Directory> Function()? folder,
    this.retryDelay = const Duration(seconds: 2),
  }) : abi = abi ?? _runningAbi(),
       _folder = folder ?? _cacheFolder;

  final NetworkGateway gateway;
  final UpdateInstaller installer;

  /// How long to wait before the one retry after a dropped or slow download.
  final Duration retryDelay;

  /// Which of the release's APKs this app is, or null where PORTA cannot
  /// install its own updates.
  final String? abi;
  final Future<Directory> Function() _folder;

  UpdateStage _stage = UpdateStage.idle;
  UpdateStage get stage => _stage;

  /// How much of the download has arrived, from 0 to 1.
  double get progress => _progress;
  double _progress = 0;

  String? _problem;
  String? get problem => _problem;

  /// Whether the last failure was the small download, so the whole app is
  /// worth offering.
  bool _offerWhole = false;
  bool get offerWhole => _offerWhole;

  UpdatePlan? _plan;
  UpdatePlan? get plan => _plan;

  File? _apk;
  bool _disposed = false;

  bool get busy =>
      _stage == UpdateStage.downloading || _stage == UpdateStage.preparing;

  static String? _runningAbi() {
    if (!Platform.isAndroid) return null;
    return switch (Abi.current()) {
      Abi.androidArm64 => 'arm64-v8a',
      Abi.androidArm => 'armeabi-v7a',
      Abi.androidX64 => 'x86_64',
      _ => null,
    };
  }

  static Future<Directory> _cacheFolder() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates');

  /// What [info] would download here, or null when there is nothing this app
  /// can install by itself.
  UpdatePlan? planFor(UpdateInfo info) {
    final latest = info.latest;
    if (abi == null || latest == null || !info.isNewer) return null;
    ReleaseAsset? named(String name) =>
        info.assets.where((a) => a.name == name).firstOrNull;
    final whole = named('PORTA-$latest-$abi.apk');
    if (whole == null) return null;
    final patch = named('PORTA-$latest-$abi-from-${info.current}.patch');
    return UpdatePlan(
      version: latest,
      whole: whole,
      patch: patch != null && patch.size < whole.size ? patch : null,
    );
  }

  /// Fetches the update and leaves it ready to install. With [whole] the
  /// patch is not used. [byItself] is the daily check, with no tap: it fetches
  /// nothing over a metered connection and leaves the update on offer.
  Future<void> download(
    UpdatePlan plan, {
    bool whole = false,
    bool byItself = false,
  }) async {
    if (busy) return;
    final patch = whole ? null : plan.patch;
    _plan = plan;
    _apk = null;
    _problem = null;
    _offerWhole = false;
    _progress = 0;
    _set(UpdateStage.downloading);
    try {
      // A download kept from an earlier run is not fetched again.
      final kept = File('${(await _folder()).path}/${plan.whole.name}');
      if (await kept.exists() && await kept.length() == plan.whole.size) {
        _set(UpdateStage.preparing);
        if (await _hash(kept.path) == plan.whole.sha256) {
          _apk = kept;
          _set(UpdateStage.ready);
          return;
        }
        _set(UpdateStage.downloading);
      }
      if (byItself && await installer.onMeteredNetwork()) {
        _set(UpdateStage.idle);
        return;
      }
      final folder = await _empty();
      final apk = File('${folder.path}/${plan.whole.name}');
      if (patch == null) {
        await _fetchWithRetry(plan.whole, apk, byItself);
        _set(UpdateStage.preparing);
        if (await _hash(apk.path) != plan.whole.sha256) {
          await apk.delete();
          throw const OnlineFailure(OnlineProblem.badData);
        }
      } else {
        final file = File('${folder.path}/${patch.name}');
        await _fetchWithRetry(patch, file, byItself);
        _set(UpdateStage.preparing);
        if (await _hash(file.path) != patch.sha256) {
          throw const OnlineFailure(OnlineProblem.badData);
        }
        final installed = await installer.installedApk();
        if (installed == null) {
          throw const PatchFailure('The installed app was not found.');
        }
        await _apply(installed, file.path, apk.path, plan.whole.sha256);
        await file.delete();
      }
      _apk = apk;
      _set(UpdateStage.ready);
    } on OnlineFailure catch (failure) {
      _fail(failure.message);
    } on PatchFailure catch (failure) {
      debugPrint('PORTA update patch: ${failure.reason}');
      _offerWhole = true;
      _fail('The small update didn’t fit this copy of PORTA.');
    } on FileSystemException {
      _fail(const OnlineFailure(OnlineProblem.storage).message);
    } on PlatformException {
      _offerWhole = patch != null;
      _fail('Android could not prepare the update.');
    }
  }

  /// Opens Android's installer. False when the person must first allow PORTA
  /// to install apps; [UpdateInstaller.openInstallSettings] takes them there.
  Future<bool> install() async {
    final apk = _apk;
    if (apk == null) return true;
    if (!apk.existsSync()) {
      // Android may empty the cache when it needs the room.
      _apk = null;
      _fail('The downloaded update was cleared. Download it again.');
      return true;
    }
    if (!await installer.canInstall()) return false;
    await installer.install(apk.path);
    return true;
  }

  /// Removes downloads left behind, such as the APK of the last update. An
  /// APK newer than [installed] is kept: it is still waiting to be installed.
  Future<void> cleanUp({ReleaseVersion? installed}) async {
    if (abi == null || busy || _apk != null) return;
    final name = RegExp('^PORTA-(.+)-${RegExp.escape(abi!)}\\.apk\$');
    try {
      final folder = await _folder();
      if (!await folder.exists()) return;
      await for (final entry in folder.list()) {
        final match = name.firstMatch(entry.uri.pathSegments.last);
        final version = match == null
            ? null
            : ReleaseVersion.tryParse(match[1]!);
        final waiting =
            installed != null &&
            version != null &&
            version.compareTo(installed) > 0;
        if (!waiting) await entry.delete(recursive: true);
      }
    } on Exception {
      // Android clears the cache itself when it needs the room.
    }
  }

  Future<Directory> _empty() async {
    final folder = await _folder();
    if (await folder.exists()) await folder.delete(recursive: true);
    return folder.create(recursive: true);
  }

  /// Fetches [asset], retrying once after [retryDelay] when the connection
  /// dropped or the server took too long. Other failures are shown at once.
  /// A download nobody tapped for is not retried once the connection has
  /// become a metered one, as when Wi-Fi is left behind.
  Future<void> _fetchWithRetry(
    ReleaseAsset asset,
    File to,
    bool byItself,
  ) async {
    try {
      await _fetch(asset, to);
    } on OnlineFailure catch (failure) {
      final retry =
          failure.problem == OnlineProblem.offline ||
          failure.problem == OnlineProblem.timeout;
      if (!retry) rethrow;
      _progress = 0;
      _notify();
      await Future<void>.delayed(retryDelay);
      if (byItself && await installer.onMeteredNetwork()) rethrow;
      await _fetch(asset, to);
    }
  }

  Future<void> _fetch(ReleaseAsset asset, File to) => gateway.download(
    OnlineFeature.updates,
    asset.url,
    to: to,
    maxBytes: asset.size,
    sends: 'PORTA’s version and which build it needs',
    onProgress: (received) {
      final next = received / asset.size;
      // A step a percent is enough to watch.
      if (next - _progress < 0.01 && next < 1) return;
      _progress = next;
      _notify();
    },
  );

  // Top-level work for another isolate: nothing of this object goes with it.
  static Future<String> _hash(String path) =>
      Isolate.run(() => fileSha256(File(path)));

  static Future<void> _apply(
    String old,
    String patch,
    String out,
    String sha256,
  ) => Isolate.run(
    () => applyPatch(
      old: File(old),
      patch: File(patch),
      out: File(out),
      newSha256: sha256,
    ),
  );

  void _fail(String message) {
    _problem = message;
    _set(UpdateStage.failed);
  }

  void _set(UpdateStage stage) {
    _stage = stage;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
