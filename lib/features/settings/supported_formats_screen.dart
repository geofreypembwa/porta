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
              'RAW, Photoshop and Krita files show a flat preview.',
              if (listedOnly.isNotEmpty)
                'Listed but not opened here: ${listedOnly.join(', ')}.',
            ].join(' '),
          ),
          block(
            'Audio',
            audio.join(', '),
            note: 'Other common audio files may play too.',
          ),
          block(
            'Video',
            video.join(', '),
            note: 'Some videos may not play on every device.',
          ),
          block(
            'Archives',
            'ZIP (also JAR, APK, CBZ), TAR, 7z (also CB7), RAR (also CBR), GZIP, BZIP2, XZ',
            note: 'Opens one file at a time. Password-protected files can’t be opened.',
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
                    ? 'Layout and fonts can differ from the original.'
                    : null,
              ),
        ],
      ),
    );
  }
}
