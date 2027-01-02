import 'dart:io';

import '../../app/app_info.dart';
import 'cast_server.dart';
import 'home_address.dart';
import 'home_transport.dart';
import 'network_gateway.dart';
import 'online_feature.dart';
import 'online_store.dart';

/// Starts the server that hands a TV its file.
typedef CastServing = Future<CastServer> Function({
  required InternetAddress bind,
  required InternetAddress only,
  required CastFile file,
});

/// A device that answered a search. It has not been chosen yet: all that may
/// be read from it is the description it pointed to.
class HomeFind {
  const HomeFind({required this.address, required this.description});

  final InternetAddress address;

  /// Where the device says its description is, always on [address].
  final Uri description;
}

/// The way PORTA reaches the home network (ADR-020), beside `NetworkGateway`
/// for the internet.
///
/// Nothing is sent unless the person switched **Home network** on. Requests go
/// only to a device or server the person chose, and only while its address is
/// one of a home network, checked each time: a name is looked up here and the
/// request goes to the address that was checked. Redirects are not followed.
/// What was asked of whom is written in the network activity list.
class HomeGate {
  HomeGate({
    required this.store,
    HomeTransport? transport,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 10),
    this.searchWait = const Duration(seconds: 3),
    this.defaultMaxBytes = 2 << 20,
    this.startServer = CastServer.start,
  }) : _transport = transport ?? const IoHomeTransport(),
       _clock = clock ?? DateTime.now;

  static final _ssdpGroup = InternetAddress('239.255.255.250');
  static const _ssdpPort = 1900;

  final OnlineStore store;
  final HomeTransport _transport;
  final DateTime Function() _clock;
  final Duration timeout;
  final Duration searchWait;
  final int defaultMaxBytes;

  /// Replaced in tests, which open no socket.
  final CastServing startServer;

  /// The devices and servers the person chose, by host as found or typed. Any
  /// port of theirs may then be used: a media server can serve its files on
  /// another one.
  final _chosen = <String>{};

  bool get allowed => store.allows(OnlineFeature.homeNetwork);

  /// The person picked this server. Call it from a tap, never from data.
  void choose(Uri server) => _chosen.add(server.host.toLowerCase());

  void forget(Uri server) => _chosen.remove(server.host.toLowerCase());

  /// Asks the network which devices offer [service], an SSDP search target.
  Future<List<HomeFind>> search(String service) async {
    _requireAllowed();
    assert(RegExp(r'^[A-Za-z0-9:._-]+$').hasMatch(service));
    final from = await _transport.localAddresses();
    if (from.isEmpty) throw const OnlineFailure(OnlineProblem.offline);
    final found = <String, HomeFind>{};
    for (final local in from.take(3)) {
      final replies = await _transport.search(
        local,
        group: _ssdpGroup,
        port: _ssdpPort,
        message:
            'M-SEARCH * HTTP/1.1\r\n'
            'HOST: ${_ssdpGroup.address}:$_ssdpPort\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 2\r\n'
            'ST: $service\r\n'
            '\r\n',
        wait: searchWait,
      );
      for (final reply in replies) {
        final find = _parse(reply);
        if (find != null) found['${find.description}'] = find;
      }
    }
    await _record(_ssdpGroup.address, 'a search for devices', null);
    return [...found.values];
  }

  /// An answer counts only when it points back at whoever sent it, so a device
  /// cannot send PORTA to another one.
  HomeFind? _parse(SearchReply reply) {
    if (!isHomeAddress(reply.from)) return null;
    if (!reply.text.startsWith('HTTP/1.1 200')) return null;
    for (final line in reply.text.split('\r\n')) {
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      if (line.substring(0, colon).trim().toLowerCase() != 'location') continue;
      final value = line.substring(colon + 1).trim();
      if (value.length > 300) return null;
      final uri = Uri.tryParse(value);
      if (uri == null || uri.scheme != 'http' || uri.userInfo.isNotEmpty) {
        return null;
      }
      if (InternetAddress.tryParse(uri.host) != reply.from) return null;
      return HomeFind(address: reply.from, description: uri);
    }
    return null;
  }

  /// Reads the description of a device that answered a search, to show its
  /// name before the person chooses it.
  Future<GatewayResponse> describe(HomeFind find) => _send(
    find.description,
    sends: 'a request for the device’s name',
    chosen: false,
    maxBytes: 256 << 10,
  );

  /// One request to a chosen server. [sends] says in plain words what it
  /// carries, for the activity list; it never holds a name or a path. [record]
  /// is off for questions asked over and over, which are listed only when they
  /// fail.
  Future<GatewayResponse> send(
    Uri uri, {
    required String sends,
    String method = 'GET',
    Map<String, String> headers = const {},
    List<int>? body,
    int? maxBytes,
    bool record = true,
  }) => _send(
    uri,
    record: record,
    sends: sends,
    method: method,
    headers: headers,
    body: body,
    maxBytes: maxBytes ?? defaultMaxBytes,
  );

  /// Makes [file] available to the chosen [device] only, on the network it is
  /// on, until the server is closed (ADR-020).
  Future<CastServer> serve(Uri device, CastFile file) async {
    _requireAllowed();
    final address = await _check(device, chosen: true);
    final local = _sameNetwork(await _transport.localAddresses(), address);
    final CastServer server;
    try {
      server = await startServer(bind: local, only: address, file: file);
    } on SocketException {
      throw const OnlineFailure(OnlineProblem.offline);
    }
    await _record(device.host, 'the file you are casting', null);
    return server;
  }

  /// Of this device's addresses, the one sharing most of its start with
  /// [other]: the network they are both on.
  static InternetAddress _sameNetwork(
    List<InternetAddress> local,
    InternetAddress other,
  ) {
    int shared(InternetAddress address) {
      final a = address.rawAddress;
      final b = other.rawAddress;
      var count = 0;
      while (count < a.length && count < b.length && a[count] == b[count]) {
        count++;
      }
      return count;
    }

    return local.reduce((a, b) => shared(b) > shared(a) ? b : a);
  }

  /// The address of something on a chosen server, checked, with a name already
  /// looked up, for a player or a connection of its own.
  Future<Uri> resolve(Uri uri) async {
    _requireAllowed();
    final address = await _check(uri, chosen: true);
    return uri.replace(host: address.address);
  }

  Future<GatewayResponse> _send(
    Uri uri, {
    required String sends,
    required int maxBytes,
    String method = 'GET',
    Map<String, String> headers = const {},
    List<int>? body,
    bool chosen = true,
    bool record = true,
  }) async {
    _requireAllowed();
    try {
      final address = await _check(uri, chosen: chosen);
      final response = await _transport.send(
        address,
        uri,
        method: method,
        headers: {'user-agent': 'PORTA/$portaVersion', ...headers},
        body: body,
        timeout: timeout,
        maxBytes: maxBytes,
      );
      if (response.status < 200 || response.status >= 300) {
        throw OnlineFailure(OnlineProblem.http, status: response.status);
      }
      if (response.body.length > maxBytes) {
        throw const OnlineFailure(OnlineProblem.tooLarge);
      }
      if (record) await _record(uri.host, sends, null);
      return GatewayResponse(response.status, response.body);
    } on OnlineFailure catch (failure) {
      await _record(uri.host, sends, failure.message);
      rethrow;
    }
  }

  void _requireAllowed() {
    if (!allowed) throw const OnlineFailure(OnlineProblem.disabled);
  }

  Future<InternetAddress> _check(Uri uri, {required bool chosen}) async {
    const blocked = OnlineFailure(OnlineProblem.blocked);
    if (uri.scheme != 'http' || uri.userInfo.isNotEmpty || uri.host.isEmpty) {
      throw blocked;
    }
    if (chosen && !_chosen.contains(uri.host.toLowerCase())) throw blocked;
    final literal = InternetAddress.tryParse(uri.host);
    final addresses = literal == null
        ? await _transport.lookup(uri.host)
        : [literal];
    // Every address must be a home one, so a name cannot lead elsewhere.
    if (addresses.isEmpty || !addresses.every(isHomeAddress)) throw blocked;
    if ((await _transport.localAddresses()).isEmpty) {
      throw const OnlineFailure(OnlineProblem.offline);
    }
    return addresses.first;
  }

  Future<void> _record(String host, String sends, String? problem) async {
    try {
      await store.addActivity(
        OnlineActivity(
          at: _clock(),
          feature: OnlineFeature.homeNetwork,
          host: host,
          sent: sends,
          ok: problem == null,
          problem: problem,
        ),
      );
    } on Exception {
      // The activity list is a courtesy; a failed save must not hide the answer.
    }
  }
}
