import 'dart:io';

import 'package:flutter/services.dart';

import '../exif_info.dart';

/// PORTA's native picture helpers. Android makes and keeps small versions
/// itself; elsewhere they are decoded in Dart and [thumbnail] returns null.
class ImagePlatform {
  ImagePlatform({MethodChannel? channel, bool? android})
    : _channel = channel ?? const MethodChannel('porta/images'),
      android = android ?? Platform.isAndroid;

  final MethodChannel _channel;
  final bool android;

  static const _exifBytes = 128 * 1024;

  /// The path of a kept small version of a picture, or null when none can be
  /// made. [size] is the length of its short edge in pixels.
  Future<String?> thumbnail(Uri reference, {int size = 320}) =>
      _call('thumbnail', {'uri': reference.toString(), 'size': size});

  Future<void> clearThumbnails() => _call('clearThumbnails');

  /// Makes [reference] the wallpaper of the home screen, the lock screen or
  /// both. False when the system would not.
  Future<bool> setWallpaper(
    Uri reference, {
    required bool home,
    required bool lock,
  }) async =>
      await _call<bool>('setWallpaper', {
        'uri': reference.toString(),
        'home': home,
        'lock': lock,
      }) ??
      false;

  /// [rgba] pixels as a JPEG with the camera's date from [source], or null
  /// where the system cannot write one. Where the photo was taken is left out,
  /// so an edited copy does not carry it along when shared.
  Future<Uint8List?> encodeJpeg(
    Uint8List rgba, {
    required int width,
    required int height,
    required Uri source,
  }) => _call('encodeJpeg', {
    'pixels': rgba,
    'width': width,
    'height': height,
    'uri': source.toString(),
  });

  /// The camera's own date text for each of [references], in the same order.
  /// Empty where a picture has none; null when they could not be asked for.
  Future<List<String>?> datesTaken(List<Uri> references) async {
    if (android) {
      final dates = await _call<List<Object?>>('datesTaken', {
        'uris': [for (final reference in references) reference.toString()],
      });
      if (dates == null || dates.length != references.length) return null;
      return [for (final date in dates) date is String ? date : ''];
    }
    return [for (final reference in references) await _readDate(reference)];
  }

  static Future<String> _readDate(Uri reference) async {
    if (reference.scheme != 'file') return '';
    try {
      final handle = await File.fromUri(reference).open();
      try {
        final Uint8List bytes = await handle.read(_exifBytes);
        final exif = readExif(bytes);
        return exif.dateTaken ?? exif.dateTime ?? '';
      } finally {
        await handle.close();
      }
    } on FileSystemException {
      return '';
    }
  }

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
}
