import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/files/saved_message.dart';

void main() {
  late Directory folder;
  late File made;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('porta-saved');
    made = File('${folder.path}/words.txt')..writeAsStringSync('new words');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> say(WidgetTester tester, Uri? saved) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => sayOpenable(
                ScaffoldMessenger.of(context),
                Navigator.of(context),
                'Saved as words.txt',
                saved,
              ),
              child: const Text('make'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('make'));
    await tester.pumpAndSettle();
  }

  testWidgets('Open shows the new file', (tester) async {
    await say(tester, made.uri);
    await tester.tap(find.text('Open'));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.textContaining('new words').evaluate().isNotEmpty) break;
    }
    expect(find.byType(DocumentScreen), findsOneWidget);
    expect(find.textContaining('new words'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the message leaves by itself', (tester) async {
    await say(tester, made.uri);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Saved as words.txt'), findsNothing);
  });

  testWidgets('nothing saved means nothing to open', (tester) async {
    await say(tester, null);
    expect(find.text('Saved as words.txt'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
  });
}
