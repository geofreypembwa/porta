import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../documents/domain/document_format.dart';
import '../files/file_router.dart';
import '../images/domain/image_item.dart';
import '../images/formats/detect.dart';
import '../images/viewer_image.dart';
import '../media/media_format.dart';

/// What PORTA can open, stated from its own registries so the list cannot
/// drift from the viewers. "Recognized" means PORTA lists the file but cannot
/// open it yet.
class SupportedFormatsScreen extends StatelessWidget {
  const SupportedFormatsScreen({super.key});

  static const _fromSystem = {ImageFormat.heic, ImageFormat.avif};

  @override
  Widget build(BuildContext context) {
    final viewable = {
      for (final format in ImageFormat.values)
        if (systemPicturesSupported || !_fromSystem.contains(format))
          switch (format) {
            ImageFormat.heic when Platform.isAndroid =>
              'HEIC (Android 9 and later)',
            ImageFormat.avif when Platform.isAndroid =>
              'AVIF (Android 12 and later)',
            _ => format.label,
          },
    };
    final listedOnly = [
      for (final extension in imageExtensions.toList()..sort())
        if (!{
          'jpg',
          'jpeg',
          'png',
          'gif',
          'webp',
          'bmp',
          ...pictureExtensions,
          if (systemPicturesSupported) ...['heic', 'heif', 'avif'],
        }.contains(extension))
          extension.toUpperCase(),
    ];
    final audio = [
      for (final format in MediaFormat.values)
        if (!format.video) format.label,
    ];
    final video = [
      for (final format in MediaFormat.values)
        if (format.video) format.label,
    ];

    Widget block(String title, String body, {String? note}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(body),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(
              note,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );

    final byTier = <CapabilityTier, Map<DocumentFamily, List<String>>>{};
    for (final MapEntry(:key, :value) in documentFormats.entries) {
      byTier
          .putIfAbsent(value.tier, () => {})
          .putIfAbsent(value.family, () => [])
          .add(key.toUpperCase());
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Supported formats')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          block(
            'Images',
            viewable.join(', '),
            note: [
              'Camera RAW opens the preview the camera stored; Photoshop and '
                  'Krita files show their flattened picture.',
              if (listedOnly.isNotEmpty)
                'Listed but not opened here: ${listedOnly.join(', ')}.',
              'Orientation stored in JPEG files is respected.',
            ].join(' '),
          ),
          block(
            'Audio',
            audio.join(', '),
            note: 'Playback also accepts other common audio files. Tags and artwork are read from MP3, FLAC, Ogg, Opus, M4A, WAV and AIFF.',
          ),
          block(
            'Video',
            video.join(', '),
            note: 'Playback depends on the codecs inside the file. Embedded subtitles are read; SRT and WebVTT files beside a video are found by name.',
          ),
          block(
            'Archives',
            'ZIP (also JAR, APK, CBZ), TAR, 7z (also CB7), RAR (also CBR), GZIP, BZIP2, XZ',
            note: 'PORTA lists what is inside and opens one entry at a time. It does not unpack a whole archive, open password-protected entries.',
          ),
          for (final tier in CapabilityTier.values)
            if (byTier[tier] != null)
              block(
                'Documents · ${tier.label}',
                [
                  for (final family in DocumentFamily.values)
                    if (byTier[tier]![family] case final names?)
                      '${family.label}: ${(names..sort()).join(', ')}',
                ].join('\n'),
                note: tier == CapabilityTier.structured
                    ? 'Previews are simplified. Layout, fonts and some drawings can differ from the original program.'
                    : tier == CapabilityTier.unsupported
                    ? 'PORTA lists these files and says so when you open one.'
                    : null,
              ),
        ],
      ),
    );
  }
}
