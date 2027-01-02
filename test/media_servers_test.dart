import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/home_network/presentation/open_media_servers.dart';
import 'package:porta/features/online/home_gate.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/online/online_store.dart';
import 'package:porta/features/online/stream_player.dart';

import 'support/fake_home.dart';
import 'support/fake_media_server.dart';

class _FakeSession extends StreamSession {
  _FakeSession(this.address);

  final Uri address;

  @override
  StreamStatus status = StreamStatus.connecting;
  @override
  bool get playing => status == StreamStatus.ready;
  @override
  Widget get picture => const SizedBox.expand();

  void ready() {
    status = StreamStatus.ready;
    notifyListeners();
  }

  @override
  Future<void> open() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
}

final _sessions = <_FakeSession>[];

Future<OnlineServices> _online(
  WidgetTester tester,
  FakeHome home, {
  required bool on,
}) async {
  final store = OnlineStore();
  await store.setEnabled(on);
  await store.setFeature(OnlineFeature.homeNetwork, on);
  final online = OnlineServices(
    store: store,
    home: HomeGate(store: store, transport: home, searchWait: Duration.zero),
  );
  addTearDown(online.dispose);
  await tester.pumpWidget(
    OnlineScope(
      services: online,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                openMediaServers(
                  context,
                  session: (address) {
                    _sessions.add(_FakeSession(address));
                    return _sessions.last;
                  },
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return online;
}

void main() {
  testWidgets('while off it says so and searches for nothing', (tester) async {
    final home = mediaServerHome();
    await _online(tester, home, on: false);
    expect(find.text('Home network is off'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(home.searches, isEmpty);
    expect(home.sent, isEmpty);
  });

  testWidgets('a server is listed, and opened only when tapped', (
    tester,
  ) async {
    final home = mediaServerHome();
    await _online(tester, home, on: true);
    expect(find.text('Attic NAS'), findsOneWidget);
    // Only its description has been read.
    expect(home.sent.map((s) => s.method), ['GET']);

    await tester.tap(find.text('Attic NAS'));
    await tester.pumpAndSettle();
    expect(find.text('Films'), findsOneWidget);
    expect(find.text('Beach'), findsOneWidget);
    expect(find.text('3:25'), findsOneWidget);
    expect(find.text('Photo'), findsOneWidget);

    await tester.tap(find.text('Films'));
    await tester.pumpAndSettle();
    expect(find.text('This folder is empty.'), findsOneWidget);
  });

  testWidgets('a film plays from its server, listed as Home network', (
    tester,
  ) async {
    _sessions.clear();
    final online = await _online(tester, mediaServerHome(), on: true);
    await tester.tap(find.text('Attic NAS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beach'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      _sessions.single.address,
      Uri.parse('http://192.168.1.20:8200/1.mp4'),
    );
    expect(find.widgetWithText(AppBar, 'Beach'), findsOneWidget);

    _sessions.single.ready();
    await tester.pump();
    final line = online.store.activity.first;
    expect(line.feature, OnlineFeature.homeNetwork);
    expect(line.host, '192.168.1.20');
    expect(line.sent, isNot(contains('Beach')));
  });

  testWidgets('a picture is fetched from the server it is on', (tester) async {
    final home = mediaServerHome();
    await _online(tester, home, on: true);
    await tester.tap(find.text('Attic NAS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photo'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(home.sent.last.uri.path, '/3.jpg');
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('no answer says so', (tester) async {
    final home = FakeHome();
    await _online(tester, home, on: true);
    expect(find.text('No media server answered.'), findsOneWidget);
    await tester.tap(find.byTooltip('Search again'));
    await tester.pumpAndSettle();
    expect(home.searches, hasLength(2));
  });

  testWidgets('without Wi-Fi it says to connect', (tester) async {
    await _online(tester, FakeHome()..local = [], on: true);
    expect(
      find.text('Connect to Wi-Fi to find media servers.'),
      findsOneWidget,
    );
  });
}
