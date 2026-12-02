import 'dart:convert';
import 'dart:typed_data';

enum MediaFormat {
  wav('WAV'),
  flac('FLAC'),
  mp3('MP3'),
  oggAudio('Ogg audio'),
  m4a('MPEG-4 audio'),
  mp4('MP4', video: true),
  mov('QuickTime', video: true),
  webm('WebM', video: true),
  matroska('Matroska', video: true),
  avi('AVI', video: true);

  const MediaFormat(this.label, {this.video = false});
  final String label;
  final bool video;
}

MediaFormat? detectMediaFormat(Uint8List bytes) {
  final header = latin1.decode(bytes);
  if (bytes.length >= 12 &&
      header.startsWith('RIFF') &&
      header.startsWith('WAVE', 8)) {
    return MediaFormat.wav;
  }
  if (header.startsWith('fLaC')) return MediaFormat.flac;
  if (header.startsWith('ID3')) return MediaFormat.mp3;

  // MPEG audio sync, with reserved version, layer, bitrate and rate excluded.
  if (bytes.length >= 4 &&
      bytes[0] == 0xff &&
      (bytes[1] & 0xe0) == 0xe0 &&
      (bytes[1] & 0x18) != 0x08 &&
      (bytes[1] & 0x06) != 0 &&
      (bytes[2] & 0xf0) != 0xf0 &&
      (bytes[2] & 0x0c) != 0x0c) {
    return MediaFormat.mp3;
  }

  if (header.startsWith('OggS') &&
      (header.contains('OpusHead') || header.contains('\x01vorbis'))) {
    return MediaFormat.oggAudio;
  }
  if (bytes.length >= 12 &&
      header.startsWith('ftyp', 4) &&
      header.startsWith('M4A ', 8)) {
    return MediaFormat.m4a;
  }
  if (bytes.length >= 12 &&
      header.startsWith('RIFF') &&
      header.startsWith('AVI ', 8)) {
    return MediaFormat.avi;
  }
  if (header.startsWith('\x1a\x45\xdf\xa3')) {
    // EBML is shared by several formats. Check the DocType element too.
    if (header.contains('\x42\x82\x84webm')) return MediaFormat.webm;
    if (header.contains('\x42\x82\x88matroska')) return MediaFormat.matroska;
  }
  if (bytes.length >= 12 && header.startsWith('ftyp', 4)) {
    final brand = header.substring(8, 12);
    if (brand == 'qt  ') return MediaFormat.mov;
    if (const {
      'isom',
      'iso2',
      'iso4',
      'iso5',
      'iso6',
      'mp41',
      'mp42',
      'avc1',
      'dash',
    }.contains(brand)) {
      return MediaFormat.mp4;
    }
  }
  return null;
}

/// Formats a media duration as `m:ss` or `h:mm:ss`.
String playbackTime(Duration time) {
  final minutes = time.inMinutes.remainder(60);
  final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
  return time.inHours == 0
      ? '$minutes:$seconds'
      : '${time.inHours}:${minutes.toString().padLeft(2, '0')}:$seconds';
}
