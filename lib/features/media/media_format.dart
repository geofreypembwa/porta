import 'dart:convert';
import 'dart:typed_data';

enum MediaFormat {
  wav('WAV'),
  flac('FLAC'),
  mp3('MP3'),
  oggAudio('Ogg audio'),
  m4a('MPEG-4 audio'),
  aac('AAC'),
  wma('Windows Media audio'),
  aiff('AIFF'),
  ape("Monkey's Audio"),
  wavPack('WavPack'),
  mka('Matroska audio'),
  mp4('MP4', video: true),
  mov('QuickTime', video: true),
  webm('WebM', video: true),
  matroska('Matroska', video: true),
  avi('AVI', video: true),
  threeGp('3GP', video: true),
  wmv('Windows Media', video: true),
  flv('Flash video', video: true),
  mpegTs('MPEG transport stream', video: true),
  mpegPs('MPEG video', video: true),
  ogv('Ogg video', video: true);

  const MediaFormat(this.label, {this.video = false});
  final String label;
  final bool video;
}

/// The format of a file from its first bytes. [extension] only settles what
/// the bytes leave open: a container that holds sound or pictures, and
/// TypeScript, which shares `.ts` with video.
MediaFormat? detectMediaFormat(Uint8List bytes, {String? extension}) {
  final header = latin1.decode(bytes);
  if (bytes.length >= 12 &&
      header.startsWith('RIFF') &&
      header.startsWith('WAVE', 8)) {
    return MediaFormat.wav;
  }
  if (header.startsWith('fLaC')) return MediaFormat.flac;
  if (header.startsWith('ID3')) return MediaFormat.mp3;
  // AAC in ADTS frames: the same sync as MPEG audio, with no layer.
  if (bytes.length >= 7 &&
      bytes[0] == 0xff &&
      (bytes[1] & 0xf6) == 0xf0 &&
      (bytes[2] >> 2 & 0x0f) <= 12) {
    return MediaFormat.aac;
  }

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

  if (header.startsWith('OggS')) {
    // A film's sound is Vorbis too, so look for its pictures first.
    if (header.contains('\x80theora')) return MediaFormat.ogv;
    if (header.contains('OpusHead') ||
        header.contains('\x01vorbis') ||
        header.contains('Speex   ') ||
        header.contains('\x7fFLAC')) {
      return MediaFormat.oggAudio;
    }
  }
  if (bytes.length >= 12 &&
      header.startsWith('FORM') &&
      (header.startsWith('AIFF', 8) || header.startsWith('AIFC', 8))) {
    return MediaFormat.aiff;
  }
  // Both marks are words a text could start with, so the version is checked.
  if (bytes.length >= 10 && header.startsWith('MAC ')) {
    final version = bytes[4] | bytes[5] << 8;
    if (version >= 3000 && version < 5000) return MediaFormat.ape;
  }
  if (bytes.length >= 10 &&
      header.startsWith('wvpk') &&
      bytes[9] == 0x04 &&
      bytes[8] <= 0x10) {
    return MediaFormat.wavPack;
  }
  if (header.startsWith('FLV\x01')) return MediaFormat.flv;
  // The ASF mark says nothing of what is inside.
  if (header.startsWith(
    '\x30\x26\xb2\x75\x8e\x66\xcf\x11\xa6\xd9\x00\xaa\x00\x62\xce\x6c',
  )) {
    return extension == 'wma' ? MediaFormat.wma : MediaFormat.wmv;
  }
  if (header.startsWith('\x00\x00\x01\xba') ||
      header.startsWith('\x00\x00\x01\xb3')) {
    return MediaFormat.mpegPs;
  }
  // Transport packets repeat their mark every 188 bytes, or every 192 with a
  // time stamp in front. `.ts` is also TypeScript, so the name has to agree.
  bool syncs(int first, int step) =>
      bytes.length > first + step &&
      bytes[first] == 0x47 &&
      bytes[first + step] == 0x47;
  if (const {'ts', 'mts', 'm2ts'}.contains(extension) &&
      (syncs(0, 188) || syncs(4, 192))) {
    return MediaFormat.mpegTs;
  }
  if (bytes.length >= 12 &&
      header.startsWith('RIFF') &&
      header.startsWith('AVI ', 8)) {
    return MediaFormat.avi;
  }
  if (header.startsWith('\x1a\x45\xdf\xa3')) {
    // EBML is shared by several formats. Check the DocType element too.
    if (header.contains('\x42\x82\x84webm')) return MediaFormat.webm;
    if (header.contains('\x42\x82\x88matroska')) {
      return extension == 'mka' ? MediaFormat.mka : MediaFormat.matroska;
    }
  }
  if (bytes.length >= 12 && header.startsWith('ftyp', 4)) {
    final brand = header.substring(8, 12);
    if (brand == 'qt  ') return MediaFormat.mov;
    if (brand == 'M4A ' || brand == 'M4B ') return MediaFormat.m4a;
    final soundOnly = const {'m4a', 'm4b', '3ga'}.contains(extension);
    if (brand.startsWith('3g')) {
      return soundOnly ? MediaFormat.m4a : MediaFormat.threeGp;
    }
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
      'M4V ',
      'M4VH',
      'M4VP',
      'MSNV',
      'f4v ',
    }.contains(brand)) {
      return soundOnly ? MediaFormat.m4a : MediaFormat.mp4;
    }
  }
  return null;
}

/// Names that promise sound or video, so a file that is neither is reported as
/// damaged rather than unknown. `ts` is left out: it is also TypeScript.
const mediaExtensions = {
  'wav', 'flac', 'mp3', 'ogg', 'oga', 'opus', 'm4a', 'm4b', 'aac', 'wma', //
  'aif', 'aiff', 'aifc', 'ape', 'wv', 'mka', //
  'mp4', 'm4v', 'mkv', 'webm', 'mov', 'avi', '3gp', 'wmv', 'asf', 'flv', //
  'mts', 'm2ts', 'mpg', 'mpeg', 'ogv',
};

/// Formats a media duration as `m:ss` or `h:mm:ss`.
String playbackTime(Duration time) {
  final minutes = time.inMinutes.remainder(60);
  final seconds = time.inSeconds.remainder(60).toString().padLeft(2, '0');
  return time.inHours == 0
      ? '$minutes:$seconds'
      : '${time.inHours}:${minutes.toString().padLeft(2, '0')}:$seconds';
}
