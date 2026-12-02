import 'dart:convert';

import '../files/file_access.dart';

final _srtCue = RegExp(
  r'^\d{2,}:\d{2}:\d{2},\d{3}[ \t]+-->[ \t]+\d{2,}:\d{2}:\d{2},\d{3}',
  multiLine: true,
);

final _vttCue = RegExp(
  r'^(?:\d{2,}:)?\d{2}:\d{2}\.\d{3}[ \t]+-->[ \t]+(?:\d{2,}:)?\d{2}:\d{2}\.\d{3}',
  multiLine: true,
);

/// Allows only named local SRT and VTT files within a fixed memory budget.
Future<String> readLocalSubtitle(SelectedFile selection) async {
  final extension = selection.details.extension;
  if (extension != 'srt' && extension != 'vtt') {
    throw const FormatException('Unsupported subtitle type');
  }
  final bytes = await selection.access.readAll(maxBytes: 1024 * 1024);
  final text = utf8.decode(bytes).replaceAll('\r\n', '\n');
  final valid = extension == 'srt'
      ? _srtCue.hasMatch(text)
      : (text.startsWith('WEBVTT\n') ||
                text.startsWith('WEBVTT ') ||
                text.startsWith('WEBVTT\t')) &&
            _vttCue.hasMatch(text);
  if (!valid || text.contains('\u0000')) {
    throw const FormatException('Invalid subtitle content');
  }
  return text;
}
