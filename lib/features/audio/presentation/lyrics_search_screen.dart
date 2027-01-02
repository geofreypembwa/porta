import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../online/lyrics_finder.dart';
import '../../online/network_gateway.dart';
import '../../online/online_services.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../domain/song_name.dart';
import 'audio_common.dart';

/// Opens the search for one song. Gives the lyrics the listener picked and
/// PORTA saved, or null. Lyrics lookup must already be allowed.
Future<Lyrics?> openLyricsSearch(BuildContext context, AudioTrack track) =>
    Navigator.of(context).push<Lyrics>(
      MaterialPageRoute(builder: (_) => LyricsSearchScreen(track: track)),
    );

/// Results for a title and artist the listener can change. Nothing is saved
/// until one of them is picked.
class LyricsSearchScreen extends StatefulWidget {
  const LyricsSearchScreen({super.key, required this.track});

  final AudioTrack track;

  @override
  State<LyricsSearchScreen> createState() => _LyricsSearchScreenState();
}

class _LyricsSearchScreenState extends State<LyricsSearchScreen> {
  late final TextEditingController _title;
  late final TextEditingController _artist;

  /// Whether a field holds words from the file name. Those are sent only when
  /// the listener has seen them and asked for the search.
  bool _fromName = false;
  List<LyricsMatch>? _matches;
  String? _problem;
  bool _busy = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    final tags = widget.track.tags;
    final guess = songNameFromFile(widget.track.filename);
    String field(String? tag, String fromName) {
      if (tag != null && tag.trim().isNotEmpty) return tag;
      if (fromName.isNotEmpty) _fromName = true;
      return fromName;
    }

    _title = TextEditingController(
      text: LyricsFinder.cleanTitle(field(tags.title, guess.title)),
    );
    _artist = TextEditingController(
      text: LyricsFinder.cleanArtist(field(tags.artist, guess.artist)),
    );
    // A song that says what it is gets searched at once; otherwise the
    // listener looks first.
    if (!_fromName && LyricsFinder.canLookUp(_title.text, _artist.text)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final online = OnlineScope.read(context);
    if (online == null || !mounted || _title.text.trim().isEmpty) return;
    // The keyboard would cover half of what is found.
    FocusManager.instance.primaryFocus?.unfocus();
    final request = ++_request;
    setState(() {
      _busy = true;
      _problem = null;
    });
    List<LyricsMatch>? matches;
    String? problem;
    try {
      matches = await online.lyrics.search(
        title: _title.text,
        artist: _artist.text,
        length: widget.track.duration,
      );
    } on OnlineFailure catch (failure) {
      problem = failure.message;
    }
    if (!mounted || request != _request) return;
    setState(() {
      _busy = false;
      _matches = matches;
      _problem = problem;
    });
  }

  Future<void> _preview(LyricsMatch match) async {
    final use = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            LyricsPreview(title: match.title, lyrics: match.lyrics.text),
      ),
    );
    if (use != true || !mounted) return;
    final audio = AudioScope.of(context);
    final found = match.lyrics;
    final saved = await runAudioAction(
      context,
      () => audio.store.setAddedLyrics(
        widget.track.reference,
        found.text,
        sourceName: 'LRCLIB',
      ),
      success:
          'Added ${found.synced ? 'synced' : 'plain'} lyrics for '
          '${widget.track.title}.',
    );
    if (saved && mounted) Navigator.of(context).pop(parseLyrics(found.text));
  }

  Widget _results() {
    if (_problem case final problem?) {
      return ListNotice.error(
        problem,
        actions: [
          TextButton(onPressed: _search, child: const Text('Try again')),
        ],
      );
    }
    final matches = _matches;
    if (matches == null) {
      return _busy
          ? const ListNotice.loading()
          : const ListNotice(
              'Type the song’s title and artist, then search.',
              icon: Icons.lyrics_outlined,
            );
    }
    if (matches.isEmpty) {
      return const ListNotice(
        'No lyrics found. Try another title or artist.',
        icon: Icons.lyrics_outlined,
      );
    }
    return Column(
      children: [
        for (final match in matches)
          ListTile(
            title: Text(match.title),
            subtitle: Text(
              [
                if (match.artist.isNotEmpty) match.artist,
                ?match.album,
                if (match.length != null) durationLabel(match.length),
                match.lyrics.synced ? 'Timed' : 'Plain text',
              ].join(' · '),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => unawaited(_preview(match)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Find lyrics')),
    body: SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const Key('lyrics-title'),
            controller: _title,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Title'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('lyrics-artist'),
            controller: _artist,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(labelText: 'Artist'),
            onSubmitted: (_) => unawaited(_search()),
          ),
          const SizedBox(height: 8),
          Text(
            _fromName
                ? 'Filled in from the file name. Check these words: they are '
                      'sent to lrclib.net only when you search.'
                : 'Only these words are sent, to lrclib.net.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _busy || _title.text.trim().isEmpty
                  ? null
                  : () => unawaited(_search()),
              icon: const Icon(Icons.search),
              label: const Text('Search'),
            ),
          ),
          if (_busy && _matches != null) const LinearProgressIndicator(),
          _results(),
        ],
      ),
    ),
  );
}

/// Lyrics read through before they are used; pops true when they are taken.
class LyricsPreview extends StatelessWidget {
  const LyricsPreview({super.key, required this.title, required this.lyrics});

  final String title;
  final String lyrics;

  @override
  Widget build(BuildContext context) {
    final lines = parseLyrics(lyrics).lines;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: lines.length,
                itemBuilder: (context, index) {
                  final line = lines[index];
                  return Text(
                    line.time == null
                        ? line.text
                        : '${durationLabel(line.time)}   ${line.text}',
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Use these lyrics'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
