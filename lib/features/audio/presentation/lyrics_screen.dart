import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../files/file_sharing.dart';
import '../../files/system_file_picker.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../data/lyrics_embed.dart';
import '../data/lyrics_file.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import 'change_lyrics_screen.dart';
import 'find_lyrics_online.dart';
import 'lyric_card.dart';
import 'lyrics_stage_screen.dart';
import 'lyrics_sync_screen.dart';
import 'lyrics_view.dart';
import '../../../shared/messages.dart';

/// Picks an offline `.lrc` or text lyrics file, validates it, and persists
/// it in [AudioStore] for [track] without altering the audio file.
Future<Lyrics?> pickAndSaveOfflineLyrics(
  BuildContext context,
  AudioTrack track, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
  Future<bool> Function(String text)? confirm,
}) async {
  final file = await pickFile();
  if (file == null) return null;
  try {
    final bytes = await file.access.readAll(maxBytes: 512 * 1024);
    final text = utf8.decode(bytes, allowMalformed: true);
    final parsed = parseLyrics(text);
    if (!context.mounted) return null;
    if (parsed.isEmpty) {
      showMessage(context, 'That file has no lyrics PORTA can read.');
      return null;
    }
    if (confirm != null && !(await confirm(text) && context.mounted)) {
      return null;
    }
    final store = AudioScope.of(context).store;
    final saved = await runAudioAction(
      context,
      () => store.setAddedLyrics(
        track.reference,
        text,
        sourceName: file.details.name,
      ),
      success: 'Added offline lyrics for ${track.title}.',
    );
    return saved ? parsed : null;
  } on FileReadException {
    if (context.mounted) {
      showMessage(
        context,
        'Lyrics files must be 512 KB or smaller and readable.',
      );
    }
    return null;
  } finally {
    await file.releaseSelection?.call();
  }
}

/// The times just written into a file already carry the song's timing. Where
/// PORTA now shows those, or lyrics added in PORTA, it must not apply the
/// timing a second time.
Future<void> _timingWritten(
  AudioStore store,
  Uri song,
  String written, {
  required bool shownAreAdded,
}) async {
  if (store.lyricsTiming(song).isNone) return;
  try {
    final added = shownAreAdded ? store.addedLyricsFor(song) : null;
    if (added != null) {
      await store.setAddedLyrics(song, written, sourceName: added.sourceName);
    }
    await store.setLyricsTiming(song, LyricsTiming.none);
  } on AudioStoreFailure {
    // The file is written; only PORTA's own timing is left to reset by hand.
  } on AudioStoreLimit {
    // As above.
  }
}

/// "Save lyrics file": writes [lyrics], with the timing set for the song, as a
/// `.lrc` file beside it. One that is already there is replaced only once the
/// listener agrees, and is kept as a backup (ADR-023). True when the file was
/// written.
Future<bool> saveLyricsFile(
  BuildContext context,
  AudioTrack track,
  Lyrics lyrics,
) async {
  if (track.reference.scheme != 'file') return false;
  final audio = AudioScope.of(context);
  final messages = ScaffoldMessenger.of(context);
  final path = track.reference.toFilePath();
  final written = formatLrc(lyrics, audio.store.lyricsTiming(track.reference));
  var result = await saveLyricsBeside(path, written);
  if (result == LyricsFileResult.exists) {
    final there = await lyricsFileBeside(path);
    if (there == null || !context.mounted) return false;
    final name = there.substring(there.lastIndexOf(RegExp(r'[/\\]')) + 1);
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Replace $name?'),
        content: const Text('The old file is kept as a backup.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (agreed != true) return false;
    result = await saveLyricsBeside(path, written, replace: true);
  }
  final done =
      result == LyricsFileResult.saved || result == LyricsFileResult.replaced;
  if (done) {
    final shown = await audio.loadedLibrary?.lyricsShownFrom(track);
    // Words inside the song keep their own timing: they were not written.
    if (shown != LyricsSource.song) {
      await _timingWritten(
        audio.store,
        track.reference,
        written,
        shownAreAdded: shown == LyricsSource.added,
      );
    }
    audio.loadedLibrary?.lyricsFileSaved(track);
  }
  messages.say(switch (result) {
    LyricsFileResult.saved => 'Saved a lyrics file beside the song.',
    LyricsFileResult.replaced => 'Replaced the lyrics file.',
    LyricsFileResult.exists => 'The lyrics file there was left as it is.',
    LyricsFileResult.failed =>
      'PORTA could not write a file in this song’s folder.',
  });
  return done;
}

/// "Add lyrics to song file": once the listener agrees, writes [lyrics] into
/// the MP3 or FLAC file itself. True when the file was changed.
Future<bool> addLyricsToSong(
  BuildContext context,
  AudioTrack track,
  Lyrics lyrics,
) async {
  if (track.reference.scheme != 'file') return false;
  final audio = AudioScope.of(context);
  final messages = ScaffoldMessenger.of(context);
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('lyrics-into-file'),
      scrollable: true,
      title: const Text('Add lyrics to the song file?'),
      content: Text(
        'This changes the song file itself. PORTA writes a new copy beside it, '
        'checks that the sound is identical and the lyrics read back, and only '
        'then puts it in place of the original. Lyrics already in the file are '
        'replaced.'
        '${lyrics.synced ? ' Some players show the timestamps as part of the words.' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Change the file'),
        ),
      ],
    ),
  );
  if (agreed != true) return false;
  final path = track.reference.toFilePath();
  final written = formatLrc(lyrics, audio.store.lyricsTiming(track.reference));
  messages.say('Adding the lyrics…');
  final result = await embedLyrics(path, written);
  if (result == EmbedResult.written) {
    await audio.loadedLibrary?.songRewritten(track);
    // A lyrics file that is still what PORTA shows keeps its timing.
    final shown = await audio.loadedLibrary?.lyricsShownFrom(track);
    if (shown != LyricsSource.file) {
      await _timingWritten(
        audio.store,
        track.reference,
        written,
        shownAreAdded: shown == LyricsSource.added,
      );
    }
  }
  messages.say(switch (result) {
    EmbedResult.written => 'Added the lyrics to the song file.',
    EmbedResult.unsupported =>
      'PORTA cannot safely change this file, so it was left as it is.',
    EmbedResult.tooLong => 'These lyrics are too long to add to the file.',
    EmbedResult.failed =>
      'The lyrics could not be added. The song file is as it was.',
  });
  return result == EmbedResult.written;
}

/// Offline lyrics from a matching `.lrc` file, embedded tags, or a lyrics file
/// the listener opens, or, only when the listener asks and has switched it
/// on, lyrics found online. The audio file changes only when the listener
/// asks for "Add lyrics to song file".
///
/// Opened for the playing track, the screen follows track changes. Results
/// of a lookup that finishes after the track changed are ignored.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({
    super.key,
    required this.track,
    this.pickFile = pickSystemFile,
  });

  final AudioTrack track;
  final Future<SelectedFile?> Function() pickFile;

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  late AudioServices _audio;
  late AudioTrack _track = widget.track;
  late bool _following;
  Future<Lyrics?>? _lyrics;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lyrics != null) return;
    _audio = AudioScope.of(context);
    _following = _audio.controller.track == widget.track;
    _audio.controller.current.addListener(_trackChanged);
    _load(widget.track);
  }

  @override
  void dispose() {
    _audio.controller.current.removeListener(_trackChanged);
    super.dispose();
  }

  void _load(AudioTrack track) {
    _track = track;
    final library = _audio.loadedLibrary;
    _lyrics = library?.lyrics(track) ?? Future.value(null);
  }

  void _trackChanged() {
    final current = _audio.controller.track;
    if (!_following || current == null || current == _track || !mounted) {
      return;
    }
    setState(() => _load(current));
  }

  Future<void> _change() async {
    final track = _track;
    final changed = await openChangeLyrics(
      context,
      track,
      pickFile: widget.pickFile,
    );
    if (changed && mounted && track == _track) setState(() => _load(track));
  }

  Future<void> _openFile() async {
    final track = _track;
    final parsed = await pickAndSaveOfflineLyrics(
      context,
      track,
      pickFile: widget.pickFile,
    );
    if (!mounted || track != _track || parsed == null) return;
    setState(() {
      _lyrics = Future.value(parsed);
    });
  }

  /// Saves the lyrics shown to a file, beside the song or [intoSong].
  Future<void> _saveFile({bool intoSong = false}) async {
    final track = _track;
    final lyrics = await _lyrics;
    if (!mounted) return;
    if (lyrics == null) {
      showMessage(context, 'There are no lyrics to save yet.');
      return;
    }
    final written = await (intoSong ? addLyricsToSong : saveLyricsFile)(
      context,
      track,
      lyrics,
    );
    if (written && mounted && track == _track) setState(() => _load(track));
  }

  Future<void> _singAlong() async {
    final track = _track;
    final lyrics = await _lyrics;
    if (!mounted || track != _track) return;
    if (lyrics == null) {
      showMessage(context, 'There are no lyrics to sing yet.');
      return;
    }
    openLyricsStage(context, track, lyrics);
  }

  Future<void> _sync() async {
    final track = _track;
    final lyrics = await _lyrics;
    if (!mounted || track != _track) return;
    if (lyrics == null) {
      showMessage(context, 'There are no lyrics to sync yet.');
      return;
    }
    final timed = await openLyricsSync(context, track, lyrics);
    if (timed != null && mounted && track == _track) {
      setState(() => _load(track));
    }
  }

  Future<void> _shareLine() async {
    final track = _track;
    final lyrics = await _lyrics;
    if (!mounted || track != _track) return;
    if (lyrics == null) {
      showMessage(context, 'There are no lyrics to share yet.');
      return;
    }
    await shareLyricLine(context, track, lyrics);
  }

  Future<void> _removeAdded() async {
    final track = _track;
    final removed = await runAudioAction(
      context,
      () => _audio.store.clearAddedLyrics(track.reference),
      success: 'Removed added offline lyrics.',
    );
    if (!mounted || !removed || track != _track) return;
    setState(() => _load(track));
  }

  @override
  Widget build(BuildContext context) {
    final audio = _audio;
    final store = audio.store;
    final colors = Theme.of(context).colorScheme;
    final scale = store.lyricsScale;
    final centered = store.lyricsCentered;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_track.tags.artist case final artist?)
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Sing along',
            icon: const Icon(Icons.open_in_full),
            onPressed: () => unawaited(_singAlong()),
          ),
          IconButton(
            tooltip: 'Smaller text',
            icon: const Icon(Icons.text_decrease),
            onPressed: scale <= 0.8
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale - 0.1),
                  ),
          ),
          IconButton(
            tooltip: 'Larger text',
            icon: const Icon(Icons.text_increase),
            onPressed: scale >= 2.0
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale + 0.1),
                  ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Lyrics options',
            onSelected: (value) {
              switch (value) {
                case 'align':
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsStyle(centered: !centered),
                    ),
                  );
                case 'change':
                  unawaited(_change());
                case 'sync':
                  unawaited(_sync());
                case 'share':
                  unawaited(_shareLine());
                case 'save':
                  unawaited(_saveFile());
                case 'embed':
                  unawaited(_saveFile(intoSong: true));
                case 'removeAdded':
                  unawaited(_removeAdded());
                case 'earlier' || 'later' || 'reset':
                  final current = store.lyricsOffset(_track.reference);
                  final next = switch (value) {
                    'earlier' => current - const Duration(milliseconds: 500),
                    'later' => current + const Duration(milliseconds: 500),
                    _ => Duration.zero,
                  };
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsOffset(_track.reference, next),
                      success: next == Duration.zero
                          ? 'Lyrics timing reset.'
                          : 'Lyrics timing ${lyricsOffsetLabel(next)}.',
                    ),
                  );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'align',
                child: Text(centered ? 'Align left' : 'Center lines'),
              ),
              const PopupMenuItem(
                value: 'earlier',
                child: Text('Show lines 0.5 s earlier'),
              ),
              const PopupMenuItem(
                value: 'later',
                child: Text('Show lines 0.5 s later'),
              ),
              if (store.lyricsOffset(_track.reference) != Duration.zero)
                PopupMenuItem(
                  value: 'reset',
                  child: Text(
                    'Reset timing (${lyricsOffsetLabel(store.lyricsOffset(_track.reference))})',
                  ),
                ),
              const PopupMenuItem(
                value: 'change',
                child: Text('Change lyrics'),
              ),
              // Nothing from Haven is handed to another app.
              if (canShareFiles &&
                  _track.reference.scheme != SelectedFile.privateScheme)
                const PopupMenuItem(
                  value: 'share',
                  child: Text('Share a line'),
                ),
              const PopupMenuItem(
                value: 'sync',
                child: Text('Sync these lyrics'),
              ),
              if (_track.reference.scheme == 'file')
                const PopupMenuItem(
                  value: 'save',
                  child: Text('Save lyrics file'),
                ),
              if (_track.reference.scheme == 'file' &&
                  canEmbedLyrics(_track.reference.path))
                const PopupMenuItem(
                  value: 'embed',
                  child: Text('Add lyrics to song file'),
                ),
              if (store.hasAddedLyrics(_track.reference))
                const PopupMenuItem(
                  value: 'removeAdded',
                  child: Text('Remove added lyrics'),
                ),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => FutureBuilder<Lyrics?>(
          future: _lyrics,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final lyrics = snapshot.data;
            if (lyrics == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'No lyrics found for this track.\n\nPORTA reads lyrics you add here, embedded lyrics in the file, or a .lrc file with the same name in the same folder. You can also look them up online if you turn that on.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: _openFile,
                      ),
                      const SizedBox(height: 8),
                      FindLyricsOnlineButton(
                        track: _track,
                        onFound: (parsed) {
                          if (!mounted) return;
                          setState(() {
                            _lyrics = Future.value(parsed);
                          });
                        },
                      ),
                    ],
                  ),
                ),
              );
            }
            return SyncedLyricsView(
              lyrics: lyrics,
              controller: audio.controller,
              playingThis: audio.controller.track == _track,
              timing: store.lyricsTiming(_track.reference),
              scale: scale,
              centered: centered,
              sweep: store.lyricsSweep,
              blur: store.lyricsBlur,
              autoFollow: store.lyricsFollow,
              tapToSeek: store.lyricsTapToSeek,
              spacing: store.lyricsSpacing,
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            );
          },
        ),
      ),
      bottomNavigationBar: _LyricsControls(controller: audio.controller),
    );
  }
}

/// Compact playback controls so the listener can pause without leaving
/// Lyrics.
class _LyricsControls extends StatelessWidget {
  const _LyricsControls({required this.controller});

  final AudioController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (!controller.active) return const SizedBox.shrink();
      final state = controller.state;
      final total = state.duration.inMilliseconds;
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.surfaceContainerHigh,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 2,
                  value: total <= 0
                      ? 0
                      : (state.position.inMilliseconds / total).clamp(0.0, 1.0),
                ),
              ),
              Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      controller.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous',
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: controller.previous,
                  ),
                  IconButton(
                    tooltip: controller.playing ? 'Pause' : 'Play',
                    iconSize: 32,
                    icon: Icon(
                      controller.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: colors.primary,
                    ),
                    onPressed: controller.togglePlay,
                  ),
                  IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: controller.hasNext ? controller.next : null,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
