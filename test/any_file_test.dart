import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/any_file_screen.dart';
import 'package:porta/features/files/file_kind.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/files/viewer_for.dart';

import 'support/test_file_access.dart';

void main() {
  Uint8List bytes(List<int> of) => Uint8List.fromList(of);

  test('guesses what a file is from its first bytes', () {
    expect(guessKind(bytes('PK\x03\x04rest'.codeUnits)), 'ZIP archive');
    expect(
      guessKind(bytes('SQLite format 3\x00'.codeUnits)),
      'SQLite database',
    );
    expect(guessKind(bytes([0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c])), isNotNull);
    expect(guessKind(bytes([1, 2, 3])), isNull);
    expect(guessKind(bytes([])), isNull);
  });

  test('tells text from bytes', () {
    expect(looksLikeText(bytes(utf8.encode('Hello\r\n\tworld é'))), isTrue);
    expect(looksLikeText(bytes([0xff, 0xfe, 0x41, 0x00])), isTrue);
    expect(looksLikeText(bytes([0x41, 0x00, 0x42])), isFalse);
    expect(looksLikeText(bytes([1, 2, 3, 4])), isFalse);
    expect(looksLikeText(bytes([])), isFalse);
  });

  test('a character cut in half at the end is left out', () {
    final whole = bytes(utf8.encode('a€'));
    expect(wholeCharacters(whole), whole);
    expect(utf8.decode(wholeCharacters(bytes(whole.sublist(0, 3)))), 'a');
    // Latin-1, where the last byte is a letter and not half of one.
    final latin = bytes([0xe9, 0x20, 0xe9]);
    expect(wholeCharacters(latin), latin);
  });

  testWidgets('a file no viewer claims shows its bytes', (tester) async {
    final file = memorySelection('thing.bin', [0x00, 0x01, 0x41, 0xff]);
    await tester.pumpWidget(
      MaterialApp(
        home: AnyFileScreen(file: file, reason: 'No viewer.'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('thing.bin'), findsOneWidget);
    expect(find.text('No viewer.'), findsOneWidget);
    expect(find.textContaining('Unknown type'), findsOneWidget);
    expect(find.textContaining('00 01 41 ff'), findsOneWidget);
    expect(find.byTooltip('Show bytes'), findsNothing);
  });

  testWidgets('text that no viewer claims reads as text, or as bytes', (
    tester,
  ) async {
    final file = memorySelection('notes.xyz', utf8.encode('plain words'));
    await tester.pumpWidget(
      MaterialApp(
        home: AnyFileScreen(file: file, reason: 'No viewer.'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('plain words', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('Show bytes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('70 6c 61 69 6e'), findsOneWidget);
  });

  testWidgets('a long file says only its start is shown', (tester) async {
    final file = memorySelection(
      'big.bin',
      Uint8List(anyFileLimit + 10),
      byteLength: anyFileLimit + 10,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: AnyFileScreen(file: file, reason: 'No viewer.'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Only the first 256 KB'), findsOneWidget);
  });

  testWidgets('every file that can be read gets a screen', (tester) async {
    final file = memorySelection('old.doc', [1, 2, 3]);
    Widget? of(FileRoute route) => viewerFor(route, file, () async => null);
    for (final issue in FileIssue.values) {
      expect(
        of(MetadataRoute(issue)),
        issue == FileIssue.inaccessible ? isNull : isA<AnyFileScreen>(),
        reason: issue.name,
      );
    }
  });
}
