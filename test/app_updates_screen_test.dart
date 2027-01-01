import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/app_info.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';

import 'support/fake_online.dart';

void main() {
  testWidgets('App updates shows the version and turns nothing on', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 2400);
    addTearDown(tester.view.reset);
    final transport = FakeTransport();
    final online = OnlineServices.inMemory(transport: transport);
    addTearDown(online.dispose);
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, online: online),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();

    expect(find.text('Version $portaVersion'), findsOneWidget);
    await tester.tap(find.byKey(const Key('open-updates')));
    await tester.pumpAndSettle();

    expect(find.text('App updates'), findsOneWidget);
    expect(online.store.enabled, isFalse);
    expect(online.store.featureOn(OnlineFeature.updates), isFalse);
    expect(online.store.autoCheck, isFalse);
    expect(transport.requests, isEmpty);
    // The update switches wait for the master one, which is on this page too.
    SwitchListTile updates() =>
        tester.widget(find.byKey(const Key('online-updates')));
    expect(updates().onChanged, isNull);
    await tester.tap(find.byKey(const Key('online-master')));
    await tester.pumpAndSettle();
    expect(updates().onChanged, isNotNull);
    expect(online.store.featureOn(OnlineFeature.updates), isFalse);
    expect(transport.requests, isEmpty);
  });
}
