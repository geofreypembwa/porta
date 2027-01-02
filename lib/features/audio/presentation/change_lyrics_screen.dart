import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../../online/online_services.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import 'find_lyrics_online.dart';
import 'lyrics_screen.dart';
import 'lyrics_search_screen.dart';

/// "Change lyrics": the lyrics a song has, and where to get others. Only what
/// PORTA shows changes; no file is touched. True when it did.
Future<bool> openChangeLyrics(
  BuildContext context,
  AudioTrack track, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
}) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ChangeLyricsScreen(track: track, pickFile: pickFile),
      ),
    ) ??
    false;

/// Shows [lyrics] and asks whether to use them.
Future<bool> previewLyrics(
  BuildContext context,
  AudioTrack track,
  String lyrics,
) async =>
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LyricsPreview(title: track.title, lyrics: lyrics),
      ),
    ) ??
    false;

class ChangeLyricsScreen extends StatefulWidget {
  const ChangeLyricsScreen({
    super.key,
    required this.track,
    this.pickFile = pickSystemFile,
  });

  final AudioTrack track;
  final Future<SelectedFile?> Function() pickFile;

  @override
  State<ChangeLyricsScreen> createState() => _ChangeLyricsScreenState();
}

class _ChangeLyricsScreenState extends State<ChangeLyricsScreen> {
  late AudioServices _audio;
  Map<LyricsSource, Lyrics>? _found;
  LyricsSource? _shown;
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_found != null) return;
    _audio = AudioScope.of(context);
    unawaited(_read());
  }

  Future<void> _read() async {
    final library = _audio.loadedLibrary;
    final found = <LyricsSource, Lyrics>{};
    for (final source in LyricsSource.values) {
      final lyrics = await library?.lyricsFrom(widget.track, source);
      if (lyrics != null) found[source] = lyrics;
    }
    final shown = await library?.lyricsShownFrom(widget.track);
    if (!mounted) return;
    setState(() {
      _found = found;
      _shown = shown;
    });
  }

  static String _name(LyricsSource source) => switch (source) {
    LyricsSource.added => 'Added in PORTA',
    LyricsSource.file => 'Lyrics file',
    LyricsSource.song => 'Inside the song',
  };

  /// One action at a time: each opens a screen or a dialog.
  Future<void> _once(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    try {
      await action();
    } finally {
      _busy = false;
    }
  }

  Future<void> _use(LyricsSource source) async {
    final saved = await runAudioAction(
      context,
      () => _audio.store.setLyricsSource(
        widget.track.reference,
        source == LyricsSource.added ? null : source,
      ),
    );
    if (saved && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _choose(LyricsSource source, Lyrics lyrics) async {
    if (await previewLyrics(context, widget.track, formatLrc(lyrics)) &&
        mounted) {
      await _use(source);
    }
  }

  Future<void> _search() async {
    final online = OnlineScope.read(context);
    if (online == null) return;
    if (!await allowLyricsLookup(
          context,
          online,
          what: 'the title and artist shown on the next screen',
        ) ||
        !mounted) {
      return;
    }
    final saved = await openLyricsSearch(context, widget.track);
    if (saved != null && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _openFile() async {
    final parsed = await pickAndSaveOfflineLyrics(
      context,
      widget.track,
      pickFile: widget.pickFile,
      confirm: (text) => previewLyrics(context, widget.track, text),
    );
    if (parsed != null && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final own = [
      LyricsSource.file,
      LyricsSource.song,
    ].where((source) => found?.containsKey(source) ?? false).firstOrNull;
    // Nothing about a file from Haven leaves the device.
    final online =
        OnlineScope.read(context) != null &&
        widget.track.reference.scheme != SelectedFile.privateScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Change lyrics')),
      body: found == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.only(
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                for (final MapEntry(key: source, value: lyrics)
                    in found.entries)
                  ListTile(
                    key: Key('lyrics-source-${source.name}'),
                    title: Text(_name(source)),
                    subtitle: Text(
                      lyrics.lines
                          .map((line) => line.text)
                          .firstWhere(
                            (text) => text.trim().isNotEmpty,
                            orElse: () => '',
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: source == _shown
                        ? const Icon(Icons.check, semanticLabel: 'Shown now')
                        : null,
                    onTap: () =>
                        unawaited(_once(() => _choose(source, lyrics))),
                  ),
                if (_shown == LyricsSource.added && own != null)
                  ListTile(
                    leading: const Icon(Icons.restore),
                    title: const Text('Use the original'),
                    onTap: () => unawaited(_once(() => _use(own))),
                  ),
                const Divider(),
                if (online)
                  ListTile(
                    leading: const Icon(Icons.travel_explore_outlined),
                    title: const Text('Search online'),
                    onTap: () => unawaited(_once(_search)),
                  ),
                ListTile(
                  leading: const Icon(Icons.file_open_outlined),
                  title: const Text('Open a file'),
                  onTap: () => unawaited(_once(_openFile)),
                ),
              ],
            ),
    );
  }
}
