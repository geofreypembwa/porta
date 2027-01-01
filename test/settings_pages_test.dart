import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/app_info.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/presentation/audio_settings_screen.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/presentation/document_settings_screen.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/settings/settings_host.dart';
import 'package:porta/features/settings/settings_screen.dart';
import 'package:porta/features/video/presentation/video_settings_screen.dart';
import 'package:porta/features/video/video_services.dart';
import 'package:porta/shared/settings_heading.dart';

/// A page tall enough to hold all of its rows at once.
void tall(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(412, 6000);
  addTearDown(tester.view.reset);
}

/// The main headings of the page, from the top.
List<String> headings(WidgetTester tester) => [
  for (final heading in tester.widgetList<SettingsHeading>(
    find.byType(SettingsHeading),
  ))
    if (!heading.minor) heading.text,
];

void main() {
  final audio = AudioServices.inMemory();
  final video = VideoServices.inMemory();
  final documents = DocumentServices.inMemory();
  final images = ImageServices.inMemory();

  Future<void> show(WidgetTester tester, Widget page) async {
    tall(tester);
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: VideoScope(
          services: video,
          child: DocumentScope(
            services: documents,
            child: ImageScope(
              services: images,
              child: MaterialApp(home: page),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('every kind of file has its settings in the same order', (
    tester,
  ) async {
    await show(tester, const AudioSettingsScreen());
    expect(headings(tester), ['Playing', 'Display', 'Library', 'History']);
    await show(tester, const VideoSettingsScreen());
    expect(headings(tester), ['Playing', 'Display', 'Library', 'History']);
    await show(tester, const DocumentSettingsScreen());
    expect(headings(tester), [
      'Reading',
      'Display',
      'Library',
      'History',
      'What PORTA can show',
    ]);
  });

  /// Titles of the page that clears, from the one link on a settings page.
  Future<void> follow(WidgetTester tester, Widget page) async {
    await show(tester, page);
    expect(find.textContaining('Clear '), findsWidgets);
    await tester.tap(find.byKey(const Key('clear-history')));
    await tester.pumpAndSettle();
  }

  testWidgets('each page links to clearing its own history and no other', (
    tester,
  ) async {
    await follow(tester, const AudioSettingsScreen());
    expect(find.text('Audio history and data'), findsOneWidget);
    for (final title in [
      'Clear listening history',
      'Clear play counts',
      'Clear history and statistics',
      'Clear saved positions',
      'Clear search history',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(find.text('Clear watch history'), findsNothing);
    expect(find.text('Clear recent files'), findsNothing);
    expect(find.text('Reset Browse view'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await follow(tester, const VideoSettingsScreen());
    expect(find.text('Video history and data'), findsOneWidget);
    expect(find.text('Clear watch history'), findsOneWidget);
    expect(find.text('Clear search history'), findsOneWidget);
    expect(find.text('Clear listening history'), findsNothing);
    expect(find.text('Clear Recently opened'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await follow(tester, const DocumentSettingsScreen());
    expect(find.text('Documents history and data'), findsOneWidget);
    expect(find.text('Clear document bookmarks'), findsOneWidget);
    expect(find.text('Clear watch history'), findsNothing);
    expect(find.text('Clear search history'), findsNothing);
  });

  testWidgets('History & data has the recent files switch and everything', (
    tester,
  ) async {
    tall(tester);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History & data'));
    await tester.pumpAndSettle();
    for (final title in [
      'Clear listening history',
      'Clear watch history',
      'Clear Recently opened',
      'Reset Browse view',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    // One combined search entry here, not one for each kind.
    expect(find.text('Clear search history'), findsOneWidget);
    final keep = find.widgetWithText(SwitchListTile, 'Keep recent files');
    expect(tester.widget<SwitchListTile>(keep).value, isTrue);
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(keep).value, isFalse);
  });

  Future<void> openSettings(WidgetTester tester) async {
    tall(tester);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open settings'));
    await tester.pumpAndSettle();
  }

  testWidgets('Appearance changes the theme and says which', (tester) async {
    await openSettings(tester);
    expect(find.text('Theme: Follow system'), findsOneWidget);
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Theme: Dark'), findsOneWidget);
  });

  testWidgets('the main page keeps to short rows in four groups', (
    tester,
  ) async {
    await openSettings(tester);
    double top(Finder what) => tester.getTopLeft(what).dy;

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('Search settings'),
      ),
      findsOneWidget,
    );
    for (final gone in ['Search', 'Bin', 'Files', 'Connections']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    expect(
      top(find.text('Library & storage')),
      lessThan(top(find.text('Media'))),
    );
    expect(
      top(find.text('Online features')),
      greaterThan(top(find.text('Privacy'))),
    );
    expect(
      top(find.text('Supported formats')),
      greaterThan(top(find.text('About'))),
    );
    String? line(String title) {
      final row = find.widgetWithText(ListTile, title);
      return (tester.widget<ListTile>(row).subtitle as Text?)?.data;
    }

    expect(line('History & data'), isNull);
    expect(line('App updates'), 'Version $portaVersion');
    expect(line('Online features'), 'Off');
    expect(line('Library & storage'), isNull);
  });

  testWidgets('search still finds the Bin', (tester) async {
    await openSettings(tester);
    await tester.tap(find.byTooltip('Search settings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bin');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Bin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The bin is empty'), findsOneWidget);
  });

  testWidgets('Library & storage says whether PORTA can see all files', (
    tester,
  ) async {
    const channel = MethodChannel('test/settings-access');
    final messenger = tester.binding.defaultBinaryMessenger;
    var access = 'limited';
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'access': access},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceLibrary(android: true, channel: channel);
    addTearDown(device.dispose);
    await device.sync();
    tall(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: PortaSettingsScreen(
          host: SettingsHost(library: LocalLibrary(), device: device),
        ),
      ),
    );
    expect(find.text('Cannot see all files'), findsOneWidget);
    access = 'granted';
    await device.sync();
    await tester.pump();
    expect(find.text('Can see all files'), findsOneWidget);
    expect(find.text('Cannot see all files'), findsNothing);
  });
}
