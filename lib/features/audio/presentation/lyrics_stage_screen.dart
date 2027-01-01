import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../../../shared/keep_awake.dart';
import '../../../shared/porta_page_route.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'now_playing_backdrop.dart';

/// Opens the full screen to sing along with [track].
void openLyricsStage(BuildContext context, AudioTrack track, Lyrics lyrics) =>
    unawaited(
      Navigator.of(context).push<void>(
        PortaPageRoute(
          builder: (_) => LyricsStageScreen(track: track, lyrics: lyrics),
        ),
      ),
    );

/// The line being sung, large, with the one before and the one to come, over
/// the song's cover blurred and darkened. Tapping a neighbour plays from it.
/// The controls fade while the song plays and return with a tap, and the
/// screen stays on. Lyrics without times are scrolled by hand.
class LyricsStageScreen extends StatefulWidget {
  const LyricsStageScreen({
    super.key,
    required this.track,
    required this.lyrics,
  });

  final AudioTrack track;
  final Lyrics lyrics;

  /// How long the controls stay before they fade.
  static const controlsTime = Duration(seconds: 3);

  @override
  State<LyricsStageScreen> createState() => _LyricsStageScreenState();
}

class _LyricsStageScreenState extends State<LyricsStageScreen> {
  late AudioServices _audio;
  late AudioTrack _track = widget.track;
  late Lyrics? _lyrics = widget.lyrics;
  late bool _following;
  var _started = false;
  var _controls = true;
  var _playing = false;
  Timer? _fade;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _audio = AudioScope.of(context);
    _following = _audio.controller.track == widget.track;
    _playing = _audio.controller.playing;
    _audio.controller.addListener(_playbackChanged);
    _showControls();
  }

  @override
  void dispose() {
    _fade?.cancel();
    _audio.controller.removeListener(_playbackChanged);
    super.dispose();
  }

  void _playbackChanged() {
    final controller = _audio.controller;
    final current = controller.track;
    if (_following && current != null && current != _track) {
      setState(() {
        _track = current;
        _lyrics = null;
      });
      unawaited(_load(current));
    }
    if (controller.playing != _playing) {
      _playing = controller.playing;
      _showControls();
    }
  }

  Future<void> _load(AudioTrack track) async {
    final lyrics = await _audio.loadedLibrary?.lyrics(track);
    // The song may have changed again while this was read.
    if (mounted && track == _track) setState(() => _lyrics = lyrics);
  }

  /// Shows the controls, and starts their fading if the song is playing. A
  /// screen reader cannot be asked to tap a blank screen, so with one they
  /// stay.
  void _showControls() {
    _fade?.cancel();
    if (!_controls && mounted) setState(() => _controls = true);
    if (!_audio.controller.playing ||
        MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _fade = Timer(LyricsStageScreen.controlsTime, () {
      if (mounted) setState(() => _controls = false);
    });
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: portaTheme(Brightness.dark),
    child: Builder(
      builder: (context) => Scaffold(
        backgroundColor: Colors.black,
        body: ListenableBuilder(
          listenable: Listenable.merge([_audio.controller, _audio.store]),
          builder: (context, _) => KeepAwake(
            enabled: _audio.controller.playing,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(child: NowPlayingBackdrop(track: _track)),
                // White words stay readable over a bright cover.
                const ColoredBox(color: Color(0x99000000)),
                GestureDetector(
                  key: const Key('lyrics-stage'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _showControls,
                  child: SafeArea(child: _words(context)),
                ),
                SafeArea(child: _controlsLayer(context)),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _words(BuildContext context) {
    final lyrics = _lyrics;
    final large = Theme.of(context).textTheme.headlineMedium
        ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800);
    final small = Theme.of(context).textTheme.titleLarge
        ?.copyWith(color: Colors.white60);
    if (lyrics == null) {
      return Center(child: Text('No lyrics for this song.', style: small));
    }
    if (!lyrics.synced) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 72, 24, 112),
          child: Column(
            children: [
              for (final line in lyrics.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    line.text,
                    textAlign: TextAlign.center,
                    style: large?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    final controller = _audio.controller;
    final timing = _audio.store.lyricsTiming(_track.reference);
    final index = controller.track == _track
        ? lyrics.lineAt(timing.toLyric(controller.state.position))
        : -1;
    final lines = lyrics.lines;
    // A gap in the words is shown as music, not as nothing.
    String words(LyricLine line) => line.text.isEmpty ? '♪' : line.text;
    Widget neighbour(int at) => at < 0 || at >= lines.length
        ? const SizedBox(height: 48)
        : InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              unawaited(controller.seek(timing.toAudio(lines[at].time!)));
              _showControls();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(
                words(lines[at]),
                textAlign: TextAlign.center,
                style: small,
              ),
            ),
          );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 72),
        child: Column(
          children: [
            neighbour(index - 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  index < 0 ? '♪' : words(lines[index]),
                  key: const Key('lyrics-stage-current'),
                  textAlign: TextAlign.center,
                  style: large,
                ),
              ),
            ),
            neighbour(index + 1),
          ],
        ),
      ),
    );
  }

  Widget _controlsLayer(BuildContext context) {
    final controller = _audio.controller;
    void act(Future<void> Function() action) {
      unawaited(action());
      _showControls();
    }

    return IgnorePointer(
      ignoring: !_controls,
      child: AnimatedOpacity(
        key: const Key('lyrics-stage-controls'),
        opacity: _controls ? 1 : 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_fullscreen),
                  color: Colors.white,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: Text(
                    _track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
            if (controller.active)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Previous',
                      iconSize: 36,
                      color: Colors.white,
                      icon: const Icon(Icons.skip_previous),
                      onPressed: () => act(controller.previous),
                    ),
                    const SizedBox(width: 24),
                    IconButton.filled(
                      tooltip: controller.playing ? 'Pause' : 'Play',
                      iconSize: 40,
                      icon: Icon(
                        controller.playing ? Icons.pause : Icons.play_arrow,
                      ),
                      onPressed: () => act(controller.togglePlay),
                    ),
                    const SizedBox(width: 24),
                    IconButton(
                      tooltip: 'Next',
                      iconSize: 36,
                      color: Colors.white,
                      icon: const Icon(Icons.skip_next),
                      onPressed: () => act(controller.next),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
