import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../files/file_access.dart';
import '../online/cast_server.dart';
import '../online/home_gate.dart';
import '../online/network_gateway.dart';
import 'dlna_renderer.dart';

const _types = {
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mkv': 'video/x-matroska',
  'webm': 'video/webm',
  'avi': 'video/x-msvideo',
  'mov': 'video/quicktime',
  '3gp': 'video/3gpp',
  'mpg': 'video/mpeg',
  'mpeg': 'video/mpeg',
  'ts': 'video/mp2t',
  'mts': 'video/mp2t',
  'm2ts': 'video/mp2t',
  'wmv': 'video/x-ms-wmv',
  'flv': 'video/x-flv',
  'ogv': 'video/ogg',
};

/// The type a TV is told, or null for a file PORTA does not cast.
String? castType(String name) =>
    _types[name.substring(name.lastIndexOf('.') + 1).toLowerCase()];

/// A file made ready to hand to a TV, and what to call when done with it.
class OpenCastFile {
  const OpenCastFile(this.file, this.release);

  final CastFile file;
  final Future<void> Function() release;
}

/// Opens [selection] for casting. Null when it cannot be cast: a file from
/// Haven, which never leaves the device, a type PORTA does not know, or one
/// it cannot read in parts.
Future<OpenCastFile?> openCastFile(SelectedFile selection) async {
  final type = castType(selection.details.name);
  if (type == null ||
      selection.private ||
      selection.reference?.scheme == SelectedFile.privateScheme) {
    return null;
  }
  final MediaLease lease;
  try {
    lease = await selection.openMedia();
  } on FileReadException {
    return null;
  }
  Future<void> release() async => lease.release?.call();
  final uri = Uri.parse(lease.uri);
  // Android hands over an open file by number.
  final path = switch (uri.scheme) {
    'file' => uri.toFilePath(),
    'fd' => '/proc/self/fd/${uri.host}',
    _ => null,
  };
  if (path != null) {
    try {
      final file = File(path);
      return OpenCastFile(
        CastFile(
          length: await file.length(),
          type: type,
          read: (start, end) => file.openRead(start, end),
        ),
        release,
      );
    } on FileSystemException {
      // Said below.
    }
  }
  await release();
  return null;
}

/// One file playing on one TV, from the moment it is chosen until [stop].
///
/// The server that hands over the file lives exactly as long as this does.
class CastSession extends ChangeNotifier {
  CastSession({
    required this.gate,
    required this.tv,
    required this.file,
    this.title,
    this.every = const Duration(seconds: 2),
  }) : _renderers = DlnaRenderers(gate);

  /// Missed answers in a row after which the TV counts as gone.
  static const _patience = 3;

  final HomeGate gate;
  final Renderer tv;
  final OpenCastFile file;

  /// Shown on the TV, when the person asked for that.
  final String? title;

  /// How often the TV is asked where it is.
  final Duration every;
  final DlnaRenderers _renderers;

  RendererState state = RendererState.busy;
  Duration position = Duration.zero;
  Duration? length;

  /// Why casting could not go on, in words for the person.
  String? problem;

  /// True once nothing more is served.
  bool ended = false;

  CastServer? _server;
  Timer? _poll;
  var _played = false;
  var _missed = 0;
  var _idle = 0;
  var _asking = false;
  bool? _accepts;

  Future<void> start({Duration from = Duration.zero}) async {
    try {
      gate.choose(tv.control);
      _accepts = await _renderers.accepts(tv, file.file.type);
      if (ended) return;
      final server = await gate.serve(tv.control, file.file);
      if (ended) {
        await server.close();
        return;
      }
      _server = server;
      await _renderers.load(
        tv,
        server.url,
        type: file.file.type,
        length: file.file.length,
        title: title,
      );
      // Left meanwhile: a TV told to play now would find nothing there.
      if (ended) return;
      await _renderers.play(tv);
      if (ended) return;
      if (from > const Duration(seconds: 5)) {
        try {
          await _renderers.seek(tv, from);
        } on OnlineFailure {
          // Many TVs cannot until they have started; it plays from the top.
        }
      }
      if (!ended) _poll = Timer.periodic(every, (_) => unawaited(refresh()));
    } on OnlineFailure catch (failure) {
      await _fail(_refused ?? failure.message);
    }
  }

  String? get _refused =>
      _accepts == false ? 'This TV does not play this kind of file.' : null;

  /// Asks the TV how it is doing.
  Future<void> refresh() async {
    if (ended || _asking) return;
    _asking = true;
    try {
      final now = await _renderers.state(tv);
      final where = await _renderers.position(tv);
      if (ended) return;
      _missed = 0;
      state = now;
      position = where.at ?? position;
      length = where.length == Duration.zero ? length : where.length ?? length;
      if (now == RendererState.playing || now == RendererState.paused) {
        _played = true;
        _idle = 0;
      } else if (now == RendererState.stopped) {
        _idle++;
        if (_played) {
          await _finish();
          return;
        }
        // Loaded and told to play, yet it stays stopped: it cannot.
        if (_idle >= _patience) {
          await _fail(_refused ?? 'The TV did not start playing this file.');
          return;
        }
      }
      notifyListeners();
    } on OnlineFailure {
      if (++_missed >= _patience) await _fail('The TV stopped answering.');
    } finally {
      _asking = false;
    }
  }

  Future<void> playPause() => _command(
    () => state == RendererState.playing
        ? _renderers.pause(tv)
        : _renderers.play(tv),
  );

  Future<void> seek(Duration to) => _command(() async {
    await _renderers.seek(tv, to);
    position = to;
  });

  Future<void> _command(Future<void> Function() tell) async {
    if (ended) return;
    try {
      await tell();
      await refresh();
    } on OnlineFailure {
      // The next question shows what the TV is really doing.
    }
    if (!ended) notifyListeners();
  }

  /// Tells the TV to stop and ends the server.
  Future<void> stop() async {
    if (ended) return;
    final asked = _server != null;
    await _finish();
    if (!asked) return;
    try {
      await _renderers.stop(tv);
    } on OnlineFailure {
      // The server is closed, so it has nothing left to play.
    }
  }

  Future<void> _fail(String why) async {
    if (ended) return;
    problem = why;
    await _finish();
  }

  Future<void> _finish() async {
    ended = true;
    state = RendererState.stopped;
    _poll?.cancel();
    final server = _server;
    _server = null;
    await server?.close();
    await file.release();
    if (!_disposed) notifyListeners();
  }

  var _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
