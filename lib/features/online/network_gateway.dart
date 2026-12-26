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

  /// A download could not be written to the device.
  storage,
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
    OnlineProblem.storage =>
      'Couldn’t save the download. Free some space and try again.',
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

/// Like [HttpTransport], for an answer too big to hold in memory.
abstract class DownloadTransport {
  /// Writes the body of one GET into [to] when the status is 2xx. The returned
  /// response has no body.
  Future<TransportResponse> download(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
    required File to,
    void Function(int received)? onProgress,
  });
}

/// The real transport, built on dart:io. It follows no redirects, keeps no
/// cookies and checks certificates normally.
class IoTransport implements HttpTransport, DownloadTransport {
  const IoTransport();

  @override
  Future<TransportResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
  }) => _open(uri, headers, timeout, (response) async {
    final body = <int>[];
    await for (final chunk in response.timeout(timeout)) {
      body.addAll(chunk);
      if (body.length > maxBytes) {
        throw const OnlineFailure(OnlineProblem.tooLarge);
      }
    }
    return body;
  });

  @override
  Future<TransportResponse> download(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
    required File to,
    void Function(int received)? onProgress,
  }) => _open(uri, headers, timeout, (response) async {
    if (response.statusCode ~/ 100 != 2) {
      await response.drain<void>().timeout(timeout);
      return const [];
    }
    final file = await to.open(mode: FileMode.write);
    try {
      var received = 0;
      await for (final chunk in response.timeout(timeout)) {
        received += chunk.length;
        if (received > maxBytes) {
          throw const OnlineFailure(OnlineProblem.tooLarge);
        }
        await file.writeFrom(chunk);
        onProgress?.call(received);
      }
    } finally {
      await file.close();
    }
    return const [];
  });

  Future<TransportResponse> _open(
    Uri uri,
    Map<String, String> headers,
    Duration timeout,
    Future<List<int>> Function(HttpClientResponse response) read,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = null;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final body = await read(response);
      final out = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isNotEmpty) out[name.toLowerCase()] = values.first;
      });
      return TransportResponse(response.statusCode, out, body);
    } on FileSystemException {
      throw const OnlineFailure(OnlineProblem.storage);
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
    DownloadTransport? files,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 15),
    this.defaultMaxBytes = 256 << 10,
  }) : _transport = transport ?? const IoTransport(),
       _files =
           files ??
           switch (transport) {
             null => const IoTransport(),
             final DownloadTransport both => both,
             _ => null,
           },
       _clock = clock ?? DateTime.now;

  static const maxRedirects = 3;
  static const userAgent = 'PORTA/$portaVersion';

  final OnlineStore store;
  final HttpTransport _transport;
  final DownloadTransport? _files;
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
    final limit = maxBytes ?? defaultMaxBytes;
    final response = await _follow(
      feature,
      uri,
      sends,
      headers,
      (target, headers) => _transport.get(
        target,
        headers: headers,
        timeout: timeout,
        maxBytes: limit,
      ),
      limit,
    );
    return GatewayResponse(response.status, response.body);
  }

  /// Like [get], but writes the answer to [to] as it arrives. On any failure
  /// [to] is removed.
  Future<void> download(
    OnlineFeature feature,
    Uri uri, {
    required File to,
    required int maxBytes,
    String? sends,
    void Function(int received)? onProgress,
  }) async {
    var done = false;
    try {
      await _follow(feature, uri, sends, const {}, (target, headers) {
        final files = _files;
        if (files == null) throw const OnlineFailure(OnlineProblem.blocked);
        return files.download(
          target,
          headers: headers,
          timeout: timeout,
          maxBytes: maxBytes,
          to: to,
          onProgress: onProgress,
        );
      }, maxBytes);
      done = true;
    } finally {
      if (!done && await to.exists()) await to.delete();
    }
  }

  /// Sends one request and its redirects, holding every address to the same
  /// rules, and records the outcome.
  Future<TransportResponse> _follow(
    OnlineFeature feature,
    Uri uri,
    String? sends,
    Map<String, String> headers,
    Future<TransportResponse> Function(
      Uri target,
      Map<String, String> headers,
    )
    send,
    int limit,
  ) async {
    if (!store.allows(feature)) {
      throw const OnlineFailure(OnlineProblem.disabled);
    }
    var target = uri;
    try {
      for (var hop = 0; hop <= maxRedirects; hop++) {
        _check(feature, target);
        final response = await send(target, {
          'user-agent': userAgent,
          'accept': '*/*',
          ...{for (final e in headers.entries) e.key.toLowerCase(): e.value},
        });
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
        return response;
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
