import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/shared/file_labels.dart';
import 'package:porta/shared/messages.dart';
import 'package:porta/shared/text_prompt_dialog.dart';

/// One style for dates, sizes and short messages on every screen (ADR-010).
void main() {
  test('dates name the month', () {
    expect(dateLabel(DateTime(2026, 12, 24)), '24 Dec 2026');
    expect(dateLabel(DateTime(2026, 1, 2)), '2 Jan 2026');
    expect(dateTimeLabel(DateTime(2026, 5, 1, 8, 5)), '1 May 2026, 08:05');
  });

  test('sizes are short and never show 1024 of a unit', () {
    expect(sizeLabel(null), '');
    expect(sizeLabel(-1), '');
    expect(sizeLabel(0), '0 bytes');
    expect(sizeLabel(1), '1 byte');
    expect(sizeLabel(1023), '1023 bytes');
    expect(sizeLabel(1024), '1.0 KB');
    expect(sizeLabel(19 * 1024 + 300), '19 KB');
    expect(sizeLabel(10200), '10 KB', reason: 'not "10.0 KB"');
    expect(sizeLabel((1 << 20) - 1), '1.0 MB');
    expect(sizeLabel((1.5 * (1 << 30)).round()), '1.5 GB');
    expect(sizeLabel(5 << 50), '5120 TB');
  });

  testWidgets('a message replaces the one before it', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    showMessage(context, 'First.');
    await tester.pumpAndSettle();
    showMessage(context, 'Second.');
    await tester.pumpAndSettle();
    expect(find.text('First.'), findsNothing);
    expect(find.text('Second.'), findsOneWidget);
  });

  testWidgets('renaming a file selects the name, not its type', (tester) async {
    Future<TextSelection> selected(String initial, {required bool file}) async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: TextPromptDialog(
            title: 'Rename file',
            label: 'File name',
            action: 'Rename',
            initial: initial,
            fileName: file,
          ),
        ),
      );
      final field = tester.widget<TextField>(find.byType(TextField));
      return field.controller!.selection;
    }

    const stem = TextSelection(baseOffset: 0, extentOffset: 4);
    expect(await selected('song.mp3', file: true), stem);
    expect(await selected('.env', file: true), stem);
    expect(await selected('song.mp3', file: false), isNot(stem));
  });

  test('no screen writes its own dates, sizes or plain messages', () {
    final own = {
      'a date style': RegExp(
        r'format(Compact|Short|Medium|Full)Date\(|\.month\.toString\(\)\.padLeft',
      ),
      'a size unit': RegExp(r"'[^'\n]*\b[KMGT]iB\b"),
      'a list of months': RegExp(r"'(January|Jan)',"),
      'a plain message': RegExp(
        r'SnackBar\(\s*content:\s*(const\s+)?Text\([^;]*?\)\s*,?\s*\)\s*,?\s*\)\s*;',
      ),
    };
    // Not a label: an engine for spreadsheet formats, and a key in a saved file.
    const except = {
      'lib/features/documents/spreadsheet/number_format.dart',
      'lib/features/audio/data/audio_store.dart',
    };
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/shared/') || except.contains(path)) continue;
      final source = file.readAsStringSync();
      for (final MapEntry(key: what, value: pattern) in own.entries) {
        for (final match in pattern.allMatches(source)) {
          final text = match[0]!;
          // Messages with a button build their own snack bar.
          if (text.contains('action:')) continue;
          final line = '\n'.allMatches(source.substring(0, match.start)).length;
          found.add('$path:${line + 1} has $what of its own');
        }
      }
    }
    expect(
      found,
      isEmpty,
      reason: 'use lib/shared/file_labels.dart and lib/shared/messages.dart',
    );
  });
}
