import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

const _channel = MethodChannel('porta/file_picker');

/// Whether this platform has a system share sheet PORTA can reach.
bool get canShareFiles => debugShareAvailable ?? Platform.isAndroid;

/// Lets tests pretend the share sheet exists on this platform.
@visibleForTesting
bool? debugShareAvailable;

/// Opens the system share sheet for [files]. The files stay where they are;
/// only the apps the person picks receive read access. Returns false when
/// nothing could be shared.
Future<bool> shareFiles(List<Uri> files) async {
  if (!canShareFiles || files.isEmpty) return false;
  try {
    final shared = await _channel.invokeMethod<bool>('shareFiles', {
      'uris': [for (final file in files.take(100)) file.toString()],
    });
    return shared == true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Opens the system share sheet with [text]. Returns false when nothing could
/// be shared.
Future<bool> shareText(String text) async {
  if (!canShareFiles || text.trim().isEmpty) return false;
  try {
    final shared = await _channel.invokeMethod<bool>('shareText', {
      'text': text.length > 4000 ? text.substring(0, 4000) : text,
    });
    return shared == true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Offers the file at [file] to other apps that can open it, through the
/// system "Open with" list. Returns false when there is no such list or no
/// app can open it.
Future<bool> openFileWith(Uri file, {String? mimeType}) async {
  if (!canShareFiles) return false;
  try {
    final opened = await _channel.invokeMethod<bool>('openWith', {
      'uri': file.toString(),
      'mimeType': ?mimeType,
    });
    return opened == true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
