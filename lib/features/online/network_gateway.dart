import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../app/app_info.dart';
import 'online_feature.dart';
import 'online_store.dart';

/// Why an online request did not give an answer.
enum OnlineProblem {
  /// The user has not allowed this feature. Nothing was sent.
  disabled,

  /// The address is not one this feature may use. Nothing was sent.
  blocked,

  /// No connection, or the host could not be reached.
  offline,

  /// The host took too long.
  timeout,

  /// The answer was bigger than the limit and was dropped.
  tooLarge,

  /// The host answered with an error status.
  http,

  /// The answer could not be understood.
  badData,
}

class OnlineFailure implements Exception {
  const OnlineFailure(this.problem, {this.status});

  final OnlineProblem problem;

  /// The HTTP status, when [problem] is [OnlineProblem.http].
  final int? status;

  /// A sentence fit to show the user.
  String get message => switch (problem) {
    OnlineProblem.disabled =>
      'Online features are off. Turn them on in Settings.',
    OnlineProblem.blocked =>
      'PORTA did not send this request because the address is not allowed.',
    OnlineProblem.offline =>
      'Couldn’t connect. Check your internet connection.',
    OnlineProblem.timeout => 'The server took too long to answer.',
    OnlineProblem.tooLarge => 'The answer was larger than PORTA accepts.',
    OnlineProblem.http => 'The server answered with an error ($status).',
    OnlineProblem.badData => 'The answer was not in the expected form.',
  };

  @override
  String toString() =>
      'OnlineFailure(${problem.name}${status == null ? '' : ' $status'})';
}

class TransportResponse {
  const TransportResponse(this.status, this.headers, this.body);

  final int status;

  /// Header names in lower case.
  final Map<String, String> headers;
  final List<int> body;
}

/// Sends one GET request. [NetworkGateway] has already checked the address;
/// the transport only has to move bytes, and must not follow redirects.
abstract class HttpTransport {
  Future<TransportResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
  });
}

/// The real transport, built on dart:io. It follows no redirects, keeps no
/// cookies and checks certificates normally.
class IoTransport implements HttpTransport {
  const IoTransport();

  @override
  Future<TransportResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = null;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final body = <int>[];
      await for (final chunk in response.timeout(timeout)) {
        body.addAll(chunk);
        if (body.length > maxBytes) {
          throw const OnlineFailure(OnlineProblem.tooLarge);
        }
      }
      final out = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isNotEmpty) out[name.toLowerCase()] = values.first;
      });
      return TransportResponse(response.statusCode, out, body);
    } on TimeoutException {
      throw const OnlineFailure(OnlineProblem.timeout);
    } on SocketException {
      throw const OnlineFailure(OnlineProblem.offline);
    } on HandshakeException {
      throw const OnlineFailure(OnlineProblem.offline);
    } on HttpException {
      throw const OnlineFailure(OnlineProblem.offline);
    } finally {
      client.close(force: true);
    }
  }
}

class GatewayResponse {
  const GatewayResponse(this.status, this.body);

  final int status;
  final List<int> body;

  String get text => utf8.decode(body, allowMalformed: true);
}

/// The only way PORTA reaches the internet.
///
/// Every request names the feature it belongs to. The gateway refuses it
/// unless the user allowed that feature, the address is HTTPS on a host the
/// feature may use, and every redirect stays on such a host. It sends only a
/// plain `PORTA/<version>` user agent, no cookies and nothing that identifies
/// the device, caps the size of the answer, and writes a line in the network
/// activity list saying what kind of data went to which host.
class NetworkGateway {
  NetworkGateway({
    required this.store,
    HttpTransport? transport,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 15),
    this.defaultMaxBytes = 256 << 10,
  }) : _transport = transport ?? const IoTransport(),
       _clock = clock ?? DateTime.now;

  static const maxRedirects = 3;
  static const userAgent = 'PORTA/$portaVersion';

  final OnlineStore store;
  final HttpTransport _transport;
  final DateTime Function() _clock;
  final Duration timeout;
  final int defaultMaxBytes;

  /// Fetches [uri] for [feature]. [sends] says in plain words what the request
  /// carries (it is shown in the activity list); it must not hold file names
  /// or paths.
  Future<GatewayResponse> get(
    OnlineFeature feature,
    Uri uri, {
    String? sends,
    Map<String, String> headers = const {},
    int? maxBytes,
  }) async {
    if (!store.allows(feature)) {
      throw const OnlineFailure(OnlineProblem.disabled);
    }
    final limit = maxBytes ?? defaultMaxBytes;
    var target = uri;
    try {
      for (var hop = 0; hop <= maxRedirects; hop++) {
        _check(feature, target);
        final response = await _transport.get(
          target,
          headers: {
            'user-agent': userAgent,
            'accept': '*/*',
            ...{for (final e in headers.entries) e.key.toLowerCase(): e.value},
          },
          timeout: timeout,
          maxBytes: limit,
        );
        if (const {301, 302, 303, 307, 308}.contains(response.status)) {
          final location = response.headers['location'];
          final next = location == null ? null : Uri.tryParse(location);
          if (next == null) throw const OnlineFailure(OnlineProblem.badData);
          target = target.resolveUri(next);
          continue;
        }
        if (response.status >= 400) {
          throw OnlineFailure(OnlineProblem.http, status: response.status);
        }
        if (response.body.length > limit) {
          throw const OnlineFailure(OnlineProblem.tooLarge);
        }
        await _record(feature, uri, sends, null);
        return GatewayResponse(response.status, response.body);
      }
      throw const OnlineFailure(OnlineProblem.blocked);
    } on OnlineFailure catch (failure) {
      await _record(feature, target, sends, failure.message);
      rethrow;
    }
  }

  void _check(OnlineFeature feature, Uri uri) {
    final ok =
        uri.scheme == 'https' &&
        uri.userInfo.isEmpty &&
        (!uri.hasPort || uri.port == 443) &&
        feature.allowsHost(uri.host);
    if (!ok) throw const OnlineFailure(OnlineProblem.blocked);
  }

  Future<void> _record(
    OnlineFeature feature,
    Uri uri,
    String? sends,
    String? problem,
  ) async {
    try {
      await store.addActivity(
        OnlineActivity(
          at: _clock(),
          feature: feature,
          host: uri.host,
          sent: sends ?? feature.sends,
          ok: problem == null,
          problem: problem,
        ),
      );
    } on Exception {
      // The activity list is a courtesy; a failed save must not hide the answer.
    }
  }
}
