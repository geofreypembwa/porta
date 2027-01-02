import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/home_network/cast_session.dart';
import 'package:porta/features/home_network/dlna_renderer.dart';
import 'package:porta/features/home_network/presentation/cast_screen.dart';
import 'package:porta/features/online/cast_server.dart';
import 'package:porta/features/online/home_gate.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/online/online_store.dart';
import 'package:xml/xml.dart';

import 'support/fake_home.dart';
import 'support/test_file_access.dart';

final _tvAddress = InternetAddress('192.168.1.30');
final _tv = Renderer(
  name: 'Lounge TV',
  control: Uri.parse('http://192.168.1.30:9197/av'),
  connection: Uri.parse('http://192.168.1.30:9197/cm'),
);

const _description = '''
<root><device><friendlyName>Lounge TV</friendlyName><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
<controlURL>/av</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>
<controlURL>/cm</controlURL></service>
</serviceList></device></root>''';

/// A TV from a script, and a server that only remembers what was asked of it.
class _Tv {
  _Tv() {
    home.answer = _answer;
  }

  final home = _SlowHome();
  Completer<void>? holdServer;
  final actions = <String>[];
  final bodies = <String, String>{};
  var sink = 'http-get:*:video/mp4:*';
  var state = 'PLAYING';
  var at = '0:00:10';
  var silent = false;
  final failing = <String>{};
  final servers = <_Server>[];

  TransportResponse _answer(HomeSent request) {
    if (request.method == 'GET') return homeAnswer(_description);
    final action = request.headers['soapaction']!
        .replaceAll('"', '')
        .split('#')
        .last;
    actions.add(action);
    bodies[action] = utf8.decode(request.body!);
    if (silent || failing.contains(action)) {
      return homeAnswer('', status: 500);
    }
    return homeAnswer(switch (action) {
      'GetProtocolInfo' => '<r><Sink>$sink</Sink></r>',
      'GetTransportInfo' =>
        '<r><CurrentTransportState>$state</CurrentTransportState></r>',
      'GetPositionInfo' =>
        '<r><RelTime>$at</RelTime><TrackDuration>0:01:40</TrackDuration></r>',
      _ => '<r/>',
    });
  }

  Future<CastServer> serve({
    required InternetAddress bind,
    required InternetAddress only,
    required CastFile file,
  }) async {
    final server = _Server(bind, only);
    servers.add(server);
    await holdServer?.future;
    return server;
  }

  Future<HomeGate> gate({bool on = true, OnlineStore? store}) async {
    final kept = store ?? OnlineStore();
    await kept.setEnabled(true);
    await kept.setFeature(OnlineFeature.homeNetwork, on);
    return HomeGate(store: kept, transport: home, startServer: serve);
  }
}

/// Holds one kind of request back until the test lets it go.
class _SlowHome extends FakeHome {
  String? slow;
  final let = Completer<void>();

  @override
  Future<TransportResponse> send(
    InternetAddress address,
    Uri uri, {
    required String method,
    required Map<String, String> headers,
    required List<int>? body,
    required Duration timeout,
    required int maxBytes,
  }) async {
    final held = slow != null && '${headers['soapaction']}'.contains(slow!);
    final answer = await super.send(
      address,
      uri,
      method: method,
      headers: headers,
      body: body,
      timeout: timeout,
      maxBytes: maxBytes,
    );
    if (held) await let.future;
    return answer;
  }
}

class _Server implements CastServer {
  _Server(this.bind, this.only);

  final InternetAddress bind;
  final InternetAddress only;
  var closed = false;

  @override
  Uri get url => Uri.parse('http://${bind.address}:5000/secret');

  @override
  Future<void> close() async => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CastFile _bytes([int length = 10]) => CastFile(
  length: length,
  type: 'video/mp4',
  read: (start, end) => Stream.value([for (var i = start; i < end; i++) i]),
);

Matcher _fails(OnlineProblem problem) =>
    throwsA(isA<OnlineFailure>().having((f) => f.problem, 'problem', problem));

class _Real extends HttpOverrides {}

/// A picked file that is really a file, as a computer hands one over.
class _OnDisk extends LocalFileAccess {
  const _OnDisk(super.path);
}

void main() {
  group('the server', () {
    final here = InternetAddress.loopbackIPv4;

    Future<(int, HttpHeaders, List<int>)> get(
      Uri url, {
      String method = 'GET',
      String? range,
    }) async {
      // A real client: the test binding fakes the usual one.
      final client = HttpOverrides.runWithHttpOverrides(HttpClient.new, _Real())
        ..findProxy = (_) => 'DIRECT';
      try {
        final request = await client.openUrl(method, url);
        if (range != null) request.headers.set('range', range);
        final response = await request.close();
        return (
          response.statusCode,
          response.headers,
          [await for (final chunk in response) ...chunk],
        );
      } finally {
        client.close(force: true);
      }
    }

    Future<CastServer> start({InternetAddress? only}) async {
      final server = await CastServer.start(
        bind: here,
        only: only ?? here,
        file: _bytes(),
      );
      addTearDown(server.close);
      return server;
    }

    test('hands over the file, whole or in part', () async {
      final server = await start();
      expect(server.url.path, matches(RegExp(r'^/[0-9a-f]{32}$')));

      var (status, headers, body) = await get(server.url);
      expect(status, 200);
      expect(body, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
      expect(headers.value('content-type'), 'video/mp4');
      expect(headers.value('accept-ranges'), 'bytes');
      expect(headers.value('server'), isNull);
      expect(headers.value('content-disposition'), isNull);

      (status, headers, body) = await get(server.url, range: 'bytes=3-5');
      expect(status, 206);
      expect(body, [3, 4, 5]);
      expect(headers.value('content-range'), 'bytes 3-5/10');

      (status, headers, body) = await get(server.url, range: 'bytes=10-');
      expect(status, 416);
      expect(headers.value('content-range'), 'bytes */10');

      (status, headers, body) = await get(server.url, method: 'HEAD');
      expect(status, 200);
      expect(headers.contentLength, 10);
      expect(body, isEmpty);
    });

    test('gives nothing at another address or to another method', () async {
      final server = await start();
      for (final url in [
        server.url.replace(path: '/'),
        server.url.replace(path: '${server.url.path}0'),
      ]) {
        final (status, _, body) = await get(url);
        expect(status, 404, reason: '$url');
        expect(body, isEmpty);
      }
      final (status, _, body) = await get(server.url, method: 'POST');
      expect(status, 405);
      expect(body, isEmpty);
    });

    test('answers only the chosen device', () async {
      final server = await start(only: _tvAddress);
      final (status, _, body) = await get(server.url);
      expect(status, 404);
      expect(body, isEmpty);
    });

    test('is gone once closed', () async {
      final server = await start();
      final url = server.url;
      await server.close();
      await expectLater(get(url), throwsA(isA<SocketException>()));
    });

    test('reads a Range header', () {
      expect(parseRange(null, 10), (0, 10, false));
      expect(parseRange('bytes=0-', 10), (0, 10, true));
      expect(parseRange('bytes=2-99', 10), (2, 10, true));
      expect(parseRange('bytes=-3', 10), (7, 10, true));
      expect(parseRange('bytes=-30', 10), (0, 10, true));
      expect(parseRange('bytes=-0', 10), isNull);
      expect(parseRange('bytes=10-12', 10), isNull);
      // Not read: the whole file.
      expect(parseRange('bytes=0-1,4-5', 10), (0, 10, false));
      expect(parseRange('bytes=5-2', 10), (0, 10, false));
      expect(parseRange('items=0-1', 10), (0, 10, false));
    });
  });

  group('the gate', () {
    test('serves only a chosen TV at home, while switched on', () async {
      final tv = _Tv();
      final off = await tv.gate(on: false)
        ..choose(_tv.control);
      await expectLater(
        off.serve(_tv.control, _bytes()),
        _fails(OnlineProblem.disabled),
      );
      final gate = await tv.gate();
      await expectLater(
        gate.serve(_tv.control, _bytes()),
        _fails(OnlineProblem.blocked),
      );
      final away = Uri.parse('http://8.8.8.8/av');
      gate.choose(away);
      await expectLater(
        gate.serve(away, _bytes()),
        _fails(OnlineProblem.blocked),
      );
      expect(tv.servers, isEmpty);
    });

    test('on the network the TV is on, for that TV alone', () async {
      final tv = _Tv();
      tv.home.local = [
        InternetAddress('10.0.0.5'),
        InternetAddress('192.168.1.2'),
      ];
      final store = OnlineStore();
      final gate = await tv.gate(store: store)
        ..choose(_tv.control);
      await gate.serve(_tv.control, _bytes());
      expect(tv.servers.single.bind.address, '192.168.1.2');
      expect(tv.servers.single.only, _tvAddress);
      expect(store.activity.single.sent, 'the file you are casting');
    });
  });

  group('what a TV says', () {
    test('only its own addresses are used', () {
      final at = Uri.parse('http://192.168.1.30:9197/d.xml');
      final tv = parseRenderer(_description, at)!;
      expect('${tv.control}', 'http://192.168.1.30:9197/av');
      expect('${tv.connection}', 'http://192.168.1.30:9197/cm');
      expect(
        parseRenderer(
          _description.replaceAll('/av', 'http://192.168.1.99/av'),
          at,
        ),
        isNull,
      );
      expect(parseRenderer('<not xml', at), isNull);
    });

    test('what it plays', () {
      bool? accepts(String sink) =>
          parseAccepts('<r><Sink>$sink</Sink></r>', 'video/mp4');
      expect(accepts('http-get:*:video/mp4:*'), isTrue);
      expect(accepts('http-get:*:video/*:*'), isTrue);
      expect(accepts('http-get:*:audio/mpeg:*'), isFalse);
      expect(accepts(''), isNull);
    });

    test('the description carries a title only when given one', () {
      final url = Uri.parse('http://192.168.1.2:5000/secret');
      String title(String? given) => XmlDocument.parse(
        metadata(url, type: 'video/mp4', length: 10, title: given),
      ).findAllElements('dc:title').single.innerText;
      expect(title(null), 'PORTA');
      expect(title('A <b> & C'), 'A <b> & C');
    });
  });

  group('casting', () {
    var released = 0;
    setUp(() => released = 0);

    Future<CastSession> session(
      _Tv tv, {
      HomeGate? gate,
      String? title,
    }) async => CastSession(
      gate: gate ?? await tv.gate(),
      tv: _tv,
      file: OpenCastFile(_bytes(), () async => released++),
      title: title,
      every: const Duration(hours: 1),
    );

    test('loads, plays, goes to the place and follows the TV', () async {
      final tv = _Tv();
      final cast = await session(tv);
      await cast.start(from: const Duration(seconds: 42));
      expect(tv.actions, [
        'GetProtocolInfo',
        'SetAVTransportURI',
        'Play',
        'Seek',
      ]);
      expect(
        tv.bodies['SetAVTransportURI'],
        contains('http://192.168.1.2:5000/secret'),
      );
      expect(tv.bodies['Seek'], contains('<Target>0:00:42</Target>'));

      await cast.refresh();
      expect(cast.state, RendererState.playing);
      expect(cast.position, const Duration(seconds: 10));
      expect(cast.length, const Duration(seconds: 100));

      tv.actions.clear();
      await cast.playPause();
      expect(tv.actions.first, 'Pause');

      tv.actions.clear();
      await cast.stop();
      expect(tv.actions, ['Stop']);
      expect(tv.servers.single.closed, isTrue);
      expect(released, 1);
    });

    test('ends when the TV has finished', () async {
      final tv = _Tv();
      final cast = await session(tv);
      await cast.start();
      await cast.refresh();
      tv.state = 'STOPPED';
      await cast.refresh();
      expect(cast.ended, isTrue);
      expect(cast.problem, isNull);
      expect(tv.servers.single.closed, isTrue);
      expect(released, 1);
    });

    test('says so when the TV never starts', () async {
      final tv = _Tv()
        ..state = 'STOPPED'
        ..sink = 'http-get:*:audio/mpeg:*';
      final cast = await session(tv);
      await cast.start();
      await cast.refresh();
      await cast.refresh();
      expect(cast.ended, isFalse);
      await cast.refresh();
      expect(cast.problem, 'This TV does not play this kind of file.');
      expect(tv.servers.single.closed, isTrue);
    });

    test('a refused file closes the server', () async {
      final tv = _Tv()..failing.add('SetAVTransportURI');
      final cast = await session(tv);
      await cast.start();
      expect(cast.ended, isTrue);
      expect(cast.problem, isNotNull);
      expect(tv.servers.single.closed, isTrue);
      expect(released, 1);
    });

    test('gives up on a TV that stops answering', () async {
      final tv = _Tv();
      final cast = await session(tv);
      await cast.start();
      tv.silent = true;
      await cast.refresh();
      await cast.refresh();
      expect(cast.ended, isFalse);
      await cast.refresh();
      expect(cast.problem, 'The TV stopped answering.');
      expect(tv.servers.single.closed, isTrue);
    });

    test('left before it began serves nothing', () async {
      final tv = _Tv();
      final cast = await session(tv);
      final started = cast.start();
      cast.dispose();
      await started;
      expect(tv.servers.every((server) => server.closed), isTrue);
      expect(tv.actions, isNot(contains('SetAVTransportURI')));
      expect(released, 1);
    });

    test('left while the server starts serves nothing', () async {
      final tv = _Tv()..holdServer = Completer<void>();
      final cast = await session(tv);
      final started = cast.start();
      await pumpEventQueue();
      expect(tv.servers, hasLength(1));
      cast.dispose();
      tv.holdServer!.complete();
      await started;
      expect(tv.servers.single.closed, isTrue);
      expect(tv.actions, isNot(contains('SetAVTransportURI')));
    });

    test('left while the TV loads never tells it to play', () async {
      final tv = _Tv();
      tv.home.slow = 'SetAVTransportURI';
      final cast = await session(tv);
      final started = cast.start();
      await pumpEventQueue();
      expect(tv.actions, contains('SetAVTransportURI'));
      cast.dispose();
      tv.home.let.complete();
      await started;
      expect(tv.actions, isNot(contains('Play')));
      expect(tv.servers.single.closed, isTrue);
    });

    test('is not listed once for every question', () async {
      final tv = _Tv();
      final store = OnlineStore();
      final cast = await session(tv, gate: await tv.gate(store: store));
      await cast.start();
      final listed = store.activity.length;
      await cast.refresh();
      await cast.refresh();
      expect(store.activity, hasLength(listed));
    });
  });

  group('the file', () {
    SelectedFile picked(
      String name, {
      bool private = false,
      FileAccess? access,
    }) => SelectedFile(
      details: FileDetails(name: name),
      access: access ?? TestFileAccess(Uint8List(0)),
      reference: Uri.file('/v/$name'),
      private: private,
    );

    test('is read in parts', () async {
      final folder = await Directory.systemTemp.createTemp('porta.cast');
      addTearDown(() => folder.delete(recursive: true));
      final path = '${folder.path}/Film.MKV';
      File(path).writeAsBytesSync([0, 1, 2, 3, 4]);
      final open = await openCastFile(
        picked('Film.MKV', access: _OnDisk(path)),
      );
      expect(open!.file.length, 5);
      expect(open.file.type, 'video/x-matroska');
      expect(await open.file.read(1, 4).expand((chunk) => chunk).toList(), [
        1,
        2,
        3,
      ]);
    });

    test('never one from Haven, nor a kind PORTA does not know', () async {
      const access = _OnDisk('/etc/hostname');
      expect(
        await openCastFile(picked('a.mp4', private: true, access: access)),
        isNull,
      );
      expect(await openCastFile(picked('a.txt', access: access)), isNull);
    });
  });

  group('the screen', () {
    late Directory folder;
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('porta.cast');
      File('${folder.path}/Film.mp4').writeAsBytesSync([0, 1, 2, 3]);
    });
    tearDown(() => folder.delete(recursive: true));

    Future<_Tv> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tv = _Tv();
      tv.home.replies = [
        reply(
          '192.168.1.30',
          'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.30:9197/d.xml\r\n\r\n',
        ),
      ];
      final gate = await tv.gate();
      await tester.pumpWidget(
        MaterialApp(
          theme: portaTheme(Brightness.light),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CastScreen(
                    gate: gate,
                    reference: Uri.file('${folder.path}/Film.mp4'),
                    details: FileDetails(name: 'Film.mp4'),
                    title: 'Holiday film',
                    open: (reference, details) async => SelectedFile(
                      details: details,
                      access: _OnDisk(reference.toFilePath()),
                      reference: reference,
                    ),
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return tv;
    }

    Future<void> pick(WidgetTester tester) async {
      await tester.tap(find.text('Lounge TV'));
      // The file is really opened: give the disk and the screen turns.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    testWidgets('casts without the title unless asked', (tester) async {
      final tv = await open(tester);
      await pick(tester);
      expect(tv.bodies['SetAVTransportURI'], isNot(contains('Holiday film')));
      expect(tv.bodies['SetAVTransportURI'], isNot(contains('Film.mp4')));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Playing'), findsOneWidget);

      await tester.tap(find.text('Stop casting'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Casting stopped.'), findsOneWidget);
      expect(tv.actions.last, 'Stop');
      expect(tv.servers.single.closed, isTrue);
    });

    testWidgets('sends the title when asked, and leaving stops', (
      tester,
    ) async {
      final tv = await open(tester);
      await tester.tap(find.text('Show the title on the TV'));
      await tester.pump();
      await pick(tester);
      expect(tv.bodies['SetAVTransportURI'], contains('Holiday film'));

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tv.actions.last, 'Stop');
      expect(tv.servers.single.closed, isTrue);
    });

    testWidgets('nothing is searched while Home network is off', (
      tester,
    ) async {
      final transport = FakeHome();
      final store = OnlineStore();
      final services = OnlineServices(
        store: store,
        home: HomeGate(store: store, transport: transport),
      );
      await tester.pumpWidget(
        OnlineScope(
          services: services,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => openCast(
                  context,
                  reference: Uri.file('/v/Film.mp4'),
                  details: FileDetails(name: 'Film.mp4'),
                  title: 'Film',
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Home network is off'), findsOneWidget);
      expect(find.byType(CastScreen), findsNothing);
      expect(transport.searches, isEmpty);
    });
  });
}
