import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/presentation/audio_common.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/files/file_details.dart';

final _document = DocumentItem(
  reference: Uri.file('/docs/notes.txt'),
  details: const FileDetails(name: 'notes.txt', byteLength: 3),
  folder: '/docs',
);

final _track = AudioTrack(
  reference: Uri.file('/music/song.mp3'),
  details: const FileDetails(name: 'song.mp3'),
  folder: '/music',
  tags: const AudioTags(title: 'Song'),
);

void main() {
  Future<int> rightClicks(
    WidgetTester tester,
    Widget Function(VoidCallback menu) tile,
  ) async {
    final audio = AudioServices.inMemory();
    final documents = DocumentServices.inMemory();
    addTearDown(documents.dispose);
    var menus = 0;
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: DocumentScope(
          services: documents,
          child: MaterialApp(home: Scaffold(body: tile(() => menus++))),
        ),
      ),
    );
    await tester.tapAt(
      tester.getTopLeft(find.byType(Scaffold)) + const Offset(120, 30),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    return menus;
  }

  testWidgets('a right-click opens a song’s menu', (tester) async {
    expect(
      await rightClicks(
        tester,
        (menu) => TrackTile(track: _track, onTap: () {}, onMenu: menu),
      ),
      1,
    );
  });

  testWidgets('a right-click opens a document’s menu', (tester) async {
    expect(
      await rightClicks(
        tester,
        (menu) => DocumentTile(item: _document, onTap: () {}, onMore: menu),
      ),
      1,
    );
  });

  testWidgets('a right-click opens a document card’s menu', (tester) async {
    expect(
      await rightClicks(
        tester,
        (menu) => SizedBox(
          width: 240,
          height: 220,
          child: DocumentGridTile(item: _document, onTap: () {}, onMore: menu),
        ),
      ),
      1,
    );
  });

  testWidgets('while picking, a right-click opens no menu', (tester) async {
    expect(
      await rightClicks(
        tester,
        (menu) => DocumentTile(
          item: _document,
          selecting: true,
          onTap: () {},
          onMore: menu,
        ),
      ),
      0,
    );
  });
}
