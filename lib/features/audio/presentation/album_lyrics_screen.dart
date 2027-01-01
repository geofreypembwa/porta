import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../files/file_access.dart';
import '../../online/lyrics_finder.dart';
import '../../online/network_gateway.dart';
import '../../online/online_services.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'find_lyrics_online.dart';
import 'lyrics_search_screen.dart';

/// Opens the lyrics lookup for every song of an album or playlist.
void openBatchLyrics(
  BuildContext context, {
  required String title,
  required List<AudioTrack> tracks,
}) => unawaited(
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => BatchLyricsScreen(title: title, tracks: tracks),
    ),
  ),
);

enum _Phase { checking, ready, running, done }

/// Says what will be looked up, then asks for one song at a time. Only sure
/// matches are saved; the rest are the listener's to check.
class BatchLyricsScreen extends StatefulWidget {
  const BatchLyricsScreen({
    super.key,
    required this.title,
    required this.tracks,
  });

  final String title;
  final List<AudioTrack> tracks;

  @override
  State<BatchLyricsScreen> createState() => _BatchLyricsScreenState();
}

class _BatchLyricsScreenState extends State<BatchLyricsScreen> {
  var _phase = _Phase.checking;
  final _wanted = <AudioTrack>[];
  var _have = 0;
  var _unnamed = 0;
  var _asked = 0;
  var _added = 0;
  var _stop = false;
  final _unsure = <AudioTrack>[];
  final _missing = <AudioTrack>[];

  /// Why the run ended early, if it did.
  String? _problem;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  Future<void> _prepare() async {
    if (!mounted) return;
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary;
    final seen = <Uri>{};
    final tracks = [
      for (final track in widget.tracks)
        if (seen.add(track.reference) &&
            track.reference.scheme != SelectedFile.privateScheme)
          library?.resolve(track) ?? track,
    ];
    // Looks for lyrics files beside the songs, so those are skipped too.
    await library?.ensureLyricsFor(tracks);
    if (!mounted) return;
    for (final track in tracks) {
      final has =
          library?.hasLyrics(track) ??
          (audio.store.hasAddedLyrics(track.reference) ||
              (track.tags.lyrics?.trim().isNotEmpty ?? false));
      if (has) {
        _have++;
      } else if (!LyricsFinder.canLookUp(track.tags.title, track.tags.artist)) {
        _unnamed++;
      } else {
        _wanted.add(track);
      }
    }
    setState(() => _phase = _Phase.ready);
  }

  Future<void> _run() async {
    final online = OnlineScope.read(context);
    if (online == null || _phase != _Phase.ready) return;
    final store = AudioScope.of(context).store;
    if (!await allowLyricsLookup(
          context,
          online,
          what: 'the title, artist, album and length of each song listed',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _phase = _Phase.running);
    for (final track in _wanted) {
      if (_stop || !mounted) break;
      FoundLyrics? found;
      try {
        found = await online.lyrics.find(
          title: track.tags.title!,
          artist: track.tags.artist!,
          album: track.tags.album,
          length: track.duration,
        );
      } on OnlineFailure catch (failure) {
        // One unreadable answer is that song's; anything else would fail
        // for the rest too.
        if (failure.problem != OnlineProblem.badData) {
          _problem = failure.message;
          break;
        }
      }
      // An answer that arrives after Stop is not saved.
      if (_stop || !mounted) break;
      if (found == null || parseLyrics(found.text).isEmpty) {
        _missing.add(track);
      } else if (!found.certain) {
        _unsure.add(track);
      } else if (!store.hasRoomForLyrics(found.text)) {
        _problem =
            'PORTA keeps lyrics for ${AudioStore.maxAddedLyrics} songs and '
            'has no room for more. Nothing older was removed.';
        break;
      } else {
        try {
          await store.setAddedLyrics(
            track.reference,
            found.text,
            sourceName: 'LRCLIB',
          );
          _added++;
        } on Exception {
          _problem = 'The lyrics could not be saved.';
          break;
        }
      }
      if (mounted) setState(() => _asked++);
    }
    if (mounted) setState(() => _phase = _Phase.done);
  }

  Future<void> _check(AudioTrack track, List<AudioTrack> from) async {
    final saved = await openLyricsSearch(context, track);
    if (saved == null || !mounted) return;
    setState(() {
      from.remove(track);
      _added++;
    });
  }

  static String _songs(int count) => count == 1 ? '1 song' : '$count songs';

  static String _named(AudioTrack track) =>
      '${track.title} · ${track.tags.artist ?? 'Unknown artist'}';

  Widget _line(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: Text(text),
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  List<Widget> _ready() => [
    if (_have > 0) _line('${_songs(_have)} with lyrics already: skipped.'),
    if (_unnamed > 0)
      _line(
        '${_songs(_unnamed)} without a title and artist: skipped. Find '
        'those one at a time.',
      ),
    if (_wanted.isEmpty)
      const ListNotice('Nothing to look up.', icon: Icons.lyrics_outlined)
    else ...[
      _line(
        'PORTA will look up ${_songs(_wanted.length)}, one at a time, sending '
        'each one’s title, artist, album and length to lrclib.net.',
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: FilledButton(
          onPressed: () => unawaited(_run()),
          child: Text('Look up ${_songs(_wanted.length)}'),
        ),
      ),
      for (final track in _wanted)
        ListTile(
          dense: true,
          title: Text(track.title),
          subtitle: Text(track.tags.artist!),
        ),
    ],
  ];

  List<Widget> _running() => [
    _line('Looked up $_asked of ${_wanted.length}.'),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: LinearProgressIndicator(value: _asked / _wanted.length),
    ),
    if (_asked < _wanted.length) _line(_named(_wanted[_asked])),
    Padding(
      padding: const EdgeInsets.all(16),
      child: OutlinedButton(
        onPressed: _stop ? null : () => setState(() => _stop = true),
        child: Text(_stop ? 'Stopping…' : 'Stop'),
      ),
    ),
  ];

  List<Widget> _done() => [
    _line('Added lyrics to ${_songs(_added)}.'),
    if (_problem case final problem?) _line(problem),
    if (_asked < _wanted.length)
      _line('${_songs(_wanted.length - _asked)} not looked up.'),
    if (_unsure.isNotEmpty) ...[
      _heading('Check these'),
      _line('These may be another version. Nothing was saved for them.'),
      for (final track in _unsure)
        ListTile(
          title: Text(track.title),
          subtitle: Text(track.tags.artist ?? ''),
          trailing: const Text('Review'),
          onTap: () => unawaited(_check(track, _unsure)),
        ),
    ],
    if (_missing.isNotEmpty) ...[
      _heading('Not found'),
      for (final track in _missing)
        ListTile(
          title: Text(track.title),
          subtitle: Text(track.tags.artist ?? ''),
          trailing: const Text('Search'),
          onTap: () => unawaited(_check(track, _missing)),
        ),
    ],
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Lyrics for ${widget.title}')),
    body: SafeArea(
      top: false,
      child: _phase == _Phase.checking
          ? const ListNotice.loading()
          : ListView(
              children: switch (_phase) {
                _Phase.ready => _ready(),
                _Phase.running => _running(),
                _ => _done(),
              },
            ),
    ),
  );
}
