import 'dart:async';
import 'dart:io';
import 'dart:math';

/// The one file being cast. Nothing here says what it is called or where it
/// is.
class CastFile {
  const CastFile({
    required this.length,
    required this.type,
    required this.read,
  });

  final int length;

  /// Such as `video/mp4`.
  final String type;

  /// The bytes from [start] up to, not including, [end].
  final Stream<List<int>> Function(int start, int end) read;
}

/// Hands one file to one TV while it is being cast (ADR-020). `HomeGate`
/// starts it, after its checks.
///
/// It answers only the chosen device, only GET and HEAD, and only at a long
/// random address with no name in it. Everything else gets the same "not
/// found". [close] ends it, cutting off whatever is being read.
///
/// The stream is not encrypted: a TV does not accept a certificate PORTA could
/// make, so others on the same network could see it.
class CastServer {
  CastServer._(this._server, this._only, this._path, this.file) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  static Future<CastServer> start({
    required InternetAddress bind,
    required InternetAddress only,
    required CastFile file,
  }) async {
    final server = await HttpServer.bind(bind, 0);
    server.serverHeader = null;
    server.autoCompress = false;
    server.defaultResponseHeaders.clear();
    final random = Random.secure();
    final token = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    return CastServer._(server, only, '/$token', file);
  }

  final HttpServer _server;
  final InternetAddress _only;
  final String _path;
  final CastFile file;

  Uri get url => Uri(
    scheme: 'http',
    host: _server.address.address,
    port: _server.port,
    path: _path,
  );

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.connectionInfo?.remoteAddress != _only ||
          request.uri.path != _path) {
        response.statusCode = HttpStatus.notFound;
      } else if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      } else {
        await _send(request, response);
      }
      await response.close();
    } on Exception {
      // The TV hung up, which it does on every seek, or the file went away.
    }
  }

  Future<void> _send(HttpRequest request, HttpResponse response) async {
    final asked = request.headers.value(HttpHeaders.rangeHeader);
    final range = parseRange(asked, file.length);
    final headers = response.headers
      ..set(HttpHeaders.contentTypeHeader, file.type)
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set('transferMode.dlna.org', 'Streaming', preserveHeaderCase: true)
      ..set(
        'contentFeatures.dlna.org',
        'DLNA.ORG_OP=01;DLNA.ORG_CI=0',
        preserveHeaderCase: true,
      );
    if (range == null) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      headers.set(HttpHeaders.contentRangeHeader, 'bytes */${file.length}');
      response.contentLength = 0;
      return;
    }
    final (start, end, partial) = range;
    if (partial) {
      response.statusCode = HttpStatus.partialContent;
      headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${end - 1}/${file.length}',
      );
    }
    response.contentLength = end - start;
    if (request.method == 'GET' && end > start) {
      await response.addStream(file.read(start, end));
    }
  }
}

/// The bytes a `Range` header asks of a file of [length]: from, up to, and
/// whether that is a part. Null when it asks for nothing the file has. A
/// header PORTA does not read, such as several ranges, gets the whole file.
(int, int, bool)? parseRange(String? header, int length) {
  final whole = (0, length, false);
  if (header == null) return whole;
  final match = RegExp(r'^bytes=(\d{0,18})-(\d{0,18})$').firstMatch(header);
  if (match == null) return whole;
  final first = int.tryParse(match[1]!);
  final last = int.tryParse(match[2]!);
  if (first == null) {
    // "-500" is the last 500 bytes.
    if (last == null) return whole;
    if (last == 0 || length == 0) return null;
    return (last >= length ? 0 : length - last, length, true);
  }
  if (last != null && last < first) return whole;
  if (first >= length) return null;
  return (first, last == null || last >= length ? length : last + 1, true);
}
