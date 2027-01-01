import 'package:flutter/services.dart';

/// What only Android can do for an update. The native side is
/// `UpdateSupport.kt`.
abstract class UpdateInstaller {
  /// The APK file this app is running from, which a patch is applied to.
  Future<String?> installedApk();

  /// Whether the person has allowed PORTA to ask Android to install.
  Future<bool> canInstall();

  /// Whether the connection in use is a metered one, such as mobile data or a
  /// phone hotspot. True when Android cannot say.
  Future<bool> onMeteredNetwork();

  /// Opens Android's "Install unknown apps" page for PORTA.
  Future<void> openInstallSettings();

  /// Shows Android's installer for [path], which must be a downloaded update
  /// in PORTA's own cache. Android checks the signature and asks the person.
  Future<void> install(String path);
}

class AndroidUpdateInstaller implements UpdateInstaller {
  const AndroidUpdateInstaller();

  static const _channel = MethodChannel('porta/updater');

  @override
  Future<String?> installedApk() =>
      _channel.invokeMethod<String>('installedApk');

  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<bool> onMeteredNetwork() async {
    try {
      return await _channel.invokeMethod<bool>('metered') ?? true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<void> openInstallSettings() =>
      _channel.invokeMethod<void>('openInstallSettings');

  @override
  Future<void> install(String path) =>
      _channel.invokeMethod<void>('install', {'path': path});
}
