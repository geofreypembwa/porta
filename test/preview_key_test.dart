import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/preview/preview_key.dart';

void main() {
  testWidgets('Space looks inside the file pointed at or focused', (
    tester,
  ) async {
    var looked = 0;
    var opened = 0;
    final field = FocusNode();
    final row = FocusNode();
    addTearDown(field.dispose);
    addTearDown(row.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: field),
              PreviewKey(
                onPreview: () => looked++,
                child: ListTile(
                  focusNode: row,
                  title: const Text('A file'),
                  onTap: () => opened++,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    Future<void> space() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
    }

    await space();
    expect(looked, 0, reason: 'nothing is pointed at');

    row.requestFocus();
    await tester.pumpAndSettle();
    await space();
    expect((looked, opened), (1, 0));
    await tester.tap(find.text('A file'));
    expect(opened, 1, reason: 'a click still opens');

    field.requestFocus();
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('A file')));
    await tester.pumpAndSettle();
    await space();
    expect(looked, 1, reason: 'a text field keeps its Space');

    field.unfocus();
    await tester.pumpAndSettle();
    await space();
    expect(looked, 2);
    await mouse.moveTo(const Offset(1, 500));
    await tester.pumpAndSettle();
    await space();
    expect(looked, 2);
  });
}
