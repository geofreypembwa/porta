import 'dart:convert';
import 'dart:io';

import 'package:porta/features/online/home_transport.dart';
import 'package:porta/features/online/network_gateway.dart';

typedef HomeSent = ({
  InternetAddress address,
  Uri uri,
  String method,
  Map<String, String> headers,
  List<int>? body,
});

SearchReply reply(String from, String text) =>
    (from: InternetAddress(from), text: text);

TransportResponse homeAnswer(String body, {int status = 200}) =>
    TransportResponse(status, const {}, utf8.encode(body));

/// A home network from a script. Nothing leaves the test.
class FakeHome implements HomeTransport {
  var local = [InternetAddress('192.168.1.2')];
  final names = <String, List<String>>{};
  var replies = <SearchReply>[];
  final answers = <TransportResponse>[];

  /// Answers a request when [answers] has none left.
  TransportResponse Function(HomeSent request)? answer;

  final searches = <String>[];
  final sent = <HomeSent>[];

  @override
  Future<List<InternetAddress>> localAddresses() async => local;

  @override
  Future<List<InternetAddress>> lookup(String host) async {
    final found = names[host];
    if (found == null) throw const OnlineFailure(OnlineProblem.offline);
    return [for (final address in found) InternetAddress(address)];
  }

  @override
  Future<List<SearchReply>> search(
    InternetAddress from, {
    required InternetAddress group,
    required int port,
    required String message,
    required Duration wait,
  }) async {
    searches.add(message);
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
    final request = (
      address: address,
      uri: uri,
      method: method,
      headers: headers,
      body: body,
    );
    sent.add(request);
    if (answers.isNotEmpty) return answers.removeAt(0);
    return answer?.call(request) ?? homeAnswer('');
  }
}
