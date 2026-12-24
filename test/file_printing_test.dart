import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_printing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('porta/file_picker');
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall call) reply) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return reply(call);
        });
  }

  setUp(() {
    calls.clear();
    debugPrintAvailable = true;
  });

  tearDown(() {
    debugPrintAvailable = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('which files can be printed', () {
    test('PDFs, pictures and plain text, by extension', () {
      expect(PrintKind.of('pdf'), PrintKind.pdf);
      expect(PrintKind.of('PDF'), PrintKind.pdf);
      for (final extension in ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif']) {
        expect(PrintKind.of(extension), PrintKind.image, reason: extension);
      }
      for (final extension in ['txt', 'log', 'md', 'json', 'xml']) {
        expect(PrintKind.of(extension), PrintKind.text, reason: extension);
      }
      for (final extension in ['docx', 'xlsx', 'pptx', 'csv', 'tsv']) {
        expect(PrintKind.of(extension), PrintKind.plan, reason: extension);
      }
    });

    test('other types are not offered', () {
      for (final extension in ['doc', 'xls', 'mp3', 'mp4', 'zip', null]) {
        expect(PrintKind.of(extension), isNull, reason: '$extension');
        expect(isPrintable(extension), isFalse, reason: '$extension');
      }
    });

    test('a text file over the limit is not offered', () {
      expect(isPrintable('txt', byteLength: maxPrintableTextBytes), isTrue);
      expect(
        isPrintable('txt', byteLength: maxPrintableTextBytes + 1),
        isFalse,
      );
      expect(
        isPrintable('pdf', byteLength: maxPrintableTextBytes * 50),
        isTrue,
        reason: 'the limit is only for text, which is laid out in memory',
      );
    });

    test('there is no print service unless the platform has one', () {
      debugPrintAvailable = null;
      expect(canPrintFiles, isFalse, reason: 'the test host is not Android');
    });
  });

  group('printFile', () {
    test('sends the reference, the kind and the name, nothing else', () async {
      answer((_) => true);
      final started = await printFile(
        Uri.file('/storage/emulated/0/Documents/a.pdf'),
        name: 'a.pdf',
        extension: 'pdf',
      );
      expect(started, isTrue);
      final call = calls.single;
      expect(call.method, 'printFile');
      expect(call.arguments, {
        'uri': 'file:///storage/emulated/0/Documents/a.pdf',
        'kind': 'pdf',
        'name': 'a.pdf',
      });
    });

    test('says no when the native side could not start the job', () async {
      answer((_) => false);
      expect(
        await printFile(Uri.file('/a.png'), name: 'a.png', extension: 'png'),
        isFalse,
      );
    });

    test('says no when the native side fails or is missing', () async {
      answer((_) => throw PlatformException(code: 'activity_unavailable'));
      expect(
        await printFile(Uri.file('/a.txt'), name: 'a.txt', extension: 'txt'),
        isFalse,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(
        await printFile(Uri.file('/a.txt'), name: 'a.txt', extension: 'txt'),
        isFalse,
      );
    });

    test('never calls out for a type it cannot print or off Android', () async {
      answer((_) => true);
      expect(
        await printFile(Uri.file('/a.zip'), name: 'a.zip', extension: 'zip'),
        isFalse,
      );
      expect(
        await printFile(Uri.file('/a.docx'), name: 'a.docx', extension: 'docx'),
        isFalse,
        reason: 'Word is laid out first; see printDocumentFile',
      );
      debugPrintAvailable = false;
      expect(
        await printFile(Uri.file('/a.pdf'), name: 'a.pdf', extension: 'pdf'),
        isFalse,
      );
      expect(calls, isEmpty);
    });
  });
}
