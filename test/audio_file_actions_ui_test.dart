import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/bin/bin_screen.dart';
import 'package:porta/features/audio/presentation/more_options_sheet.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/back_steps.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

void main() {
  late Directory root;
  late AudioServices audio;
  late List<AudioTrack> songs;

  // File work finishes on the real event loop and its follow-up steps run
  // on the test clock, so each takes turns until the work is done.
  Future<void> io(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> start(
    WidgetTester tester,
    Widget Function() home, {
    Size size = const Size(412, 915),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('porta-ui-'),
    ))!;
    addTearDown(() => root.deleteSync(recursive: true));
    songs = (await tester.runAsync(() async {
      final directory = Directory('${root.path}/Music')..createSync();
      return [
        for (final name in ['Alpha', 'Bravo', 'Charlie'])
          () {
            final file = File('${directory.path}/$name.mp3')
              ..writeAsBytesSync(List.filled(2048, 1));
            return AudioTrack(
              reference: file.absolute.uri,
              details: FileDetails(name: '$name.mp3', byteLength: 2048),
              folder: directory.path,
              tags: AudioTags(title: name, artist: 'The Band'),
            );
          }(),
      ];
    }))!;
    final store = AudioStore();
    audio = AudioServices(
      store: store,
      controller: AudioController(
        store: store,
        open: (track) async => SelectedFile(
          details: track.details,
          access: TestFileAccess(Uint8List(0)),
          reference: track.reference,
        ),
        createPlayer: FakePlayer.new,
      ),
    );
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      // What is on disk now, like a real scan.
      listFolder: (folder) async* {
        final known = {for (final song in songs) song.reference: song};
        for (final file in Directory(root.path).listSync(recursive: true)) {
          if (file is! File || !file.path.endsWith('.mp3')) continue;
          final name = file.uri.pathSegments.last;
          yield known[file.absolute.uri] ??
              AudioTrack(
                reference: file.absolute.uri,
                details: FileDetails(name: name, byteLength: 2048),
                folder: file.parent.path,
              );
        }
      },
    );
    audio.useLibrary(library);
    await store.addMusicFolder('${root.path}/Music');
    await library.reload();
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(theme: portaTheme(Brightness.light), home: home()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> reveal(WidgetTester tester, String text) async {
    await tester.scrollUntilVisible(
      find.text(text),
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
  }

  bool exists(AudioTrack song) => File.fromUri(song.reference).existsSync();

  Future<void> openSongMenu(WidgetTester tester, String title) async {
    await tester.tap(find.byTooltip('More options for $title'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'the song menu offers rename and delete, and Cancel changes nothing',
    (tester) async {
      await start(tester, () => const AudioWorkspaceScreen());
      await openSongMenu(tester, 'Bravo');
      await reveal(tester, 'Rename file');
      expect(find.text('Rename file'), findsOneWidget);
      await reveal(tester, 'Delete…');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this song?'), findsOneWidget);
      expect(find.text('Move to bin'), findsOneWidget);
      expect(find.text('Delete for good'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(exists(songs[1]), isTrue);
      expect(audio.bin.items, isEmpty);
      expect(find.text('Bravo'), findsOneWidget);
    },
  );

  testWidgets(
    'Move to bin takes the song off the list and Undo brings it back',
    (tester) async {
      await start(tester, () => const AudioWorkspaceScreen());
      await openSongMenu(tester, 'Bravo');
      await reveal(tester, 'Delete…');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to bin'));
      await io(tester);

      expect(find.text('Moved 1 song to the bin.'), findsOneWidget);
      expect(find.text('Bravo'), findsNothing);
      expect(exists(songs[1]), isFalse);
      expect(audio.bin.items.single.name, 'Bravo.mp3');

      await tester.tap(find.text('Undo'));
      await io(tester);
      await io(tester);
      expect(exists(songs[1]), isTrue);
      expect(audio.bin.items, isEmpty);
      expect(find.text('Bravo'), findsOneWidget);
    },
  );

  testWidgets(
    'Delete for good asks twice and only the second yes removes the file',
    (tester) async {
      await start(tester, () => const AudioWorkspaceScreen());
      await openSongMenu(tester, 'Charlie');
      await reveal(tester, 'Delete…');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete for good'));
      await tester.pumpAndSettle();
      expect(find.text('Delete for good?'), findsOneWidget);
      expect(find.textContaining('This cannot be undone'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await io(tester);
      expect(exists(songs[2]), isTrue, reason: 'No at the second question');

      await openSongMenu(tester, 'Charlie');
      await reveal(tester, 'Delete…');
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete for good'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for good'));
      await io(tester);
      expect(exists(songs[2]), isFalse);
      expect(audio.bin.items, isEmpty);
      expect(find.text('Charlie'), findsNothing);
      expect(find.text('Deleted 1 song.'), findsOneWidget);
    },
  );

  testWidgets('Rename changes the file name and says titles are separate', (
    tester,
  ) async {
    await start(tester, () => const AudioWorkspaceScreen());
    // A title edited in PORTA is a title tag: the list keeps showing it.
    await audio.store.setOverride(
      songs[0].reference,
      const AudioTags(title: 'Alpha'),
    );
    audio.loadedLibrary!.refreshOverrides();
    await tester.pump(const Duration(milliseconds: 400));
    await openSongMenu(tester, 'Alpha');
    await reveal(tester, 'Rename file');
    await tester.tap(find.text('Rename file'));
    await tester.pumpAndSettle();
    // The whole name shows; typing replaces only what is before the extension.
    final field = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(field.text, 'Alpha.mp3');
    expect(field.selection.textInside(field.text), 'Alpha');
    await tester.enterText(find.byType(TextField), 'Zulu');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await io(tester);
    expect(exists(songs[0]), isFalse);
    expect(File('${root.path}/Music/Zulu.mp3').existsSync(), isTrue);
    expect(
      find.textContaining('Title, artist and album are unchanged'),
      findsOneWidget,
    );
  });

  testWidgets(
    'a song listed by its file name shows the new name after Rename',
    (tester) async {
      await start(tester, () => const AudioWorkspaceScreen());
      // Nothing in the test files carries a title tag, so Bravo is listed by
      // its file name.
      await openSongMenu(tester, 'Bravo');
      await reveal(tester, 'Rename file');
      await tester.tap(find.text('Rename file'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Yankee');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await io(tester);
      expect(find.text('Renamed to Yankee.mp3.'), findsOneWidget);
      expect(find.text('Yankee'), findsOneWidget);
      expect(find.text('Bravo'), findsNothing);
    },
  );

  /// Adds a song that lives in a second music folder, so there is somewhere
  /// to copy or move to.
  Future<String> addSecondFolder(WidgetTester tester) async {
    final other = '${root.path}/Gospel';
    songs.add(
      (await tester.runAsync(() async {
        final directory = Directory(other)..createSync();
        final file = File('${directory.path}/Delta.mp3')
          ..writeAsBytesSync(List.filled(2048, 1));
        return AudioTrack(
          reference: file.absolute.uri,
          details: FileDetails(name: 'Delta.mp3', byteLength: 2048),
          folder: directory.path,
          tags: const AudioTags(title: 'Delta', artist: 'The Band'),
        );
      }))!,
    );
    await tester.runAsync(() => audio.loadedLibrary!.reload());
    await io(tester);
    return other;
  }

  testWidgets('Move to puts the song in another folder and says so', (
    tester,
  ) async {
    await start(tester, () => const AudioWorkspaceScreen());
    final other = await addSecondFolder(tester);
    await openSongMenu(tester, 'Bravo');
    await reveal(tester, 'Move to…');
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('destination-$other')), findsOneWidget);
    expect(
      find.byKey(ValueKey('destination-${root.path}/Music')),
      findsNothing,
      reason: 'the song is already there',
    );
    await tester.tap(find.byKey(ValueKey('destination-$other')));
    await io(tester);
    expect(exists(songs[1]), isFalse);
    expect(File('$other/Bravo.mp3').existsSync(), isTrue);
    expect(find.text('Moved to Gospel.'), findsOneWidget);
  });

  testWidgets('Copy to keeps the original', (tester) async {
    await start(tester, () => const AudioWorkspaceScreen());
    final other = await addSecondFolder(tester);
    await openSongMenu(tester, 'Charlie');
    await reveal(tester, 'Copy to…');
    await tester.tap(find.text('Copy to…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('destination-$other')));
    await io(tester);
    expect(exists(songs[2]), isTrue);
    expect(File('$other/Charlie.mp3').existsSync(), isTrue);
    expect(find.text('Copied to Gospel.'), findsOneWidget);
    // A song moved to another folder is listed there at once, before the
    // library has been read again.
    final listed = audio.loadedLibrary!.moveNow(
      songs[2].reference,
      Uri.file('$other/Charlie.mp3'),
    );
    expect(listed!.folder, other);
  });

  testWidgets('the Now Playing menu can move a song after its sheet has gone', (
    tester,
  ) async {
    late BuildContext host;
    await start(
      tester,
      () => Scaffold(
        body: Builder(
          builder: (context) {
            host = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final other = await addSecondFolder(tester);
    unawaited(
      showModalBottomSheet<void>(
        context: host,
        isScrollControlled: true,
        builder: (sheet) => MoreOptionsSheet(
          audio: audio,
          track: songs[1],
          host: host,
          onClose: () => Navigator.of(sheet).pop(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await reveal(tester, 'Move to…');
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('destination-$other')));
    await io(tester);
    expect(exists(songs[1]), isFalse);
    expect(File('$other/Bravo.mp3').existsSync(), isTrue);
  });

  testWidgets('selecting songs offers Delete… for all of them', (tester) async {
    await start(tester, () => const AudioWorkspaceScreen());
    await tester.longPress(find.text('Alpha'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bravo'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    // Back is held for the selection, so it does not also scroll the list.
    expect(
      find.byWidgetPredicate((w) => w is BackHold && w.active),
      findsOneWidget,
    );
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    await reveal(tester, 'Delete…');
    await tester.tap(find.text('Delete…'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 2 songs?'), findsOneWidget);
    await tester.tap(find.text('Move to bin'));
    await io(tester);
    expect(
      audio.bin.items.map((i) => i.name),
      containsAll(['Alpha.mp3', 'Bravo.mp3']),
    );
    expect(exists(songs[2]), isTrue);
    expect(find.text('Moved 2 songs to the bin.'), findsOneWidget);
  });

  group('the Bin screen', () {
    Future<void> binTwo(WidgetTester tester) async {
      await start(tester, () => BinScreen(bin: audio.bin));
      await tester.runAsync(() async {
        for (final song in songs.take(2)) {
          await audio.bin.moveIn(
            song.reference,
            title: song.tags.title,
            artist: song.tags.artist,
          );
        }
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('lists what was deleted and restores one song', (tester) async {
      await binTwo(tester);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('30 days left'), findsOneWidget);
      expect(exists(songs[0]), isFalse);

      await tester.tap(find.byTooltip('Restore Alpha'));
      await io(tester);
      expect(exists(songs[0]), isTrue);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Bravo'), findsOneWidget);
    });

    testWidgets('removes one song for good only after a yes', (tester) async {
      await binTwo(tester);
      await tester.tap(find.byTooltip('Delete Bravo for good'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(audio.bin.items, hasLength(2));

      await tester.tap(find.byTooltip('Delete Bravo for good'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for good'));
      await io(tester);
      expect(audio.bin.items.single.name, 'Alpha.mp3');
      expect(exists(songs[1]), isFalse);
    });

    testWidgets('Empty bin removes everything and shows the empty message', (
      tester,
    ) async {
      await binTwo(tester);
      await tester.tap(find.text('Empty bin'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Empty bin'));
      await io(tester);
      expect(audio.bin.items, isEmpty);
      expect(find.textContaining('The bin is empty'), findsWidgets);
      expect(exists(songs[0]), isFalse);
      expect(exists(songs[1]), isFalse);
    });
  });

  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    group('in landscape at ${size.width.round()}x${size.height.round()}', () {
      testWidgets('the delete question and the bin fit and work', (
        tester,
      ) async {
        await start(tester, () => const AudioWorkspaceScreen(), size: size);
        await tester.tap(find.byTooltip('More options for Alpha'));
        await tester.pumpAndSettle();
        await reveal(tester, 'Delete…');
        await tester.tap(find.text('Delete…'));
        await tester.pumpAndSettle();
        expect(find.text('Delete this song?'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Move to bin'));
        await io(tester);
        expect(audio.bin.items.single.name, 'Alpha.mp3');

        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(openBin(navigator.context, audio.bin));
        await tester.pumpAndSettle();
        expect(find.text('Bin'), findsWidgets);
        expect(find.byTooltip('Restore Alpha.mp3'), findsOneWidget);
        expect(find.text('Empty bin'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Restore Alpha.mp3'));
        await io(tester);
        expect(exists(songs[0]), isTrue);
      });
    });
  }
}
