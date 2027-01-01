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
import 'package:porta/features/audio/presentation/audio_common.dart';
import 'package:porta/features/audio/presentation/audio_folders_screen.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/bin/bin_item.dart';
import 'package:porta/features/bin/bin_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/folder_card.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack _song(
  String folder,
  String title, {
  String volume = 'Internal',
  int? bytes,
  bool artwork = false,
}) => AudioTrack(
  reference: Uri.file('$folder/$title.mp3'),
  details: FileDetails(name: '$title.mp3', byteLength: bytes),
  folder: folder,
  volume: volume,
  duration: const Duration(minutes: 3),
  tags: AudioTags(title: title, artist: 'Band', hasArtwork: artwork),
);

AudioTrack _saved(String title) => AudioTrack(
  reference: Uri.parse('content://picked/$title'),
  details: FileDetails(name: '$title.mp3'),
  duration: const Duration(minutes: 3),
  tags: AudioTags(title: title, artist: 'Band'),
);

Future<AudioServices> _open(
  WidgetTester tester,
  List<AudioTrack> tracks, {
  Size size = const Size(412, 915),
  AudioServices? reuse,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final store = AudioStore();
  await store.addMusicFolder('/music');
  final audio =
      reuse ??
      AudioServices(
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
    store: audio.store,
    library: LocalLibrary(),
    source: AudioLibrarySource.musicFolders,
    // The library reads each file again; songs under `Art` have a picture.
    readTags: (path, {artwork = false}) async => path.contains('/Art/')
        ? const ParsedAudio(AudioTags(hasArtwork: true))
        : ParsedAudio.empty,
    folderExists: (folder) async => true,
    listFolder: (folder) => Stream.fromIterable(tracks),
  );
  audio.useLibrary(library);
  await library.reload();
  await tester.pumpWidget(
    AudioScope(
      services: audio,
      child: MaterialApp(
        theme: portaTheme(Brightness.light),
        home: const AudioWorkspaceScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await _pick(tester, 'Folders');
  return audio;
}

/// Opens a tab of the strip the way a person would, scrolling it into reach.
Future<void> _pick(WidgetTester tester, String name) async {
  final tab = find.widgetWithText(Tab, name);
  await tester.ensureVisible(tab);
  await tester.pumpAndSettle();
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

/// The strip of folder names on the open folder screen, in order.
List<String?> _strip(WidgetTester tester) => [
  for (final tab in tester.widgetList<Tab>(
    find.descendant(of: find.byType(TabBar), matching: find.byType(Tab)),
  ))
    (tab.child as Row).children.whereType<Text>().single.data,
];

Future<void> _openFolder(WidgetTester tester, String name) async {
  final card = find.text(name).first;
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
  await tester.tap(card);
  await tester.pumpAndSettle();
}

void main() {
  final catalogue = [
    _song('/storage/emulated/0/Music/Gospel', 'Amazing'),
    _song('/storage/emulated/0/Music/Gospel', 'Blessed'),
    _song('/storage/emulated/0/Music/Catholic', 'Credo'),
    _song('/storage/emulated/0/Music/East Side', 'Dawn'),
    _saved('Only in PORTA'),
  ];

  testWidgets('the tab lists the folders first, each in a card of its own '
      'with room between them', (tester) async {
    await _open(tester, catalogue);
    expect(find.byType(AudioFoldersScreen), findsNothing);
    final cards = [
      for (final name in ['Catholic', 'East Side', 'Gospel'])
        tester.getRect(
          // The card's own surface, without the margin around it.
          find
              .ancestor(of: find.text(name), matching: find.byType(Material))
              .first,
        ),
    ];
    for (var i = 1; i < cards.length; i++) {
      expect(
        cards[i].top - cards[i - 1].bottom,
        greaterThanOrEqualTo(6),
        reason: 'the cards do not touch',
      );
    }
    expect(find.text('Credo'), findsNothing, reason: 'no songs on the list');
  });

  testWidgets('choosing a folder opens it, with the others in a strip', (
    tester,
  ) async {
    await _open(tester, catalogue);
    await _openFolder(tester, 'East Side');
    expect(find.byType(AudioFoldersScreen), findsOneWidget);
    expect(_strip(tester), [
      'Catholic',
      'East Side',
      'Gospel',
      'Saved in PORTA',
    ]);
    expect(find.text('Dawn'), findsOneWidget, reason: 'the chosen folder');
    expect(find.text('Credo'), findsNothing);
  });

  testWidgets('swiping sideways, or tapping a name, changes folder', (
    tester,
  ) async {
    await _open(tester, catalogue);
    await _openFolder(tester, 'Catholic');
    expect(find.text('Credo'), findsOneWidget);
    await tester.drag(find.text('Credo'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Dawn'), findsOneWidget);
    expect(find.text('Credo'), findsNothing);
    await tester.drag(find.text('Dawn'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Amazing'), findsOneWidget);
    expect(find.text('Blessed'), findsOneWidget);
    await _pick(tester, 'Catholic');
    expect(find.text('Credo'), findsOneWidget);
    // Back goes to the list, not to the previous folder.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AudioFoldersScreen), findsNothing);
    expect(find.text('Gospel'), findsWidgets);
  });

  testWidgets('songs kept only in PORTA open on a page of their own, last', (
    tester,
  ) async {
    await _open(tester, catalogue);
    await _openFolder(tester, 'Saved tracks');
    expect(find.text('Only in PORTA'), findsOneWidget);
    expect(_strip(tester).last, 'Saved in PORTA');
  });

  testWidgets('two folders with one name say which storage they are on', (
    tester,
  ) async {
    await _open(tester, [
      _song('/storage/emulated/0/Music/Mix', 'One'),
      _song('/storage/1234-5678/Music/Mix', 'Two', volume: 'SD card'),
    ]);
    await _openFolder(tester, 'Mix');
    final names = _strip(tester);
    expect(names.first, 'Mix (Internal storage)');
    expect(names.last, startsWith('Mix (SD card'));
  });

  testWidgets('a scan while a folder is open keeps that folder', (
    tester,
  ) async {
    final audio = await _open(tester, catalogue);
    await _openFolder(tester, 'East Side');
    await audio.loadedLibrary!.reload();
    await tester.pumpAndSettle();
    expect(find.text('Dawn'), findsOneWidget, reason: 'stayed on East Side');
  });

  testWidgets('the open folder can be added to the queue', (tester) async {
    final audio = await _open(tester, catalogue);
    await _openFolder(tester, 'Gospel');
    await tester.tap(find.byTooltip('Add folder to queue'));
    await tester.pumpAndSettle();
    expect(find.text('Added to queue.'), findsOneWidget);
    expect(audio.controller.queue.length, 2);
  });

  testWidgets('a Bin chip on the Audio screen leads to the bin, once something '
      'is in it', (tester) async {
    final audio = await _open(tester, catalogue);
    await tester.drag(find.byType(TabBarView).first, const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bin ('), findsNothing, reason: 'empty bin');
    await tester.runAsync(
      () => audio.bin.adopt([
        BinItem(
          original: Uri.file('/music/Gone.mp3'),
          stored: Uri.file('/music/.porta-bin/.1-Gone.mp3'),
          name: 'Gone.mp3',
          deletedAt: DateTime.now(),
          title: 'Gone',
        ),
      ]),
    );
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(ActionChip, 'Bin (1)');
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.byType(BinScreen), findsOneWidget);
    expect(find.text('Gone'), findsOneWidget);
  });

  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    testWidgets(
      'at ${size.width.round()}x${size.height.round()} a folder opens and the folders still swipe',
      (tester) async {
        await _open(tester, catalogue, size: size);
        await _openFolder(tester, 'Catholic');
        expect(find.text('Credo'), findsOneWidget);
        await tester.drag(find.text('Credo'), Offset(-size.width * 0.8, 0));
        await tester.pumpAndSettle();
        expect(find.text('Dawn'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a folder card shows artwork, count and size', (tester) async {
    await _open(tester, [
      _song('/storage/emulated/0/Music/Art', 'A', bytes: 1024, artwork: true),
      _song('/storage/emulated/0/Music/Art', 'B', bytes: 1024),
      _song('/storage/emulated/0/Music/Plain', 'C'),
    ]);
    Finder card(String name) => find.widgetWithText(FolderCard, name);
    expect(
      find.descendant(
        of: card('Art'),
        matching: find.text('2 tracks · 2.0 KB'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card('Art'), matching: find.byType(AudioArtwork)),
      findsOneWidget,
    );
    // No size where it is not known, and the folder icon with no picture.
    expect(
      find.descendant(of: card('Plain'), matching: find.text('1 track')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card('Plain'), matching: find.byType(AudioArtwork)),
      findsNothing,
    );
  });
}
