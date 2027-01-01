import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/presentation/audio_common.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/haven/haven.dart';
import 'package:porta/features/haven/haven_lock.dart';
import 'package:porta/features/haven/haven_scope.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/images/image_viewer_screen.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/settings/privacy_screen.dart';
import 'package:porta/features/settings/settings_host.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/video_list_view.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_haven_files.dart';
import 'support/fake_haven_keys.dart';

/// "Move to Haven" in the menus of each kind of file.
void main() {
  late FakeHavenFiles files;
  late HavenLock lock;

  Future<void> show(
    WidgetTester tester,
    void Function(BuildContext context, LocalLibrary library) open, {
    required bool offered,
  }) async {
    tester.view
      ..physicalSize = const Size(412, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    files = FakeHavenFiles();
    lock = HavenLock(keys: FakeHavenKeys());
    await lock.begin('493817');
    await lock.confirmCode('EE01');
    lock.lock();
    final library = LocalLibrary();
    final audio = AudioServices.inMemory()..library(library: library);
    final video = VideoServices.inMemory()..library(library: library);
    final documents = DocumentServices.inMemory()..library(library: library);
    await tester.pumpWidget(
      HavenScope(
        haven: offered ? Haven(lock: lock, files: files) : null,
        child: AudioScope(
          services: audio,
          child: VideoScope(
            services: video,
            child: DocumentScope(
              services: documents,
              child: ImageScope(
                services: ImageServices.inMemory(),
                child: MaterialApp(
                  key: ValueKey(offered),
                  theme: portaTheme(Brightness.dark),
                  home: Builder(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => open(context, library),
                        child: const Text('go'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  final menus = <String, void Function(BuildContext context)>{
    'song.mp3': (context) => showTrackActions(
      context,
      AudioTrack(
        reference: Uri.file('/m/song.mp3'),
        details: const FileDetails(name: 'song.mp3'),
      ),
    ),
    'film.mp4': (context) => showVideoActions(
      context,
      VideoItem(
        reference: Uri.file('/m/film.mp4'),
        details: const FileDetails(name: 'film.mp4'),
      ),
    ),
    'paper.pdf': (context) => showDocumentActions(
      context,
      DocumentItem(
        reference: Uri.file('/m/paper.pdf'),
        details: const FileDetails(name: 'paper.pdf'),
      ),
      onOpen: (_) {},
    ),
  };

  for (final MapEntry(key: name, value: open) in menus.entries) {
    testWidgets('the menu of $name moves it to Haven', (tester) async {
      await show(tester, (context, _) => open(context), offered: false);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Move to Haven'), findsNothing);

      await show(tester, (context, _) => open(context), offered: true);
      await tester.tap(find.text('Move to Haven'));
      await tester.pumpAndSettle();
      expect(find.text('Move to Haven?'), findsOneWidget);
      expect(find.textContaining(name), findsWidgets);
      await tester.tap(find.widgetWithText(FilledButton, 'Move to Haven'));
      await tester.pumpAndSettle();
      expect(files.kept, isEmpty, reason: 'the PIN comes first');
      for (final digit in '493817'.split('')) {
        await tester.tap(find.widgetWithText(TextButton, digit));
        await tester.pump();
      }
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(files.kept.single.name, name);
      expect(lock.isOpen, isFalse);
    });
  }

  testWidgets('the picture viewer moves a file to Haven and goes on', (
    tester,
  ) async {
    var changed = 0;
    void open(BuildContext context, LocalLibrary _) =>
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => ImageViewerScreen.browse(
              gallery: ImageGallery([
                for (final name in ['one.jpg', 'two.jpg'])
                  LibraryFile(Uri.file('/m/$name'), FileDetails(name: name)),
              ], 0),
              // Pages without a disk, which a widget test cannot wait for.
              otherPage: (
                file, {
                required current,
                required controls,
                required onTap,
              }) => const SizedBox.expand(),
              onDeleted: () => changed++,
            ),
          ),
        );
    await show(tester, open, offered: false);
    expect(find.textContaining('1 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Copy to…'), findsOneWidget);
    expect(find.text('Move to Haven'), findsNothing);

    await show(tester, open, offered: true);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to Haven'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Move to Haven'));
    await tester.pumpAndSettle();
    expect(files.kept, isEmpty, reason: 'the PIN comes first');
    for (final digit in '493817'.split('')) {
      await tester.tap(find.widgetWithText(TextButton, digit));
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Open'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(files.kept.single.name, 'one.jpg');
    expect(lock.isOpen, isFalse);
    expect(changed, 1);
    expect(find.byType(ImageViewerScreen), findsOneWidget);
    expect(find.text('two.jpg'), findsOneWidget);
    expect(find.text('one.jpg'), findsNothing);
  });

  testWidgets('Privacy & data explains Haven only where it exists', (
    tester,
  ) async {
    for (final offered in [false, true]) {
      await show(
        tester,
        (context, library) => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => PrivacyScreen(host: SettingsHost(library: library)),
          ),
        ),
        offered: offered,
      );
      expect(find.text('History & data'), findsOneWidget);
      expect(
        find.textContaining('They are not encrypted'),
        offered ? findsOneWidget : findsNothing,
      );
    }
  });
}
