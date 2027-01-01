import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/online/presentation/stream_screen.dart';
import 'package:porta/features/online/stream_address.dart';
import 'package:porta/features/online/stream_player.dart';

class _FakeSession extends StreamSession {
  _FakeSession(this.address);

  final Uri address;
  bool opened = false;
  bool disposed = false;

  @override
  StreamStatus status = StreamStatus.connecting;
  @override
  bool playing = false;
  @override
  Widget get picture => const SizedBox.expand();

  void becomes(StreamStatus next) {
    status = next;
    playing = next == StreamStatus.ready;
    notifyListeners();
  }

  @override
  Future<void> open() async => opened = true;
  @override
  Future<void> play() async {
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    playing = false;
    notifyListeners();
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

void main() {
  test('only whole web and stream addresses are taken', () {
    for (final typed in [
      'http://example.org/radio',
      ' https://example.org/live.m3u8 ',
      'RTSP://camera:secret@192.168.1.20:554/one',
      'rtmp://example.org/app/key',
      'srt://192.168.1.4:9000',
    ]) {
      expect(streamAddress(typed), isNotNull, reason: typed);
    }
    for (final typed in [
      '',
      'example.org',
      '/sdcard/Music/song.mp3',
      'file:///sdcard/Music/song.mp3',
      'content://media/external/file/1',
      'fd://3',
      'pipe:0',
      'data:text/plain,hello',
      'concat:/a|/b',
      'edl://x',
      'smb://nas/share/film.mkv',
      'ftp://example.org/film.mkv',
      'http://',
      'https:///nothing',
      'http://example.org/two words',
      'http://example.org/line\nbreak',
      'http://example.org/${'a' * 2048}',
    ]) {
      expect(streamAddress(typed), isNull, reason: typed);
    }
  });

  test('the stream player can read no file on the device', () {
    for (final protocol in ['file', 'fd', 'pipe', 'data', 'concat']) {
      expect(streamProtocols, isNot(contains(protocol)));
    }
  });

  group('the screen', () {
    late OnlineServices online;
    late List<_FakeSession> sessions;

    setUp(() {
      online = OnlineServices.inMemory();
      sessions = [];
    });
    tearDown(() => online.dispose());

    Future<void> start(WidgetTester tester) async {
      await tester.pumpWidget(
        OnlineScope(
          services: online,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => openStreamAddress(
                  context,
                  session: (address) {
                    final session = _FakeSession(address);
                    sessions.add(session);
                    return session;
                  },
                ),
                child: const Text('Go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
    }

    Future<void> allow() async {
      await online.store.setEnabled(true);
      await online.store.setFeature(OnlineFeature.streams, true);
    }

    Future<void> type(WidgetTester tester, String address) async {
      await tester.enterText(find.byKey(const Key('stream-address')), address);
      await tester.tap(find.text('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('only says it is off until it is switched on', (tester) async {
      await online.store.setEnabled(true);
      await start(tester);
      expect(find.text('Stream addresses are off'), findsOneWidget);
      expect(find.byKey(const Key('stream-address')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(online.store.featureOn(OnlineFeature.streams), isFalse);
      expect(sessions, isEmpty);
    });

    testWidgets('the master switch also has to be on', (tester) async {
      await online.store.setFeature(OnlineFeature.streams, true);
      await start(tester);
      expect(find.text('Stream addresses are off'), findsOneWidget);
    });

    testWidgets('refuses a file and plays a typed address', (tester) async {
      await allow();
      await start(tester);
      await type(tester, 'file:///sdcard/song.mp3');
      expect(find.textContaining('Type a whole address'), findsOneWidget);
      expect(sessions, isEmpty);

      await type(tester, 'https://user:secret@example.org/private/live');
      final session = sessions.single;
      expect(session.opened, isTrue);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      session.becomes(StreamStatus.ready);
      await tester.pump();
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      expect(session.playing, isFalse);

      // The list of what PORTA did names the server and nothing more.
      final entry = online.store.activity.single;
      expect(entry.host, 'example.org');
      expect(entry.ok, isTrue);
      expect(
        '${entry.host} ${entry.sent} ${entry.problem}',
        isNot(anyOf(contains('secret'), contains('private'))),
      );
      expect(find.textContaining('secret'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(session.disposed, isTrue);
    });

    testWidgets('takes a title and the switch it was opened under', (
      tester,
    ) async {
      await tester.pumpWidget(
        OnlineScope(
          services: online,
          child: MaterialApp(
            home: StreamScreen(
              address: Uri.parse('http://192.168.1.9/film'),
              title: 'A film',
              feature: OnlineFeature.homeNetwork,
              session: (address) {
                final session = _FakeSession(address);
                sessions.add(session);
                return session;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('A film'), findsOneWidget);
      expect(find.text('192.168.1.9'), findsNothing);
      sessions.single.becomes(StreamStatus.ready);
      await tester.pump();
      expect(online.store.activity.single.feature, OnlineFeature.homeNetwork);
    });

    testWidgets('says when an address cannot be played', (tester) async {
      await allow();
      await start(tester);
      await type(tester, 'http://example.org/gone');
      sessions.single.becomes(StreamStatus.failed);
      await tester.pump();
      expect(find.text('This address could not be played.'), findsOneWidget);
      expect(online.store.activity.single.ok, isFalse);
    });
  });
}
