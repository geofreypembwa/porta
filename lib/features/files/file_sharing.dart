import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('porta/file_picker');

/// Whether this platform has a system share sheet PORTA can reach.
bool get canShareFiles => Platform.isAndroid;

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
