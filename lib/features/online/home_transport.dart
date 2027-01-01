import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'home_address.dart';
import 'network_gateway.dart';

/// One answer to a search: who sent it and what it said.
typedef SearchReply = ({InternetAddress from, String text});

/// Moves the bytes for [HomeGate], which has already checked every address.
abstract class HomeTransport {
  /// This device's IPv4 addresses on Wi-Fi or a cable.
  Future<List<InternetAddress>> localAddresses();

  /// The addresses a name such as `nas.local` stands for.
  Future<List<InternetAddress>> lookup(String host);

  /// Sends [message] from [from] to the group [group] and collects what comes
  /// back until [wait] is over.
  Future<List<SearchReply>> search(
    InternetAddress from, {
    required InternetAddress group,
    required int port,
    required String message,
    required Duration wait,
  });

  /// One HTTP request to [address], which follows no redirects.
  Future<TransportResponse> send(
    InternetAddress address,
    Uri uri, {
    required String method,
    required Map<String, String> headers,
    required List<int>? body,
    required Duration timeout,
    required int maxBytes,
  });
}

/// The real one, built on dart:io.
class IoHomeTransport implements HomeTransport {
  const IoHomeTransport();

  static const _maxReplies = 64;

  @override
  Future<List<InternetAddress>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    return [
      for (final interface in interfaces)
        if (isHomeInterface(interface.name))
          ...interface.addresses.where(isHomeAddress),
    ];
  }

  @override
  Future<List<InternetAddress>> lookup(String host) async {
    try {
      return await InternetAddress.lookup(host);
    } on SocketException {
      throw const OnlineFailure(OnlineProblem.offline);
    }
  }

  @override
  Future<List<SearchReply>> search(
    InternetAddress from, {
    required InternetAddress group,
    required int port,
    required String message,
    required Duration wait,
  }) async {
    final replies = <SearchReply>[];
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(from, 0);
      socket.multicastHops = 2;
      final listening = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket?.receive();
        if (datagram == null || replies.length >= _maxReplies) return;
        replies.add((
          from: datagram.address,
          text: utf8.decode(datagram.data, allowMalformed: true),
        ));
      });
      final bytes = utf8.encode(message);
      // A datagram can be lost, so ask twice.
      socket.send(bytes, group, port);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      socket.send(bytes, group, port);
      await Future<void>.delayed(wait);
      await listening.cancel();
    } on SocketException {
      throw const OnlineFailure(OnlineProblem.offline);
    } finally {
      socket?.close();
    }
    return replies;
  }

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
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = null
      // Never through a proxy: the server is on this network.
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client
          .openUrl(method, uri.replace(host: address.address))
          .timeout(timeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final bytes = <int>[];
      await for (final chunk in response.timeout(timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) {
          throw const OnlineFailure(OnlineProblem.tooLarge);
        }
      }
      return TransportResponse(response.statusCode, const {}, bytes);
    } on TimeoutException {
      throw const OnlineFailure(OnlineProblem.timeout);
    } on SocketException {
      throw const OnlineFailure(OnlineProblem.offline);
    } on HttpException {
      throw const OnlineFailure(OnlineProblem.offline);
    } finally {
      client.close(force: true);
    }
  }
}
