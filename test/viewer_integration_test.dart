import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/images/image_viewer_screen.dart';
import 'package:porta/features/viewers/viewer_chrome.dart';

import 'support/test_file_access.dart';

void main() {
  testWidgets('twenty cancelled picks leave Home clear and allow reopening', (
    tester,
  ) async {
    var picks = 0;
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async {
          picks++;
          if (picks == 1) return memorySelection('first.unknown', [1]);
          if (picks == 22) return memorySelection('last.unknown', [2]);
          return null;
        },
      ),
    );
    final open = find.text('Open a file');
    await tester.tap(open);
    await tester.pumpAndSettle();
    // A file no viewer claims opens on its own screen; Back returns Home.
    expect(find.text('first.unknown'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    for (var count = 0; count < 20; count++) {
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('first.unknown'), findsNothing);
    }
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(picks, 22);
    expect(find.text('last.unknown'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('last.unknown'), findsNothing);
    expect(open, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reopens different formats with shared details and keyboard Back',
    (tester) async {
      tester.view.physicalSize = const Size(390, 730);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final image = File('test/fixtures/images/sample.png').readAsBytesSync();
      final text = File('test/fixtures/documents/sample.txt').readAsBytesSync();
      final imageRelease = Completer<void>();
      final releases = <String>[];
      final files = [
        SelectedFile(
          details: FileDetails(name: 'renamed.mp4', byteLength: image.length),
          access: TestFileAccess(image),
          releaseSelection: () async {
            releases.add('image');
            await imageRelease.future;
          },
        ),
        SelectedFile(
          details: FileDetails(name: 'notes.txt', byteLength: text.length),
          access: TestFileAccess(text),
          releaseSelection: () async => releases.add('text'),
        ),
      ].iterator;

      await tester.pumpWidget(
        PortaApp(pickFile: () async => files.moveNext() ? files.current : null),
      );
      await tester.tap(find.byTooltip('Open settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      // Out of Appearance, then out of Settings.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open a file'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(ImageViewerScreen), findsOneWidget);

      await tester.tap(find.byTooltip('File information'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Detected format: PNG'), findsOneWidget);
      expect(find.text('Extension: mp4'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('renamed.mp4'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      for (var frame = 0; frame < 4 && releases.isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(releases, ['image']);
      expect(find.text('Opening…'), findsOneWidget);
      imageRelease.complete();
      await tester.pumpAndSettle();
      expect(find.text('Open a file'), findsOneWidget);
      expect(find.text('File information'), findsNothing);

      await tester.tap(find.text('Open a file'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final bar = find.byType(ViewerAppBar);
      expect(Theme.of(tester.element(bar)).brightness, Brightness.dark);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open a file'), findsOneWidget);
      expect(releases, ['image', 'text']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a revoked selection preserves its metadata and releases access',
    (tester) async {
      var released = false;
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async => SelectedFile(
            details: const FileDetails(name: 'revoked.pdf'),
            access: _RevokedAccess(),
            releaseSelection: () async => released = true,
          ),
        ),
      );
      await tester.tap(find.text('Open a file'));
      await tester.pumpAndSettle();
      expect(find.text('revoked.pdf'), findsNothing);
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.text('revoked.pdf'), findsOneWidget);
      expect(find.textContaining('could not be read'), findsOneWidget);
      expect(find.text('Open a file'), findsOneWidget);
      expect(released, isTrue);
    },
  );
}

class _RevokedAccess implements FileAccess {
  @override
  Future<Uint8List> readPrefix(int length) async =>
      throw const FileReadException(FileReadFailure.inaccessible);

  @override
  Future<Uint8List> readAll({required int maxBytes}) async =>
      throw const FileReadException(FileReadFailure.inaccessible);
}
