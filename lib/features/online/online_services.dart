import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_info.dart';
import '../updates/app_updater.dart';
import 'film_finder.dart';
import 'home_gate.dart';
import 'lyrics_finder.dart';
import 'network_gateway.dart';
import 'online_store.dart';
import 'update_checker.dart';

/// The application-wide online objects: what the user allowed, the one gateway
/// to the internet, the one to the home network and the features built on
/// them.
class OnlineServices {
  OnlineServices({
    required this.store,
    NetworkGateway? gateway,
    UpdateChecker? updates,
    LyricsFinder? lyrics,
    AppUpdater? updater,
    HomeGate? home,
  }) : gateway = gateway ?? NetworkGateway(store: store) {
    this.updates =
        updates ??
        UpdateChecker(
          gateway: this.gateway,
          store: store,
          currentVersion: portaVersion,
          repository: portaRepository,
        );
    this.lyrics = lyrics ?? LyricsFinder(gateway: this.gateway);
    this.updater = updater ?? AppUpdater(gateway: this.gateway);
    films = FilmFinder(gateway: this.gateway, store: store);
    this.home = home ?? HomeGate(store: store);
  }

  static Future<OnlineServices> start() async {
    final store = OnlineStore.persistent();
    await store.load();
    return OnlineServices(store: store);
  }

  /// Services without persistence, for tests and fallback start-up. They start
  /// with everything off, so they never touch the network.
  factory OnlineServices.inMemory({HttpTransport? transport}) {
    final store = OnlineStore();
    return OnlineServices(
      store: store,
      gateway: NetworkGateway(store: store, transport: transport),
    );
  }

  final OnlineStore store;
  final NetworkGateway gateway;
  late final UpdateChecker updates;
  late final LyricsFinder lyrics;
  late final AppUpdater updater;
  late final FilmFinder films;

  /// The home network, for media servers and casting.
  late final HomeGate home;

  /// Runs the daily update check when it is allowed and due. When a newer
  /// release has a build for this phone, the update is downloaded in the
  /// background, unless the connection is metered, so the person only has to
  /// tap Install. It never throws: a failed automatic check or download waits
  /// for the next start or a tap.
  Future<void> checkForUpdateIfDue() async {
    // The APK of an update that has been installed is only taking room.
    await updater.cleanUp(installed: ReleaseVersion.tryParse(portaVersion));
    if (!updates.due) return;
    try {
      final info = await updates.check();
      final plan = updater.planFor(info);
      if (plan != null) await updater.download(plan, byItself: true);
    } on OnlineFailure {
      // Shown, if at all, in the network activity list.
    }
  }

  void dispose() {
    updater.dispose();
    store.dispose();
  }
}

class OnlineScope extends InheritedWidget {
  const OnlineScope({super.key, required this.services, required super.child});

  final OnlineServices services;

  static OnlineServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OnlineScope>()!.services;

  static OnlineServices? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OnlineScope>()?.services;

  @override
  bool updateShouldNotify(OnlineScope oldWidget) =>
      services != oldWidget.services;
}
