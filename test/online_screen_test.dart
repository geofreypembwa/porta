import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/online/presentation/online_settings_screen.dart';

import 'support/fake_online.dart';

Widget _screen(OnlineServices online) => MaterialApp(
  home: OnlineScope(services: online, child: const OnlineSettingsScreen()),
);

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
      // Neither the check button nor the feature switch can be used.
      await tester.tap(find.byKey(const Key('online-check-now')));
      await tester.pump();
      expect(transport.requests, isEmpty);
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
      expect(find.textContaining('never a file name'), findsOneWidget);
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
      expect(find.textContaining('api.github.com'), findsOneWidget);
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
      await tester.tap(find.byKey(const Key('online-check-now')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('online-update-available')), findsOneWidget);
      expect(find.textContaining('PORTA 9.0.0 is available'), findsOneWidget);
      expect(transport.requests, hasLength(1));
      // The request is on the activity list.
      expect(find.textContaining('api.github.com'), findsWidgets);
      expect(online.store.activity, hasLength(1));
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
      await tester.tap(find.byKey(const Key('online-check-now')));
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
      await tester.tap(find.byKey(const Key('online-check-now')));
      await tester.pumpAndSettle();
      expect(online.store.activity, isNotEmpty);
      await tester.scrollUntilVisible(
        find.byKey(const Key('online-clear-activity')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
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
