import 'dart:convert';

import 'package:porta/features/online/network_gateway.dart';

/// A transport that never touches the network. It answers from a script and
/// remembers every request it was given.
class FakeTransport implements HttpTransport {
  FakeTransport([List<Object> script = const []]) : _script = [...script];

  final List<Object> _script;
  final requests = <Uri>[];
  final sentHeaders = <Map<String, String>>[];

  void add(Object next) => _script.add(next);

  @override
  Future<TransportResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
  }) async {
    requests.add(uri);
    sentHeaders.add(headers);
    if (_script.isEmpty) throw StateError('No scripted answer for $uri');
    final next = _script.removeAt(0);
    if (next is OnlineFailure) throw next;
    // A future stands for an answer that has not arrived yet.
    if (next is Future<TransportResponse>) return next;
    return next as TransportResponse;
  }
}

TransportResponse jsonAnswer(Object? json, {int status = 200}) =>
    TransportResponse(status, const {}, utf8.encode(jsonEncode(json)));

TransportResponse redirectTo(String location, {int status = 302}) =>
    TransportResponse(status, {'location': location}, const []);

TransportResponse releaseAnswer(String tag, {String? url, String? body}) =>
    jsonAnswer({
      'tag_name': tag,
      'html_url':
          url ?? 'https://github.com/geofreypembwa/porta/releases/tag/$tag',
      'body': body,
    });
