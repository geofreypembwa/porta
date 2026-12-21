import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/device_library/device_library_screen.dart';
import 'package:porta/features/library/local_library.dart';

/// PORTA asks about All files access in its own dialog, like the notification
/// question, and Allow goes straight to Android's page for PORTA.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('porta/test_storage_prompt');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;
  late String access;
  late bool settingsFail;

  setUp(() {
    calls = [];
    access = 'limited';
    settingsFail = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'sharedStorageSettings') {
        if (settingsFail) {
          throw PlatformException(code: 'settings_unavailable');
        }
        return null;
      }
      return {'access': access, 'counts': <String, int>{}};
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<DeviceLibrary> device(
    WidgetTester tester, {
    bool android = true,
  }) async {
    final library = DeviceLibrary(android: android, channel: channel);
    addTearDown(library.dispose);
    await tester.runAsync(library.sync);
    return library;
  }

  /// Shows a screen with a button that asks, so the dialog has a route.
  Future<void> pumpAsk(
    WidgetTester tester,
    DeviceLibrary library,
    LocalLibrary saved,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => askForStorageAccess(context, library, saved),
              child: const Text('ask'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ask'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  final prompt = find.byKey(const Key('storage-access-prompt'));

  testWidgets('asks when access is limited, and Allow opens Android at once', (
    tester,
  ) async {
    final saved = LocalLibrary();
    final library = await device(tester);
    await pumpAsk(tester, library, saved);
    expect(prompt, findsOneWidget);
    expect(find.textContaining('nothing is uploaded'), findsOneWidget);

    await tester.tap(find.byKey(const Key('storage-access-allow')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls.where((c) => c == 'sharedStorageSettings'), hasLength(1));
    // No second explanation on top of the first one.
    expect(find.text('Search shared storage'), findsNothing);
    expect(prompt, findsNothing);
    expect(saved.storagePromptDeclined, isFalse);
  });

  testWidgets('Not now is remembered and the question is not asked again', (
    tester,
  ) async {
    final saved = LocalLibrary();
    final library = await device(tester);
    await pumpAsk(tester, library, saved);
    await tester.tap(find.byKey(const Key('storage-access-not-now')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved.storagePromptDeclined, isTrue);
    expect(calls, isNot(contains('sharedStorageSettings')));

    await tester.tap(find.text('ask'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(prompt, findsNothing);
  });

  testWidgets('closing the question without answering asks again next time', (
    tester,
  ) async {
    final saved = LocalLibrary();
    final library = await device(tester);
    await pumpAsk(tester, library, saved);
    await tester.tapAt(const Offset(5, 5)); // the dark area outside it
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(prompt, findsNothing);
    expect(saved.storagePromptDeclined, isFalse);
    await tester.tap(find.text('ask'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(prompt, findsOneWidget);
  });

  testWidgets(
    'nothing is asked when access is on, unavailable or off Android',
    (tester) async {
      for (final state in ['granted', 'unavailable']) {
        access = state;
        final library = await device(tester);
        await pumpAsk(tester, library, LocalLibrary());
        expect(prompt, findsNothing, reason: state);
      }
      access = 'limited';
      final notAndroid = await device(tester, android: false);
      await pumpAsk(tester, notAndroid, LocalLibrary());
      expect(prompt, findsNothing, reason: 'not Android');
    },
  );

  testWidgets('a failure to open Android\'s page is said, not hidden', (
    tester,
  ) async {
    settingsFail = true;
    final library = await device(tester);
    await pumpAsk(tester, library, LocalLibrary());
    await tester.tap(find.byKey(const Key('storage-access-allow')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Android storage settings could not be opened.'),
      findsOneWidget,
    );
  });

  test('the answer survives a restart', () async {
    final directory = await Directory.systemTemp.createTemp('porta-prompt-');
    addTearDown(() => directory.delete(recursive: true));
    LocalLibrary open() => LocalLibrary(
      locate: () async => File('${directory.path}/library.json'),
    );
    final first = open();
    await first.load();
    expect(first.storagePromptDeclined, isFalse);
    await first.setStoragePromptDeclined(true);
    final second = open();
    await second.load();
    expect(second.storagePromptDeclined, isTrue);
    await second.setStoragePromptDeclined(false);
    final third = open();
    await third.load();
    expect(third.storagePromptDeclined, isFalse);
  });
}
