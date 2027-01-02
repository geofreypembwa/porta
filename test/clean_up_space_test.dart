import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/cleanup/clean_up_data.dart';
import 'package:porta/features/cleanup/clean_up_home.dart';
import 'package:porta/features/cleanup/file_list_screen.dart';
import 'package:porta/features/cleanup/folders_screen.dart';
import 'package:porta/features/cleanup/move_to_card.dart';
import 'package:porta/features/cleanup/storage_bar.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_operations.dart';
import 'package:porta/features/library/local_library.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-space'));
  tearDown(() => root.deleteSync(recursive: true));

  LibraryFile file(String path, int bytes) {
    final file = File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(bytes, 7));
    return LibraryFile(
      file.uri,
      FileDetails(name: path.split('/').last, byteLength: bytes),
    );
  }

  List<String> listed(String folder) => [
    if (Directory('${root.path}/$folder').existsSync())
      for (final entry in Directory('${root.path}/$folder').listSync())
        entry.uri.pathSegments.last,
  ]..sort();

  Future<void> disk(WidgetTester tester) async {
    // Copying, comparing and moving files is real disk work.
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      if (find.byType(AlertDialog).evaluate().isEmpty) break;
    }
  }

  test('the folder on the card mirrors the one on the phone', () {
    String on(String folder) =>
        cardFolder(folder, phone: '/storage/emulated/0', card: '/storage/SD');
    expect(on('/storage/emulated/0/DCIM/Camera'), '/storage/SD/DCIM/Camera');
    expect(on('/storage/emulated/0'), '/storage/SD');
    // Android on a card is not listed, so an app's media leaves it.
    expect(
      on('/storage/emulated/0/Android/media/com.whatsapp/WhatsApp/Media'),
      '/storage/SD/WhatsApp/Media',
    );
    expect(on('/storage/emulated/0/Android/data/x'), '/storage/SD');
    expect(on('/elsewhere/x'), '/storage/SD');
  });

  test('a chat app is known by the folder, not by the file name', () {
    const phone = '/storage/emulated/0';
    for (final (path, app) in const [
      ('$phone/Android/media/com.whatsapp/WhatsApp/Media/a.jpg', 'WhatsApp'),
      ('$phone/Android/media/com.whatsapp.w4b/x/a.jpg', 'WhatsApp Business'),
      ('$phone/Pictures/Telegram/a.jpg', 'Telegram'),
      ('$phone/WhatsApp/Media/a.jpg', 'WhatsApp'),
      ('$phone/Pictures/Signal/a.jpg', 'Signal'),
      // Another app's media, and folders that only look alike.
      ('$phone/Android/media/com.other.game/Telegram/a.jpg', null),
      ('$phone/Pictures/Signals/a.jpg', null),
      ('$phone/Download/Telegram', null),
    ]) {
      expect(chatApp(path), app, reason: path);
    }
  });

  test('a move keeps the bytes and the date, and overwrites nothing', () async {
    final photo = file('phone/a.jpg', 5);
    final taken = DateTime(2020, 3, 4, 5, 6, 8);
    File.fromUri(photo.reference).setLastModifiedSync(taken);
    file('card/a.jpg', 9);

    final to = await moveVerified(photo.reference, '${root.path}/card');
    expect(to.pathSegments.last, 'a (copy).jpg');
    expect(File.fromUri(to).readAsBytesSync(), List.filled(5, 7));
    expect(File.fromUri(to).lastModifiedSync(), taken);
    expect(File.fromUri(photo.reference).existsSync(), isFalse);
    expect(File('${root.path}/card/a.jpg').lengthSync(), 9);
    expect(listed('card'), ['a (copy).jpg', 'a.jpg']);
  });

  test('a copy that reads back differently leaves the original', () async {
    final photo = file('phone/a.jpg', 5);
    await expectLater(
      moveVerified(
        photo.reference,
        '${root.path}/card',
        same: (_, _) async => false,
      ),
      throwsA(isA<FileOperationException>()),
    );
    expect(File.fromUri(photo.reference).existsSync(), isTrue);
    expect(listed('card'), isEmpty);
  });

  test('an original that cannot be removed leaves no second copy', () async {
    final photo = file('locked/a.jpg', 5);
    Process.runSync('chmod', ['a-w', '${root.path}/locked']);
    addTearDown(() => Process.runSync('chmod', ['u+w', '${root.path}/locked']));
    await expectLater(
      moveVerified(photo.reference, '${root.path}/card'),
      throwsA(isA<FileOperationException>()),
    );
    expect(File.fromUri(photo.reference).existsSync(), isTrue);
    expect(listed('card'), isEmpty);
  }, skip: Platform.isWindows);

  testWidgets('chosen files move to the card after asking', (tester) async {
    final photo = file('phone/DCIM/a.jpg', 5);
    final onCard = file('card/b.jpg', 4);
    final library = LocalLibrary();
    await library.toggleFavorite(photo);
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FileListScreen(
          title: 'Large files',
          choices: [
            ('All', () async => [photo, onCard]),
          ],
          bin: Bin(),
          library: library,
          onOpen: (_) {},
          onChanged: () => changed++,
          card: (
            phone: '${root.path}/phone',
            card: '${root.path}/card',
            name: 'SD card',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    IconButton move() => tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.sd_card_outlined),
    );
    expect(move().onPressed, isNull);

    // A file already on the card cannot move there.
    await tester.tap(find.byType(Checkbox).first);
    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    expect(move().onPressed, isNull);
    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();

    await tester.tap(find.byTooltip('Move to SD card'));
    await tester.pumpAndSettle();
    expect(find.text('Move 1 file to SD card?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await disk(tester);
    expect(File.fromUri(photo.reference).existsSync(), isTrue);

    await tester.tap(find.byTooltip('Move to SD card'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await disk(tester);
    expect(File.fromUri(photo.reference).existsSync(), isFalse);
    expect(File('${root.path}/card/DCIM/a.jpg').existsSync(), isTrue);
    expect(find.text('Moved 1 of 1 to SD card.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(changed, 1);
    // The favorite follows the file.
    expect(
      library.favorites.single.reference,
      File('${root.path}/card/DCIM/a.jpg').uri,
    );
  });

  test('without all files access folders come from the libraries', () async {
    final data = CleanUpData(
      libraryFiles: () async => [
        file('small/a', 1),
        file('big/a', 30),
        file('big/b', 20),
        file('empty/a', 0),
      ],
    );
    final folders = await data.folders();
    expect(
      [for (final folder in folders) (folder.files, folder.bytes)],
      [(2, 50), (1, 1)],
    );
    expect(
      [
        for (final found in await data.folder(folders.first.path))
          found.details.byteLength,
      ],
      [30, 20],
    );
    expect(data.card, isNull);
    expect(await data.chatMedia(), isEmpty);
  });

  group('with all files access', () {
    final asked = <MethodCall>[];
    var appMedia = false;

    Future<CleanUpData> indexed(
      WidgetTester tester, {
      List<LibraryFile> files = const [],
    }) async {
      asked.clear();
      const channel = MethodChannel('space');
      Map<String, Object?> row(LibraryFile found) => {
        'uri': '${found.reference}',
        'name': found.details.name,
        'bytes': found.details.byteLength,
        'parent': File.fromUri(found.reference).parent.path,
      };
      Map<String, Object?> volume(String id, String name, String folder) => {
        'id': id,
        'name': name,
        'primary': name == 'Phone',
        'removable': name != 'Phone',
        'rootUri': '${Uri.directory('${root.path}/$folder')}',
      };
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        asked.add(call);
        switch (call.method) {
          case 'deviceIndexStatus':
            return {
              'access': 'granted',
              'last': DateTime.now().millisecondsSinceEpoch,
              'appMedia': appMedia,
              'mountedVolumes': [
                volume('/p', 'Phone', 'phone'),
                volume('/s', 'SD card', 'card'),
              ],
            };
          case 'deviceIndexSummary':
            return {
              'volumes': [
                for (final (id, name) in const [
                  ('/p', 'Phone'),
                  ('/s', 'Card'),
                ])
                  {
                    'id': id,
                    'name': name,
                    'total': 4 << 30,
                    'free': 1 << 30,
                    'bytes': {'images': 1 << 30},
                  },
              ],
              'bytes': {'images': 2 << 30},
            };
          case 'deviceIndexFolders':
            return {
              'items': [
                {'path': '${root.path}/phone/DCIM', 'bytes': 60, 'files': 1},
              ],
            };
          case 'deviceIndexAppMedia':
            appMedia = (call.arguments as Map)['include'] as bool;
            return null;
          case 'deviceIndexPage':
            return {
              'items': [for (final found in files) row(found)],
            };
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final device = DeviceLibrary(android: true, channel: channel);
      addTearDown(device.dispose);
      await device.sync();
      return CleanUpData(device: device, libraryFiles: () async => []);
    }

    Map<Object?, Object?> lastPage() =>
        asked.lastWhere((c) => c.method == 'deviceIndexPage').arguments
            as Map<Object?, Object?>;

    Future<void> show(WidgetTester tester, CleanUpData data) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 2400);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: CleanUpHome(
            data: data,
            bin: Bin(),
            library: LocalLibrary(),
            onOpen: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('each storage has its own bar, and a kind keeps to it', (
      tester,
    ) async {
      appMedia = false;
      final data = await indexed(tester);
      expect(data.card!.name, 'SD card');
      expect(data.card!.card, '${root.path}/card');
      await show(tester, data);
      expect(find.byType(StorageBar), findsNWidgets(2));
      expect(find.text('Apps and system'), findsOneWidget);
      expect(find.text('Not listed'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'Images').last);
      await tester.pumpAndSettle();
      expect(find.text('Large files · Card'), findsOneWidget);
      expect(lastPage(), containsPair('volume', '/s'));
    });

    testWidgets('a big folder opens its files', (tester) async {
      appMedia = false;
      final data = await indexed(tester, files: [file('phone/DCIM/a.jpg', 60)]);
      await show(tester, data);
      await tester.tap(find.text('Biggest folders'));
      await tester.pumpAndSettle();
      expect(find.byType(FoldersScreen), findsOneWidget);
      await tester.tap(find.text('DCIM'));
      await tester.pumpAndSettle();
      expect(find.text('a.jpg'), findsOneWidget);
      expect(lastPage(), containsPair('parent', '${root.path}/phone/DCIM'));
      expect(
        find.widgetWithIcon(IconButton, Icons.sd_card_outlined),
        findsOneWidget,
      );
    });

    testWidgets('chat app media is added only when asked for', (tester) async {
      appMedia = false;
      final data = await indexed(tester);
      await show(tester, data);
      await tester.tap(find.text('Chat app media'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(appMedia, isFalse);
      await tester.tap(find.text('Chat app media'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(appMedia, isTrue);
    });

    testWidgets('chat app media is counted and split by app', (tester) async {
      appMedia = true;
      final data = await indexed(
        tester,
        files: [
          file('phone/Android/media/com.whatsapp/WhatsApp/Media/w.jpg', 30),
          file('phone/Pictures/Telegram/t.jpg', 12),
          file('phone/DCIM/camera.jpg', 99),
        ],
      );
      await show(tester, data);
      final card = find.widgetWithText(ListTile, 'Chat app media');
      expect(
        find.descendant(of: card, matching: find.text('2 files')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('42 bytes')),
        findsOneWidget,
      );
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNWidgets(3));
      expect(find.text('camera.jpg'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Telegram'));
      await tester.pumpAndSettle();
      expect(find.text('t.jpg'), findsOneWidget);
      expect(find.text('w.jpg'), findsNothing);
    });
  });
}
