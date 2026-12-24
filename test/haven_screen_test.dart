import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/haven/haven_lock.dart';
import 'package:porta/features/haven/haven_screen.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_haven_keys.dart';

const pin = '493817';

void main() {
  late FakeHavenKeys keys;
  late HavenLock lock;

  /// Makes the lock too: made in setUp, its futures would wait for real time.
  void size(WidgetTester tester, Size size) {
    keys = FakeHavenKeys();
    lock = HavenLock(keys: keys);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: portaTheme(Brightness.dark),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openHaven(context, lock),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String digits, String action) async {
    for (final digit in digits.split('')) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, action));
    await tester.pumpAndSettle();
  }

  Future<void> ready() async {
    await lock.begin(pin);
    await lock.confirmCode('EE01');
    lock.lock();
  }

  testWidgets('setup goes from the facts to an open Haven', (tester) async {
    size(tester, const Size(412, 915));
    await show(tester);
    expect(find.text('Locked, not encrypted'), findsOneWidget);
    expect(find.text('Uninstalling deletes them'), findsOneWidget);
    await tester.tap(find.text('Choose a PIN'));
    await tester.pumpAndSettle();
    await enter(tester, '1234', 'Continue');
    expect(find.textContaining('easy to guess'), findsOneWidget);
    await enter(tester, pin, 'Continue');
    await enter(tester, '111222', 'Continue');
    expect(find.textContaining('different'), findsOneWidget);
    await enter(tester, pin, 'Continue');
    await enter(tester, pin, 'Continue');
    expect(find.text('EE01'), findsOneWidget);
    await tester.tap(find.text('I saved it'));
    await tester.pumpAndSettle();
    expect(find.text('EE01'), findsNothing, reason: 'must come from the copy');
    await tester.enterText(find.byType(TextField), 'ee01');
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(find.text('Haven is empty'), findsOneWidget);
    expect(lock.fingerprintOn, isTrue);
  });

  for (final (name, shape) in [
    ('portrait', const Size(412, 915)),
    ('landscape', const Size(915, 412)),
    ('a small phone', const Size(320, 568)),
  ]) {
    testWidgets('the PIN pad works in $name', (tester) async {
      size(tester, shape);
      await ready();
      await show(tester);
      expect(tester.takeException(), isNull);
      for (final digit in pin.split('')) {
        final key = find.widgetWithText(TextButton, digit);
        await tester.ensureVisible(key);
        await tester.tap(key);
        await tester.pump();
      }
      final open = find.widgetWithText(FilledButton, 'Open');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('Haven is empty'), findsOneWidget);
    });
  }

  testWidgets('locked, it shows the PIN pad and blocks screenshots', (
    tester,
  ) async {
    size(tester, const Size(412, 915));
    await ready();
    await show(tester);
    expect(keys.secured, isTrue);
    expect(find.text('Haven is empty'), findsNothing);
    expect(find.byTooltip('Haven settings'), findsNothing);
    await enter(tester, '864209', 'Open');
    expect(find.text('Wrong PIN.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(keys.secured, isFalse);
  });

  testWidgets('five wrong tries turn the pad off for a while', (tester) async {
    size(tester, const Size(412, 915));
    await ready();
    await show(tester);
    for (var i = 0; i < 5; i++) {
      await enter(tester, '864209', 'Open');
    }
    expect(find.textContaining('Try again in 30 seconds'), findsOneWidget);
    expect(
      tester.widget<TextButton>(find.widgetWithText(TextButton, '4')).onPressed,
      isNull,
    );
    keys.pass(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await enter(tester, pin, 'Open');
    expect(find.text('Haven is empty'), findsOneWidget);
  });

  testWidgets('locking closes every screen above Haven', (tester) async {
    size(tester, const Size(412, 915));
    await ready();
    await show(tester);
    await enter(tester, pin, 'Open');
    await tester.tap(find.byTooltip('Haven settings'));
    await tester.pumpAndSettle();
    expect(find.text('Change PIN'), findsNothing, reason: 'asks first');
    await enter(tester, pin, 'Continue');
    await tester.tap(find.text('New recovery code'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    lock.handleLifecycle(AppLifecycleState.hidden);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Haven settings'), findsNothing);
    expect(find.text('Enter your Haven PIN'), findsOneWidget);
  });

  testWidgets('going back out of Haven locks it', (tester) async {
    size(tester, const Size(412, 915));
    await ready();
    await show(tester);
    await enter(tester, pin, 'Open');
    await tester.tap(find.byTooltip('Lock Haven'));
    await tester.pumpAndSettle();
    expect(find.text('go'), findsOneWidget);
    expect(lock.state, HavenState.locked);
    expect(keys.open, isFalse);
  });

  testWidgets('the recovery code leads to a new PIN and a new code', (
    tester,
  ) async {
    size(tester, const Size(412, 915));
    await ready();
    await show(tester);
    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use recovery code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'AAAA-BBBB-CCCC-DDDD-EE01');
    await tester.tap(find.text('Open Haven'));
    await tester.pumpAndSettle();
    await enter(tester, '860213', 'Continue');
    await enter(tester, '860213', 'Continue');
    expect(find.text('Your new recovery code'), findsOneWidget);
    expect(find.text('EE02'), findsOneWidget);
    await tester.tap(find.text('I saved it'));
    await tester.pumpAndSettle();
    expect(find.text('Haven is empty'), findsOneWidget);
  });

  testWidgets('More offers Haven only where the phone can lock it', (
    tester,
  ) async {
    size(tester, const Size(412, 915));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('porta/file_picker'),
      (_) async => null,
    );
    for (final offered in [false, true]) {
      final library = LocalLibrary();
      await library.finishOnboarding();
      await tester.pumpWidget(
        PortaApp(
          key: ValueKey(offered),
          library: library,
          haven: offered ? lock : null,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      expect(find.text('Bin'), findsOneWidget);
      expect(find.text('Haven'), offered ? findsOneWidget : findsNothing);
    }
  });
}
