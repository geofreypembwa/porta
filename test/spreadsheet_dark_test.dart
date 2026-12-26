import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/spreadsheet/sheet_model.dart';
import 'package:porta/features/documents/spreadsheet/spreadsheet_grid.dart';

void main() {
  testWidgets('the sheet is dark in a dark theme and white in a light one', (
    tester,
  ) async {
    final controller = GridController();
    addTearDown(controller.dispose);
    final sheet = Worksheet(name: 'Sheet1', cells: {}, styles: const []);

    Widget grid(Brightness brightness) => MaterialApp(
      themeAnimationDuration: Duration.zero,
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: SpreadsheetGrid(
          sheet: sheet,
          controller: controller,
          onSelect: (_) {},
        ),
      ),
    );
    final paint = find.descendant(
      of: find.byType(SpreadsheetGrid),
      matching: find.byType(CustomPaint),
    );

    await tester.pumpWidget(grid(Brightness.light));
    expect(paint, paints..rect(color: const Color(0xFFFFFFFF)));
    await tester.pumpWidget(grid(Brightness.dark));
    await tester.pumpAndSettle();
    expect(paint, paints..rect(color: const Color(0xFF1B1917)));
  });
}
