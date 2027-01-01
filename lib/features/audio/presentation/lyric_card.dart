import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../../shared/messages.dart';
import '../../files/file_actions.dart' show couldNotShare;
import '../../files/file_sharing.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';

/// Where the picture is written before it is shared. Android only lets PORTA
/// share from shared storage, so this is its own cache folder there.
@visibleForTesting
Future<Directory?> Function() lyricCardFolder = () async =>
    (await getExternalCacheDirectories())?.firstOrNull;

/// Lets the listener pick a line, see it as a picture with the song's title
/// and cover, and share that picture. Nothing leaves the device until they
/// choose where to send it.
Future<void> shareLyricLine(
  BuildContext context,
  AudioTrack track,
  Lyrics lyrics,
) async {
  final lines = [
    for (final line in lyrics.lines)
      if (line.text.trim().isNotEmpty) line.text.trim(),
  ];
  final line = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Share a line')),
            for (final line in lines)
              ListTile(
                title: Text(line),
                onTap: () => Navigator.pop(context, line),
              ),
          ],
        ),
      ),
    ),
  );
  if (line == null || !context.mounted) return;
  final audio = AudioScope.of(context);
  final cover = await audio.artworkFor(track);
  if (!context.mounted) return;
  // Decoded before it is drawn, or the picture would be taken without it.
  if (cover != null) {
    await precacheImage(MemoryImage(cover), context, onError: (_, _) {});
    if (!context.mounted) return;
  }
  final messages = ScaffoldMessenger.of(context);
  final picture = await showDialog<Uint8List>(
    context: context,
    builder: (_) => _CardPreview(
      line: line,
      title: track.tags.title ?? track.title,
      artist: track.tags.artist,
      cover: cover,
    ),
  );
  if (picture == null) return;
  var shared = false;
  try {
    final folder = await lyricCardFolder();
    if (folder != null) {
      // One picture at a time: the last one is written over.
      final file = File('${folder.path}/lyric.png');
      await folder.create(recursive: true);
      await file.writeAsBytes(picture, flush: true);
      shared = await shareFiles([file.uri]);
    }
  } on FileSystemException {
    // Said below.
  }
  if (!shared) messages.say(couldNotShare);
}

class _CardPreview extends StatefulWidget {
  const _CardPreview({
    required this.line,
    required this.title,
    this.artist,
    this.cover,
  });

  final String line;
  final String title;
  final String? artist;
  final Uint8List? cover;

  @override
  State<_CardPreview> createState() => _CardPreviewState();
}

class _CardPreviewState extends State<_CardPreview> {
  final _boundary = GlobalKey();
  var _taking = false;

  Future<void> _share() async {
    if (_taking) return;
    _taking = true;
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (mounted) Navigator.pop(context, data?.buffer.asUint8List());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    contentPadding: const EdgeInsets.all(16),
    content: SizedBox(
      width: 320,
      child: FittedBox(
        child: RepaintBoundary(
          key: _boundary,
          child: LyricCard(
            line: widget.line,
            title: widget.title,
            artist: widget.artist,
            cover: widget.cover,
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        icon: const Icon(Icons.share_outlined),
        label: const Text('Share'),
        onPressed: () => unawaited(_share()),
      ),
    ],
  );
}

/// The picture itself: the line, large, over the blurred cover, signed with
/// the song. It is always the same size, whatever the phone's text size.
class LyricCard extends StatelessWidget {
  const LyricCard({
    super.key,
    required this.line,
    required this.title,
    this.artist,
    this.cover,
  });

  final String line;
  final String title;
  final String? artist;
  final Uint8List? cover;

  Widget _art(Uint8List bytes, {double? size}) => Image.memory(
    bytes,
    width: size,
    height: size,
    fit: BoxFit.cover,
    gaplessPlayback: true,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => SizedBox.square(dimension: size),
  );

  @override
  Widget build(BuildContext context) {
    final cover = this.cover;
    return MediaQuery.withNoTextScaling(
      child: SizedBox(
        width: 360,
        height: 450,
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF15171C)),
              if (cover != null)
                ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Transform.scale(scale: 1.3, child: _art(cover)),
                ),
              // White words stay readable over a bright cover.
              const ColoredBox(color: Color(0xA6000000)),
              Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.format_quote,
                      color: Colors.white54,
                      size: 40,
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        // A long line shrinks to fit rather than being cut.
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: SizedBox(
                            width: 304,
                            child: Text(
                              line,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 32,
                                height: 1.25,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        if (cover != null) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: _art(cover, size: 56),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (artist case final artist?)
                                Text(
                                  artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 14,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
