import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';

/// Picks an offline `.lrc` or text lyrics file, validates it, and persists
/// it in [AudioStore] for [track] without altering the audio file.
Future<Lyrics?> pickAndSaveOfflineLyrics(
  BuildContext context,
  AudioTrack track, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
}) async {
  final file = await pickFile();
  if (file == null) return null;
  try {
    final bytes = await file.access.readAll(maxBytes: 512 * 1024);
    final text = utf8.decode(bytes, allowMalformed: true);
    final parsed = parseLyrics(text);
    if (!context.mounted) return null;
    if (parsed.isEmpty) {
      showAudioMessage(context, 'That file has no lyrics PORTA can read.');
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
      showAudioMessage(
        context,
        'Lyrics files must be 512 KiB or smaller and readable.',
      );
    }
    return null;
  } finally {
    await file.releaseSelection?.call();
  }
}

/// Offline lyrics from a matching `.lrc` file, embedded tags, or a lyrics file
/// the listener opens. PORTA never downloads lyrics and never changes them.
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
  bool _follow = true;
  int _line = -1;
  Map<int, GlobalKey> _keys = {};
  final _scroll = ScrollController();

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
    _scroll.dispose();
    super.dispose();
  }

  void _load(AudioTrack track) {
    _track = track;
    _line = -1;
    _follow = true;
    // New keys for a new set of lines; old line widgets are discarded.
    _keys = {};
    final library = _audio.loadedLibrary;
    _lyrics = library?.lyrics(track) ?? Future.value(null);
  }

  void _trackChanged() {
    final current = _audio.controller.track;
    if (!_following || current == null || current == _track || !mounted) {
      return;
    }
    setState(() => _load(current));
    if (_scroll.hasClients) _scroll.jumpTo(0);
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
      _keys = {};
      _line = -1;
      _lyrics = Future.value(parsed);
    });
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

  void _followLine(int line) {
    if (line == _line) return;
    _line = line;
    if (!_follow || line < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _keys[line]?.currentContext;
      if (target == null || !mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.25,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        ),
      );
    });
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
                case 'open':
                  unawaited(_openFile());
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
                          : 'Lyrics timing ${_offsetLabel(next)}.',
                    ),
                  );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'align',
                child: Text(centered ? 'Align left' : 'Centre lines'),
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
                    'Reset timing (${_offsetLabel(store.lyricsOffset(_track.reference))})',
                  ),
                ),
              const PopupMenuItem(
                value: 'open',
                child: Text('Open lyrics file'),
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
                        'No lyrics found for this track.\n\nPORTA reads offline lyrics added here, embedded lyrics in the file, or a .lrc file with the same name in the same folder.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: _openFile,
                      ),
                    ],
                  ),
                ),
              );
            }
            return NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                if (lyrics.synced && _follow) setState(() => _follow = false);
                return false;
              },
              child: ListenableBuilder(
                listenable: audio.controller,
                builder: (context, _) {
                  final playingThis = audio.controller.track == _track;
                  final line = playingThis
                      ? lyrics.lineAt(
                          audio.controller.state.position -
                              store.lyricsOffset(_track.reference),
                        )
                      : -1;
                  _followLine(line);
                  final base = Theme.of(context).textTheme.titleMedium!;
                  return Stack(
                    children: [
                      ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
                        itemCount: lyrics.lines.length,
                        itemBuilder: (context, index) {
                          final entry = lyrics.lines[index];
                          final current = index == line;
                          final instrumental = entry.text.trim().isEmpty;
                          final displayText = instrumental ? '•••' : entry.text;
                          // Distance-based opacity ramp (Obsidian-style): the
                          // active line is full strength, neighbours fade to
                          // ~55%, and lines further away step down to ~20%.
                          final distance = lyrics.synced && line >= 0
                              ? (index - line).abs()
                              : 0;
                          final opacity = lyrics.synced && line >= 0
                              ? (distance == 0
                                    ? 1.0
                                    : distance == 1
                                    ? 0.55
                                    : distance == 2
                                    ? 0.35
                                    : 0.2)
                              : 1.0;
                          final text = Semantics(
                            label: instrumental ? 'Instrumental Break' : null,
                            child: Text(
                              displayText,
                              textAlign: centered
                                  ? TextAlign.center
                                  : TextAlign.start,
                              style: base.copyWith(
                                fontSize: (base.fontSize ?? 16) * scale,
                                height: 1.4,
                                fontWeight: current
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: (!lyrics.synced || current)
                                    ? colors.onSurface
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          );
                          return Opacity(
                            opacity: opacity,
                            child: Padding(
                              key: _keys.putIfAbsent(index, GlobalKey.new),
                              padding: EdgeInsets.symmetric(
                                vertical: instrumental ? 10 : 6,
                              ),
                              // Synchronized lines can be tapped to play from
                              // their real timestamp. Plain lyrics have no
                              // timestamps, so they never seek.
                              child: lyrics.synced && playingThis
                                  ? InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () {
                                        setState(() => _follow = true);
                                        unawaited(
                                          audio.controller.seek(
                                            entry.time! +
                                                store.lyricsOffset(
                                                  _track.reference,
                                                ),
                                          ),
                                        );
                                      },
                                      child: SizedBox(
                                        width: double.infinity,
                                        child: text,
                                      ),
                                    )
                                  : SizedBox(
                                      width: double.infinity,
                                      child: text,
                                    ),
                            ),
                          );
                        },
                      ),
                      if (lyrics.synced && !_follow && playingThis)
                        Positioned(
                          bottom: 24,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: FilledButton.tonalIcon(
                              icon: const Icon(Icons.my_location),
                              label: const Text('Return to current line'),
                              onPressed: () {
                                setState(() => _follow = true);
                                _line = -2;
                              },
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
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

/// "0.5 s later" or "1.5 s earlier" for a lyrics timing offset.
String _offsetLabel(Duration offset) {
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative ? '$seconds s earlier' : '$seconds s later';
}
