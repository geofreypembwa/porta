import 'package:material_ui/material_ui.dart';

import '../audio_services.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';

/// Edits how a track is shown in PORTA: title, artist, album and the other
/// grouping details. Edits are saved in PORTA only. The audio file is never
/// changed, and Reset returns to the details read from the file.
Future<void> editTrackDetails(BuildContext context, AudioTrack track) async {
  final audio = AudioScope.of(context);
  final library = audio.loadedLibrary;
  final fileTags = library?.fileTags(track.reference) ?? track.tags;
  final current = audio.store.trackOverride(track.reference);
  final result = await showDialog<_EditResult>(
    context: context,
    builder: (_) => TrackDetailsDialog(
      track: track,
      fileTags: fileTags,
      shown: current == null ? fileTags : fileTags.overriddenBy(current),
      edited: current != null,
    ),
  );
  if (result == null || !context.mounted) return;
  final saved = await runAudioAction(
    context,
    () => audio.store.setOverride(
      track.reference,
      result.reset ? AudioTags.empty : result.tags,
    ),
    success: result.reset
        ? 'Showing the details from the file again.'
        : 'Saved in PORTA. The file was not changed.',
  );
  if (saved) library?.refreshOverrides();
}

class _EditResult {
  const _EditResult(this.tags, {this.reset = false});
  final AudioTags tags;
  final bool reset;
}

class TrackDetailsDialog extends StatefulWidget {
  const TrackDetailsDialog({
    super.key,
    required this.track,
    required this.fileTags,
    required this.shown,
    required this.edited,
  });

  final AudioTrack track;
  final AudioTags fileTags;
  final AudioTags shown;
  final bool edited;

  @override
  State<TrackDetailsDialog> createState() => _TrackDetailsDialogState();
}

class _TrackDetailsDialogState extends State<TrackDetailsDialog> {
  // The dialog owns its controllers and disposes them with its State, after
  // the route has finished closing (see AUD-F01).
  late final _fields = <String, TextEditingController>{
    'Title': TextEditingController(text: widget.shown.title ?? ''),
    'Artist': TextEditingController(text: widget.shown.artist ?? ''),
    'Album': TextEditingController(text: widget.shown.album ?? ''),
    'Album artist': TextEditingController(text: widget.shown.albumArtist ?? ''),
    'Genre': TextEditingController(text: widget.shown.genre ?? ''),
    'Composer': TextEditingController(text: widget.shown.composer ?? ''),
    'Year': TextEditingController(text: widget.shown.year?.toString() ?? ''),
    'Track number': TextEditingController(
      text: widget.shown.track?.toString() ?? '',
    ),
    'Disc number': TextEditingController(
      text: widget.shown.disc?.toString() ?? '',
    ),
  };
  String? _error;

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Only values that differ from the file are saved as edits, so a later
  /// change to the file still shows through for untouched fields.
  AudioTags? _edits() {
    String? text(String label, String? fromFile) {
      final value = _fields[label]!.text.trim();
      if (value.isEmpty || value == fromFile) return null;
      return value.length > 200 ? value.substring(0, 200) : value;
    }

    int? number(String label, int? fromFile, int max) {
      final raw = _fields[label]!.text.trim();
      if (raw.isEmpty) return null;
      final value = int.tryParse(raw);
      if (value == null || value < 1 || value > max) {
        throw FormatException('$label must be a whole number from 1 to $max.');
      }
      return value == fromFile ? null : value;
    }

    final file = widget.fileTags;
    try {
      return AudioTags(
        title: text('Title', file.title),
        artist: text('Artist', file.artist),
        album: text('Album', file.album),
        albumArtist: text('Album artist', file.albumArtist),
        genre: text('Genre', file.genre),
        composer: text('Composer', file.composer),
        year: number('Year', file.year, 9999),
        track: number('Track number', file.track, 9999),
        disc: number('Disc number', file.disc, 999),
      );
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final numeric = {'Year', 'Track number', 'Disc number'};
    return AlertDialog(
      title: const Text('Edit track details'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Saved in PORTA only. The audio file is not changed.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final MapEntry(key: label, value: controller) in _fields.entries)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                controller: controller,
                maxLength: numeric.contains(label) ? 4 : 200,
                keyboardType: numeric.contains(label)
                    ? TextInputType.number
                    : TextInputType.text,
                decoration: InputDecoration(
                  labelText: label,
                  counterText: '',
                  hintText: label == 'Title' ? widget.track.filename : null,
                ),
              ),
            ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        if (widget.edited)
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              const _EditResult(AudioTags.empty, reset: true),
            ),
            child: const Text('Reset to file'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final edits = _edits();
            if (edits != null) Navigator.pop(context, _EditResult(edits));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
