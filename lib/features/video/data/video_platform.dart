import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/video_item.dart';
import 'desktop_thumbnails.dart';

/// PORTA's native video helpers. On desktop without Android's platform channel,
/// thumbnails run offline through [DesktopThumbnails] while Android-only actions
/// cleanly report unavailable.
class VideoPlatform {
  VideoPlatform({MethodChannel? channel, bool? android, this.desktopThumbnails})
    : _channel = channel ?? const MethodChannel('porta/video'),
      android = android ?? Platform.isAndroid {
    if (this.android) _channel.setMethodCallHandler(_handle);
  }

  final MethodChannel _channel;
  final bool android;
  final DesktopThumbnails? desktopThumbnails;
  DesktopThumbnails? _ownedThumbnails;
  final _pip = StreamController<bool>.broadcast();

  bool get thumbnailsSupported => android || !Platform.isIOS;

  /// True while PORTA is shown in a picture-in-picture window.
  bool inPip = false;

  /// Picture-in-picture changes reported by Android.
  Stream<bool> get pipChanges => _pip.stream;

  Future<Object?> _handle(MethodCall call) async {
    if (call.method == 'pipChanged') {
      inPip = call.arguments == true;
      _pip.add(inPip);
    }
    return null;
  }

  /// Container metadata for a file in shared storage or SAF, or null.
  Future<VideoInfo?> details(Uri reference) async {
    if (!android ||
        (reference.scheme != 'file' && reference.scheme != 'content')) {
      return null;
    }
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>('details', {
        'uri': reference.toString(),
      });
      return map == null ? null : VideoInfo.fromMap(map);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Cuts [start] to [end] out of a video into a new file in PORTA's cache,
  /// without re-encoding. Null when it cannot be done.
  Future<String?> trim(Uri reference, Duration start, Duration end) async {
    if (!android) return null;
    try {
      return await _channel.invokeMethod<String>('trim', {
        'uri': reference.toString(),
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Where a cut asked for at [start] really begins, at the picture's key
  /// frame before it, or null when that cannot be told.
  Future<Duration?> cutStart(Uri reference, Duration start) async {
    final ms = await _call<int>('cutStart', {
      'uri': reference.toString(),
      'startMs': start.inMilliseconds,
    });
    return ms == null ? null : Duration(milliseconds: ms);
  }

  DesktopThumbnails get _thumbnails =>
      desktopThumbnails ?? (_ownedThumbnails ??= DesktopThumbnails());

  /// The path of a cached thumbnail image, or null when none can be made.
  Future<String?> thumbnail(Uri reference, {int width = 320}) async {
    if (!android) {
      if (Platform.isIOS || reference.scheme != 'file') return null;
      return _thumbnails.thumbnail(reference, width: width);
    }
    if (reference.scheme != 'file' && reference.scheme != 'content') {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>('thumbnail', {
        'uri': reference.toString(),
        'width': width,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> clearThumbnails() async {
    if (android) {
      await _call<void>('clearThumbnails');
    } else if (!Platform.isIOS) {
      final active = desktopThumbnails ?? _ownedThumbnails;
      if (active != null) {
        await active.clear();
      } else {
        await _thumbnails.clear();
      }
    }
  }

  Future<bool> pipSupported() async =>
      android && (await _call<bool>('pipSupported') ?? false);

  /// Opens the phone's screen casting panel. False when it has none.
  Future<bool> openCastSettings() async =>
      await _call<bool>('castSettings') ?? false;

  /// Asks Android to show the video in a floating window.
  Future<bool> enterPip({
    required int width,
    required int height,
    required bool playing,
    required bool autoEnter,
  }) async =>
      android &&
      (await _call<bool>('enterPip', {
            'width': width,
            'height': height,
            'playing': playing,
            'autoEnter': autoEnter,
          }) ??
          false);

  /// Keeps Android's automatic picture-in-picture rules up to date.
  Future<void> updatePip({
    required int width,
    required int height,
    required bool playing,
    required bool autoEnter,
  }) => _call('updatePip', {
    'width': width,
    'height': height,
    'playing': playing,
    'autoEnter': autoEnter,
  });

  /// Sets this window's brightness (0 to 1), or restores the system level
  /// with null. Other apps and the system setting are not changed.
  Future<void> setBrightness(double? value) =>
      _call('setBrightness', {'value': value ?? -1.0});

  /// The brightness the viewer sees (0 to 1): this window's override, or the
  /// system level while the window follows it. Null when unknown.
  Future<double?> brightness() async {
    final value = await _call<double>('getBrightness');
    return value == null || value < 0 ? null : value;
  }

  /// Android's media volume in its own steps, as (value, max). Null where the
  /// system volume is not available to PORTA.
  Future<(int, int)?> mediaVolume() async {
    final value = await _call<Map<Object?, Object?>>('getVolume');
    if (value case {'value': final int level, 'max': final int max}
        when max > 0) {
      return (level, max);
    }
    return null;
  }

  /// Sets Android's media volume without showing the system volume panel.
  Future<void> setMediaVolume(int value) =>
      _call('setVolume', {'value': value});

  /// Saves a PNG picture to Pictures/PORTA on Android. False where that is
  /// not possible.
  Future<bool> saveImage(Uint8List bytes, String name) async =>
      await _call<bool>('saveImage', {'bytes': bytes, 'name': name}) ?? false;

  /// A small JPEG of the frame near [at], for the seek swipe's preview.
  /// Android only; null elsewhere or when the frame cannot be read. Call
  /// [releasePreview] when the swipe ends.
  Future<Uint8List?> previewFrame(
    Uri reference,
    Duration at, {
    int width = 240,
  }) async {
    if (reference.scheme != 'file' && reference.scheme != 'content') {
      return null;
    }
    return _call<Uint8List>('previewFrame', {
      'uri': reference.toString(),
      'ms': at.inMilliseconds,
      'width': width,
    });
  }

  /// Closes the video file held open for [previewFrame].
  Future<void> releasePreview() => _call('releasePreview');

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    if (!android) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  void dispose() {
    if (android) _channel.setMethodCallHandler(null);
    _ownedThumbnails?.dispose();
    unawaited(_pip.close());
  }
}
