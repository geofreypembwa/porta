import 'dart:convert';

import '../../shared/decode_text.dart';
import '../files/file_access.dart';

final _srtCue = RegExp(
  r'^\d{2,}:\d{2}:\d{2},\d{3}[ \t]+-->[ \t]+\d{2,}:\d{2}:\d{2},\d{3}',
  multiLine: true,
);

final _vttCue = RegExp(
  r'^(?:\d{2,}:)?\d{2}:\d{2}\.\d{3}[ \t]+-->[ \t]+(?:\d{2,}:)?\d{2}:\d{2}\.\d{3}',
  multiLine: true,
);

/// Allows only named local SRT, VTT, ASS and SSA files within a fixed memory
/// budget, in UTF-8, UTF-16 with a byte-order mark, or Latin-1. ASS and SSA
/// styling is dropped: their words and times come back as SRT.
Future<String> readLocalSubtitle(SelectedFile selection) async {
  final extension = selection.details.extension;
  if (!const {'srt', 'vtt', 'ass', 'ssa'}.contains(extension)) {
    throw const FormatException('Unsupported subtitle type');
  }
  final bytes = await selection.access.readAll(maxBytes: 1024 * 1024);
  var text = decodeText(bytes).text.replaceAll('\r\n', '\n');
  if (text.contains('\u0000')) {
    throw const FormatException('Invalid subtitle content');
  }
  final styled = extension == 'ass' || extension == 'ssa';
  if (styled) text = _plainSrt(text);
  final valid = extension == 'vtt'
      ? (text.startsWith('WEBVTT\n') ||
                text.startsWith('WEBVTT ') ||
                text.startsWith('WEBVTT\t')) &&
            _vttCue.hasMatch(text)
      : _srtCue.hasMatch(text);
  if (!valid) throw const FormatException('Invalid subtitle content');
  return text;
}

final _assTime = RegExp(r'^(\d{1,2}):(\d{2}):(\d{2})\.(\d{2})$');
final _assTags = RegExp(r'\{[^}]*\}');

String? _srtTime(String value) {
  final match = _assTime.firstMatch(value.trim());
  if (match == null) return null;
  return '${match[1]!.padLeft(2, '0')}:${match[2]}:${match[3]},${match[4]}0';
}

/// The dialogue of an ASS or SSA script as SRT, in time order.
String _plainSrt(String script) {
  var columns = const <String>[];
  var events = false;
  final cues = <(String, String, String)>[];
  for (final line in const LineSplitter().convert(script)) {
    if (line.startsWith('[')) {
      events = line.trim().toLowerCase() == '[events]';
    } else if (events && line.startsWith('Format:')) {
      columns = [
        for (final name in line.substring(7).split(','))
          name.trim().toLowerCase(),
      ];
    } else if (events && line.startsWith('Dialogue:')) {
      final start = columns.indexOf('start');
      final end = columns.indexOf('end');
      // The words come last and may hold commas of their own.
      if (start < 0 || end < 0 || columns.last != 'text') continue;
      final parts = line.substring(9).split(',');
      if (parts.length < columns.length) continue;
      final from = _srtTime(parts[start]);
      final to = _srtTime(parts[end]);
      var words = parts.sublist(columns.length - 1).join(',');
      // A drawing is shapes, not words.
      if (words.contains(r'\p1')) continue;
      words = words
          .replaceAll(_assTags, '')
          .replaceAll(r'\N', '\n')
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\h', ' ')
          .split('\n')
          .where((part) => part.trim().isNotEmpty)
          .join('\n');
      if (from != null && to != null && words.isNotEmpty) {
        cues.add((from, to, words));
      }
    }
  }
  cues.sort((a, b) => a.$1.compareTo(b.$1));
  return [
    for (final (index, cue) in cues.indexed)
      '${index + 1}\n${cue.$1} --> ${cue.$2}\n${cue.$3}\n',
  ].join('\n');
}
