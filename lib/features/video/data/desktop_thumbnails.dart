import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

typedef DesktopFrameCapture = Future<Uint8List?> Function(File file, int width);

/// Offline desktop thumbnail cache backed by an offscreen `libmpv` image-output
/// capture (never fetching network entries or touching the source video).
class DesktopThumbnails {
  DesktopThumbnails({
    Future<Directory> Function()? cacheDirectory,
    DesktopFrameCapture? capture,
    this.maxCacheBytes = 150 * 1024 * 1024,
  }) : _cacheDirectory = cacheDirectory ?? defaultCacheDirectory,
       _capture = capture ?? _captureWithLibmpv;

  final Future<Directory> Function() _cacheDirectory;
  final DesktopFrameCapture _capture;
  final int maxCacheBytes;

  final _inFlight = <String, Future<String?>>{};
  Future<void> _serial = Future<void>.value();
  bool _disposed = false;

  /// Under the user's own cache: a computer's /tmp is shared with every
  /// account, and a frame of a video is as private as the video.
  static Future<Directory> defaultCacheDirectory() async {
    final base = await getApplicationCacheDirectory();
    final dir = Directory('${base.path}/porta-video-thumbnails');
    await dir.create(recursive: true);
    return dir;
  }

  /// Returns a cached JPEG file path for a local `file://` video, or null when
  /// the file cannot be read or decoded.
  Future<String?> thumbnail(Uri reference, {int width = 320}) async {
    if (_disposed || reference.scheme != 'file') return null;
    final File file;
    try {
      file = File(reference.toFilePath());
    } on UnsupportedError {
      return null;
    } on ArgumentError {
      return null;
    }
    final FileStat stat;
    try {
      stat = await file.stat();
    } on OSError {
      return null;
    }
    if (stat.type != FileSystemEntityType.file) return null;

    final clampedWidth = width.clamp(64, 640);
    final key = _digest(
      '${file.path}|${stat.size}|${stat.modified.millisecondsSinceEpoch}|$clampedWidth',
    );
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _generate(file, key, clampedWidth);
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<String?> _generate(File file, String key, int width) async {
    final dir = await _cacheDirectory();
    if (_disposed) return null;
    final target = File('${dir.path}/$key.jpg');
    if (await target.exists() && await target.length() > 0) {
      try {
        await target.setLastModified(DateTime.now());
      } on OSError {
        // Metadata timestamp updates are best-effort.
      }
      return target.path;
    }

    String? produced;
    final previous = _serial;
    final done = Completer<void>();
    _serial = done.future;
    try {
      await previous;
      if (_disposed) return null;
      if (await target.exists() && await target.length() > 0) {
        return target.path;
      }
      final bytes = await _capture(file, width);
      if (bytes == null || bytes.isEmpty || _disposed) return null;
      await dir.create(recursive: true);
      final temp = File('${dir.path}/$key.tmp');
      try {
        await temp.writeAsBytes(bytes, flush: true);
        if (await target.exists()) await target.delete();
        await temp.rename(target.path);
        produced = target.path;
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      await _trimCache(dir, keepPath: target.path);
    } on Object {
      return null;
    } finally {
      if (!done.isCompleted) done.complete();
    }
    return produced;
  }

  Future<void> clear() async {
    final dir = await _cacheDirectory();
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        try {
          await entity.delete();
        } on OSError {
          // Ignore locked or already-removed entries.
        }
      }
    }
  }

  Future<void> _trimCache(Directory dir, {String? keepPath}) async {
    final entries = <(File file, int size, DateTime modified)>[];
    var total = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.jpg')) continue;
      final stat = await entity.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      total += stat.size;
      if (entity.path != keepPath) {
        entries.add((entity, stat.size, stat.modified));
      }
    }
    if (total <= maxCacheBytes) return;
    entries.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (file, size, _) in entries) {
      if (total <= maxCacheBytes) break;
      try {
        await file.delete();
        total -= size;
      } on OSError {
        // Ignore files removed concurrently.
      }
    }
  }

  void dispose() {
    _disposed = true;
  }

  static Future<Uint8List?> _captureWithLibmpv(File file, int width) async {
    MediaKit.ensureInitialized();
    final frameDir = await Directory.systemTemp.createTemp('porta-thumb-out-');
    Player? player;
    final subscriptions = <StreamSubscription<dynamic>>[];
    try {
      player = Player(
        configuration: const PlayerConfiguration(
          title: 'PortaThumbnail',
          protocolWhitelist: ['file'],
          vo: 'image',
          osc: false,
          libass: false,
        ),
      );
      final native = player.platform as NativePlayer;
      // media_kit starts with video decoding off until a screen is attached,
      // and there is none here: without this no frame is ever written.
      await native.setProperty('vid', 'auto');
      await native.setProperty('ao', 'null');
      await native.setProperty('aid', 'no');
      await native.setProperty('sub', 'no');
      await native.setProperty('sub-auto', 'no');
      await native.setProperty('audio-file-auto', 'no');
      await native.setProperty('autoload-files', 'no');
      await native.setProperty('access-references', 'no');
      await native.setProperty('load-scripts', 'no');
      await native.setProperty('ytdl', 'no');
      await native.setProperty('cache-on-disk', 'no');
      await native.setProperty('vo-image-outdir', frameDir.path);
      await native.setProperty('vo-image-format', 'jpg');
      await native.setProperty('vo-image-jpeg-quality', '82');
      await native.setProperty('vf', 'scale=w=$width:h=-2');

      final ready = Completer<void>();
      var failed = false;
      subscriptions.add(
        player.stream.tracks.listen((tracks) {
          final hasVideo = tracks.video.any(
            (t) => t.id != 'auto' && t.id != 'no' && t.albumart != true,
          );
          if (hasVideo && !ready.isCompleted) ready.complete();
        }),
      );
      subscriptions.add(
        player.stream.error.listen((_) {
          failed = true;
          if (!ready.isCompleted) ready.complete();
        }),
      );

      // Open a tenth of the way in, past a black opening. Seeking after the
      // file is open is too late: the first frame is already written.
      await native.setProperty('start', '10%');

      await player.pause();
      await native.command(['loadfile', file.path, 'replace']);
      await ready.future.timeout(const Duration(seconds: 4), onTimeout: () {});
      if (failed) return null;
      await player.play();

      Uint8List? captured;
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (captured == null && DateTime.now().isBefore(deadline)) {
        // Frames are numbered as they are written; the lowest is the one at
        // the opening point. The folder lists them in no particular order.
        final frames = [
          await for (final entity in frameDir.list(followLinks: false))
            if (entity is File && entity.path.endsWith('.jpg')) entity,
        ]..sort((a, b) => a.path.compareTo(b.path));
        if (frames.isNotEmpty) {
          final bytes = await frames.first.readAsBytes();
          // The engine may still be writing: take only a finished picture.
          if (_isWholeJpeg(bytes)) captured = bytes;
        }
        if (captured == null) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      }
      await player.pause();
      return captured;
    } on Object {
      return null;
    } finally {
      for (final sub in subscriptions) {
        await sub.cancel();
      }
      await player?.dispose();
      try {
        if (await frameDir.exists()) await frameDir.delete(recursive: true);
      } on OSError {
        // Temp directory cleanup is best-effort.
      }
    }
  }

  static bool _isWholeJpeg(Uint8List bytes) =>
      bytes.length > 3 &&
      bytes[bytes.length - 2] == 0xff &&
      bytes[bytes.length - 1] == 0xd9;

  /// Deterministic, collision-safe 128-bit digest encoded as hex for cache keys.
  static String _digest(String input) {
    final bytes = utf8.encode(input);
    var a = 0x67452301;
    var b = 0xefcdab89;
    var c = 0x98badcfe;
    var d = 0x10325476;
    for (final byte in bytes) {
      a = ((a ^ byte) * 0x01000193) & 0xffffffff;
      b = ((b + byte + (a >>> 13)) * 0x85ebca6b) & 0xffffffff;
      c = ((c ^ (b >>> 7)) * 0xc2b2ae35) & 0xffffffff;
      d = ((d + byte + c) ^ (a << 5)) & 0xffffffff;
    }
    String hex32(int value) => value.toRadixString(16).padLeft(8, '0');
    return '${hex32(a)}${hex32(b)}${hex32(c)}${hex32(d)}';
  }
}
