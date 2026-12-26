import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/files/file_actions.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

void main() {
  testWidgets('a name that cannot be used keeps the dialog and the text', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final library = LocalLibrary();
    addTearDown(library.dispose);
    final renamed = renameFile(
      context,
      LibraryFile(Uri.file('/r/old.txt'), const FileDetails(name: 'old.txt')),
      FileActionHost(library: library, bin: Bin()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'a/b');
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.text('a/b'), findsOneWidget);
    expect(find.textContaining('without slashes'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await renamed, isFalse);
  });
}
