import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// What the player may use for a typed address. No `file`, `fd`, `pipe` or
/// `data`: what comes over the network must not read this device.
const streamProtocols = [
  'http',
  'https',
  'tcp',
  'tls',
  'crypto',
  'udp',
  'rtp',
  'rtsp',
  'rtmp',
  'rtmps',
  'srt',
];

const _options = {
  'load-unsafe-playlists': 'no',
  'load-scripts': 'no',
  'ytdl': 'no',
  'autoload-files': 'no',
  'sub-auto': 'no',
  'audio-file-auto': 'no',
  'cache-on-disk': 'no',
};

/// A libmpv player for one typed address. It is the only kind that may reach
/// the network; players for the viewer's own files are kept to files.
Future<Player> newStreamPlayer() async {
  MediaKit.ensureInitialized();
  final player = Player(
    configuration: const PlayerConfiguration(
      title: 'PORTA',
      protocolWhitelist: streamProtocols,
    ),
  );
  final native = player.platform as NativePlayer;
  for (final MapEntry(:key, :value) in _options.entries) {
    await native.setProperty(key, value);
  }
  return player;
}

/// Starts [address] on a [newStreamPlayer].
Future<void> openStream(Player player, Uri address) =>
    (player.platform as NativePlayer).command([
      'loadfile',
      address.toString(),
      'replace',
    ]);

enum StreamStatus { connecting, ready, failed }

/// One typed address being played.
abstract class StreamSession extends ChangeNotifier {
  StreamStatus get status;
  bool get playing;
  Widget get picture;

  Future<void> open();
  Future<void> play();
  Future<void> pause();
}

typedef StreamSessionFactory = StreamSession Function(Uri address);

class EngineStreamSession extends StreamSession {
  EngineStreamSession(this.address);

  final Uri address;

  /// A stream that has shown nothing by then is given up on.
  static const patience = Duration(seconds: 30);

  final _subscriptions = <StreamSubscription<dynamic>>[];
  Player? _player;
  VideoController? _video;
  AudioSession? _audio;
  Timer? _timeout;
  bool _closed = false;
  bool _ended = false;

  @override
  StreamStatus status = StreamStatus.connecting;

  @override
  bool get playing => !_ended && (_player?.state.playing ?? false);

  @override
  Widget get picture => switch (_video) {
    final video? => Video(controller: video, controls: NoVideoControls),
    null => const SizedBox.shrink(),
  };

  @override
  Future<void> open() async {
    try {
      final player = _player = await newStreamPlayer();
      if (_closed) return unawaited(player.dispose());
      final video = _video = VideoController(player);
      // The surface is made after the next frame, which a still screen does
      // not draw unless asked.
      WidgetsBinding.instance.scheduleFrame();
      await video.platform.future.timeout(const Duration(seconds: 10));
      if (_closed) return;
      _observe(player);
      await _load();
    } on Object {
      _fail();
    }
  }

  void _observe(Player player) {
    _subscriptions.addAll([
      player.stream.playing.listen((_) => _refresh()),
      player.stream.tracks.listen((tracks) {
        bool real(String id) => id != 'auto' && id != 'no';
        if (status == StreamStatus.connecting &&
            (tracks.video.any((track) => real(track.id)) ||
                tracks.audio.any((track) => real(track.id)))) {
          _timeout?.cancel();
          status = StreamStatus.ready;
          _refresh();
        }
      }),
      player.stream.completed.listen((completed) {
        if (!completed || status != StreamStatus.ready) return;
        _ended = true;
        _refresh();
      }),
      player.stream.error.listen((_) {
        if (status == StreamStatus.connecting) _fail();
      }),
    ]);
  }

  Future<void> _load() async {
    _ended = false;
    _timeout?.cancel();
    _timeout = Timer(patience, _fail);
    await openStream(_player!, address);
    await play();
  }

  @override
  Future<void> play() async {
    if (_closed || status == StreamStatus.failed) return;
    if (_ended) return _load();
    final audio = _audio ??= await _focus();
    await audio?.setActive(true);
    if (!_closed) await _player?.play();
  }

  Future<AudioSession?> _focus() async {
    try {
      final audio = await AudioSession.instance;
      await audio.configure(const AudioSessionConfiguration.music());
      _subscriptions.addAll([
        audio.interruptionEventStream.listen((event) {
          if (event.begin) unawaited(pause());
        }),
        audio.becomingNoisyEventStream.listen((_) => unawaited(pause())),
      ]);
      return audio;
    } on Object {
      // Desktops have no audio focus to ask for.
      return null;
    }
  }

  @override
  Future<void> pause() async {
    if (!_closed) await _player?.pause();
  }

  void _refresh() {
    if (!_closed) notifyListeners();
  }

  void _fail() {
    if (_closed || status == StreamStatus.failed) return;
    _timeout?.cancel();
    status = StreamStatus.failed;
    unawaited(_player?.stop());
    _refresh();
  }

  @override
  void dispose() {
    _closed = true;
    _timeout?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_audio?.setActive(false));
    unawaited(_player?.dispose());
    super.dispose();
  }
}
