import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/any_file_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/files/system_file_picker.dart';

// Android refuses a read larger than it allows, which the file accesses used
// by other tests never do. This holds PORTA to the limit written in Kotlin.

int _prefixLimit() {
  final source = File(
    'android/app/src/main/kotlin/com/brisk/porta/MainActivity.kt',
  ).readAsStringSync();
  expect(source, contains('else -> PREFIX_LIMIT'));
  final match = RegExp(r'const val PREFIX_LIMIT = (\d+)(?: \* (\d+))?')
      .firstMatch(source)!;
  return int.parse(match[1]!) * int.parse(match[2] ?? '1');
}

void main() {
  const channel = MethodChannel('porta/file_picker');
  final content = Uint8List.fromList('unknown words'.codeUnits);

  testWidgets('a file with no viewer is read within Android\'s limit', (
    tester,
  ) async {
    final limit = _prefixLimit();
    final asked = <int>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      final wanted = (call.arguments as Map)['limit'] as int;
      asked.add(wanted);
      // As MainActivity.readDocument answers.
      if (call.method != 'readPrefix' || wanted < 1 || wanted > limit) {
        throw PlatformException(code: 'invalid_read');
      }
      return content.sublist(0, math.min(wanted, content.length));
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final file = SelectedFile(
      details: const FileDetails(name: 'thing.cfgx'),
      access: androidDocumentAccess('content://test/thing'),
    );
    expect(await routeFile(file), isA<MetadataRoute>());
    await tester.pumpWidget(
      MaterialApp(
        home: AnyFileScreen(file: file, reason: 'No viewer.'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be read'), findsNothing);
    expect(
      find.textContaining('unknown words', findRichText: true),
      findsOneWidget,
    );
    expect(asked.reduce(math.max), anyFileLimit + 1);
    expect(anyFileLimit + 1, lessThanOrEqualTo(limit));
  });
}
