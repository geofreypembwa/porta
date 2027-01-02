import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../shared/file_labels.dart';
import '../../../shared/messages.dart';
import '../../online/network_gateway.dart';
import '../../online/online_feature.dart';
import '../../online/presentation/stream_screen.dart';
import '../../online/stream_player.dart';
import '../dlna.dart';

/// One folder of a media server. Read-only: a file is played or shown, never
/// saved or changed.
class MediaFolderScreen extends StatefulWidget {
  const MediaFolderScreen({
    super.key,
    required this.client,
    required this.server,
    required this.id,
    required this.title,
    this.session = EngineStreamSession.new,
  });

  final DlnaClient client;
  final MediaServer server;
  final String id;
  final String title;
  final StreamSessionFactory session;

  @override
  State<MediaFolderScreen> createState() => _MediaFolderScreenState();
}

class _MediaFolderScreenState extends State<MediaFolderScreen> {
  MediaListing? _listing;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _problem = null);
    try {
      final listing = await widget.client.browse(widget.server, widget.id);
      if (mounted) setState(() => _listing = listing);
    } on OnlineFailure catch (failure) {
      if (mounted) setState(() => _problem = failure.message);
    }
  }

  Future<void> _open(MediaEntry entry) async {
    final navigator = Navigator.of(context);
    try {
      switch (entry.kind) {
        case MediaEntryKind.folder:
          await navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => MediaFolderScreen(
                client: widget.client,
                server: widget.server,
                id: entry.id,
                title: entry.title,
                session: widget.session,
              ),
            ),
          );
        case MediaEntryKind.video || MediaEntryKind.audio:
          final address = await widget.client.gate.resolve(entry.url!);
          await navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => StreamScreen(
                address: address,
                title: entry.title,
                feature: OnlineFeature.homeNetwork,
                session: widget.session,
              ),
            ),
          );
        case MediaEntryKind.image:
          await navigator.push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  _PictureScreen(client: widget.client, entry: entry),
            ),
          );
        case MediaEntryKind.other:
          showMessage(context, 'PORTA can’t open this from a server yet.');
      }
    } on OnlineFailure catch (failure) {
      if (mounted) showMessage(context, failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: _problem != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_problem!, textAlign: TextAlign.center),
                  ),
                  OutlinedButton(
                    onPressed: () => unawaited(_load()),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            )
          : listing == null
          ? const Center(
              child: CircularProgressIndicator(semanticsLabel: 'Loading'),
            )
          : listing.entries.isEmpty
          ? const Center(child: Text('This folder is empty.'))
          : ListView.builder(
              padding: EdgeInsets.only(
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: listing.entries.length + (listing.more ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == listing.entries.length) {
                  return ListTile(
                    title: Text('Showing the first ${listing.entries.length}.'),
                  );
                }
                final entry = listing.entries[i];
                final details = [
                  if (entry.length case final length?) _time(length),
                  if (entry.size != null) sizeLabel(entry.size),
                ].join(' · ');
                return ListTile(
                  leading: Icon(switch (entry.kind) {
                    MediaEntryKind.folder => Icons.folder_outlined,
                    MediaEntryKind.video => Icons.movie_outlined,
                    MediaEntryKind.audio => Icons.music_note_outlined,
                    MediaEntryKind.image => Icons.image_outlined,
                    MediaEntryKind.other => Icons.insert_drive_file_outlined,
                  }),
                  title: Text(entry.title),
                  subtitle: details.isEmpty ? null : Text(details),
                  onTap: () => unawaited(_open(entry)),
                );
              },
            ),
    );
  }

  static String _time(Duration length) {
    String two(int n) => '$n'.padLeft(2, '0');
    final minutes = length.inMinutes % 60;
    final seconds = two(length.inSeconds % 60);
    return length.inHours > 0
        ? '${length.inHours}:${two(minutes)}:$seconds'
        : '$minutes:$seconds';
  }
}

/// A picture from a media server, kept only while it is on screen.
class _PictureScreen extends StatefulWidget {
  const _PictureScreen({required this.client, required this.entry});

  final DlnaClient client;
  final MediaEntry entry;

  @override
  State<_PictureScreen> createState() => _PictureScreenState();
}

class _PictureScreenState extends State<_PictureScreen> {
  /// A larger picture is not fetched.
  static const _maxBytes = 30 << 20;

  Uint8List? _bytes;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final response = await widget.client.gate.send(
        widget.entry.url!,
        sends: 'a request for a picture you opened',
        maxBytes: _maxBytes,
      );
      if (mounted) {
        setState(() => _bytes = Uint8List.fromList(response.body));
      }
    } on OnlineFailure catch (failure) {
      if (mounted) setState(() => _problem = failure.message);
    }
  }

  static const _unreadable = Text(
    'This picture could not be shown.',
    style: TextStyle(color: Colors.white),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text(widget.entry.title),
    ),
    body: SafeArea(
      child: Center(
        child: switch (_bytes) {
          final bytes? => InteractiveViewer(
            maxScale: 8,
            child: Image.memory(
              bytes,
              // Keeps a huge picture from filling the memory.
              cacheWidth: 2048,
              errorBuilder: (_, _, _) => _unreadable,
            ),
          ),
          null when _problem != null => Text(
            _problem!,
            style: const TextStyle(color: Colors.white),
          ),
          null => const CircularProgressIndicator(
            semanticsLabel: 'Loading',
            color: Colors.white,
          ),
        },
      ),
    ),
  );
}
