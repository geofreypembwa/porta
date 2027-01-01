import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/home_network/dlna.dart';
import 'package:porta/features/online/home_gate.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_store.dart';

import 'support/fake_home.dart';
import 'support/fake_media_server.dart';

Future<HomeGate> _gate(FakeHome home) async {
  final store = OnlineStore();
  await store.setEnabled(true);
  await store.setFeature(OnlineFeature.homeNetwork, true);
  return HomeGate(store: store, transport: home);
}

final _at = Uri.parse('http://192.168.1.20:8200/desc.xml');

void main() {
  test('finds a server and asks nothing else of it', () async {
    final home = mediaServerHome();
    final servers = await DlnaClient(await _gate(home)).find();
    expect(servers.single.name, 'Attic NAS');
    expect(
      '${servers.single.control}',
      'http://192.168.1.20:8200/ctl/ContentDir',
    );
    expect(home.sent.map((s) => s.uri.path), ['/desc.xml']);
  });

  test('a description cannot point at another device', () {
    for (final control in [
      'http://192.168.1.99/ctl',
      'https://192.168.1.20/ctl',
      '//192.168.1.99/ctl',
    ]) {
      expect(
        parseDescription(description(control: control), _at),
        isNull,
        reason: control,
      );
    }
    expect(parseDescription('<root', _at), isNull);
  });

  test('a folder lists folders and files, and drops what it cannot use', () {
    final page = parseListing(
      browseAnswer(
        '<container id="64" childCount="2"><dc:title>Films</dc:title>'
        '</container>'
        '<item id="1"><dc:title>Beach</dc:title>'
        '<upnp:class>object.item.videoItem</upnp:class>'
        '<res protocolInfo="internal:*:video/mp4:*">http://192.168.1.20/no</res>'
        '<res protocolInfo="http-get:*:video/mp4:*" size="12" '
        'duration="0:03:25.000">http://192.168.1.20:8200/1.mp4</res></item>'
        '<item id="2"><dc:title>Song</dc:title>'
        '<res protocolInfo="http-get:*:audio/mpeg:*">/2.mp3</res></item>'
        '<item id="3"><dc:title>Photo</dc:title>'
        '<res protocolInfo="http-get:*:image/jpeg:*">/3.jpg</res></item>'
        '<item id="4"><dc:title>Local</dc:title>'
        '<res protocolInfo="http-get:*:video/mp4:*">file:///etc/passwd</res>'
        '</item>'
        '<item id="5"><res protocolInfo="http-get:*:video/mp4:*">/5</res>'
        '</item>',
        returned: 6,
        total: 6,
      ),
      Uri.parse('http://192.168.1.20:8200/ctl'),
    );
    expect(page.entries.map((e) => (e.kind, e.title)), [
      (MediaEntryKind.folder, 'Films'),
      (MediaEntryKind.video, 'Beach'),
      (MediaEntryKind.audio, 'Song'),
      (MediaEntryKind.image, 'Photo'),
    ]);
    expect(page.entries[0].id, '64');
    expect('${page.entries[1].url}', 'http://192.168.1.20:8200/1.mp4');
    expect(page.entries[1].length, const Duration(minutes: 3, seconds: 25));
    expect(page.entries[2].url!.host, '192.168.1.20');
    expect((page.returned, page.total), (6, 6));
    expect(
      () => parseListing('<nothing/>', _at),
      throwsA(isA<OnlineFailure>()),
    );
  });

  test('a long folder comes in pages and stops at the limit', () async {
    final home = FakeHome()
      ..answer = (request) {
        final body = utf8.decode(request.body!);
        final start = int.parse(
          RegExp(r'<StartingIndex>(\d+)<').firstMatch(body)![1]!,
        );
        return homeAnswer(
          browseAnswer(
            [
              for (var i = start; i < start + DlnaClient.pageSize; i++)
                '<container id="$i"><dc:title>F$i</dc:title></container>',
            ].join(),
            returned: DlnaClient.pageSize,
            total: 5000,
          ),
        );
      };
    final gate = await _gate(home);
    final server = parseDescription(description(), _at)!;
    gate.choose(server.control);
    final listing = await DlnaClient(gate).browse(server, 'Fünf & <6>');
    expect(listing.entries, hasLength(DlnaClient.maxEntries));
    expect(listing.more, isTrue);
    expect(home.sent, hasLength(DlnaClient.maxEntries ~/ DlnaClient.pageSize));
    expect(home.sent.first.method, 'POST');
    expect(home.sent.first.headers['soapaction'], contains('#Browse'));
    expect(
      utf8.decode(home.sent.first.body!),
      contains('<ObjectID>Fünf &amp; &lt;6></ObjectID>'),
    );
  });

  test('a server that sends nothing is not asked for ever', () async {
    final home = FakeHome()
      ..answer = (_) => homeAnswer(browseAnswer('', returned: 200, total: 900));
    final gate = await _gate(home);
    final server = parseDescription(description(), _at)!;
    gate.choose(server.control);
    final listing = await DlnaClient(gate).browse(server, '0');
    expect(listing.entries, isEmpty);
    expect(home.sent, hasLength(1));
  });

  test('browsing a server that was not chosen is refused', () async {
    final home = mediaServerHome();
    final server = parseDescription(description(), _at)!;
    await expectLater(
      DlnaClient(await _gate(home)).browse(server, '0'),
      throwsA(
        isA<OnlineFailure>().having(
          (f) => f.problem,
          'problem',
          OnlineProblem.blocked,
        ),
      ),
    );
    expect(home.sent, isEmpty);
    expect(InternetAddress.tryParse(server.control.host), isNotNull);
  });
}
