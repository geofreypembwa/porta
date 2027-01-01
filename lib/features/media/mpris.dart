import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:dbus/dbus.dart';

/// Offers PORTA's player to a Linux desktop over D-Bus (MPRIS): its media
/// keys, the player in the panel or lock screen, and tools such as `playerctl`.
///
/// It mirrors what [handler] publishes and holds no playback state of its own,
/// so what is hidden there (a file from Haven) is hidden here too.
class Mpris extends DBusObject {
  Mpris._(this.handler) : super(DBusObjectPath('/org/mpris/MediaPlayer2'));

  static const busName = 'org.mpris.MediaPlayer2.porta';
  static const _root = 'org.mpris.MediaPlayer2';
  static const _player = 'org.mpris.MediaPlayer2.Player';
  static const _noTrack = '/org/mpris/MediaPlayer2/TrackList/NoTrack';

  /// The slowest and fastest speeds PORTA plays at.
  static const _minimumRate = 0.25, _maximumRate = 4.0;

  final AudioHandler handler;
  final _subscriptions = <StreamSubscription<void>>[];
  Map<String, DBusValue> _sent = const {};
  PlaybackState? _lastState;
  String? _lastTrack;

  /// Publishes [handler] on the session bus, or on [bus] in a test. Null when
  /// there is no bus, which leaves PORTA working without media keys.
  static Future<Mpris?> publish(AudioHandler handler, {DBusClient? bus}) async {
    DBusClient? client = bus;
    try {
      client ??= DBusClient.session();
      final mpris = Mpris._(handler);
      await client.registerObject(mpris);
      await client.requestName(busName).timeout(const Duration(seconds: 5));
      mpris._listen();
      return mpris;
    } on Object {
      // Errors from the bus are not all Exceptions.
      await client?.close();
      return null;
    }
  }

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await client?.close();
  }

  void _listen() {
    _sent = _playerProperties();
    _subscriptions
      ..add(handler.mediaItem.listen((_) => _changed()))
      ..add(handler.playbackState.listen(_stateChanged));
  }

  void _stateChanged(PlaybackState state) {
    final track = handler.mediaItem.value?.id;
    final before = _lastState;
    // A desktop counts the position up by itself, so it is told of jumps only.
    if (before != null &&
        track == _lastTrack &&
        (state.updatePosition - before.position).abs() >
            const Duration(seconds: 2)) {
      emitSignal(_player, 'Seeked', [
        DBusInt64(state.updatePosition.inMicroseconds),
      ]).ignore();
    }
    _lastState = state;
    _lastTrack = track;
    _changed();
  }

  void _changed() {
    final now = _playerProperties();
    final changed = {
      for (final entry in now.entries)
        if (_sent[entry.key] != entry.value) entry.key: entry.value,
    };
    _sent = now;
    if (changed.isEmpty) return;
    emitPropertiesChanged(_player, changedProperties: changed).ignore();
  }

  bool get _loaded =>
      handler.mediaItem.value != null &&
      handler.playbackState.value.processingState != AudioProcessingState.idle;

  bool get _canSeek =>
      _loaded &&
      handler.playbackState.value.systemActions.contains(MediaAction.seek);

  String _trackId(MediaItem item) =>
      '/com/brisk/porta/track/'
      '${item.id.replaceAll(RegExp('[^A-Za-z0-9_]'), '_')}';

  Map<String, DBusValue> _metadata() {
    final item = handler.mediaItem.value;
    if (item == null) {
      return {'mpris:trackid': DBusObjectPath(_noTrack)};
    }
    return {
      'mpris:trackid': DBusObjectPath(_trackId(item)),
      'xesam:title': DBusString(item.title),
      if (item.artist case final artist?)
        'xesam:artist': DBusArray.string([artist]),
      if (item.album case final album?) 'xesam:album': DBusString(album),
      if (item.duration case final length?)
        'mpris:length': DBusInt64(length.inMicroseconds),
      if (item.artUri case final art?)
        'mpris:artUrl': DBusString(art.toString()),
    };
  }

  /// Everything but the position, which is asked for and never announced.
  Map<String, DBusValue> _playerProperties() {
    final state = handler.playbackState.value;
    final loaded = _loaded;
    final playing =
        state.playing &&
        state.processingState != AudioProcessingState.completed;
    return {
      'PlaybackStatus': DBusString(
        !loaded ? 'Stopped' : (playing ? 'Playing' : 'Paused'),
      ),
      'LoopStatus': DBusString(switch (state.repeatMode) {
        AudioServiceRepeatMode.none => 'None',
        AudioServiceRepeatMode.one => 'Track',
        AudioServiceRepeatMode.all ||
        AudioServiceRepeatMode.group => 'Playlist',
      }),
      'Shuffle': DBusBoolean(state.shuffleMode != AudioServiceShuffleMode.none),
      // A paused player reports speed 0, which is not a rate here.
      'Rate': DBusDouble(state.speed > 0 ? state.speed : 1),
      'Metadata': DBusDict.stringVariant(_metadata()),
      // PORTA has no volume of its own; the desktop's mixer has it.
      'Volume': const DBusDouble(1),
      'MinimumRate': const DBusDouble(_minimumRate),
      'MaximumRate': const DBusDouble(_maximumRate),
      'CanGoNext': DBusBoolean(loaded),
      'CanGoPrevious': DBusBoolean(loaded),
      'CanPlay': DBusBoolean(loaded),
      'CanPause': DBusBoolean(loaded),
      'CanSeek': DBusBoolean(_canSeek),
      'CanControl': const DBusBoolean(true),
    };
  }

  Map<String, DBusValue> _rootProperties() => {
    'Identity': const DBusString('PORTA'),
    'DesktopEntry': const DBusString('com.brisk.porta'),
    'CanQuit': const DBusBoolean(false),
    'CanRaise': const DBusBoolean(true),
    'HasTrackList': const DBusBoolean(false),
    'SupportedUriSchemes': DBusArray.string(const []),
    'SupportedMimeTypes': DBusArray.string(const []),
  };

  Map<String, DBusValue> _properties(String interface) => switch (interface) {
    _root => _rootProperties(),
    _player => {
      ..._playerProperties(),
      'Position': DBusInt64(
        handler.playbackState.value.position.inMicroseconds,
      ),
    },
    _ => const {},
  };

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final value = _properties(interface)[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async =>
      DBusGetAllPropertiesResponse(_properties(interface));

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (!_properties(interface).containsKey(name)) {
      return DBusMethodErrorResponse.unknownProperty();
    }
    if (interface == _player) {
      switch ((name, value)) {
        case ('LoopStatus', DBusString(value: final loop)):
          handler.setRepeatMode(switch (loop) {
            'Track' => AudioServiceRepeatMode.one,
            'Playlist' => AudioServiceRepeatMode.all,
            _ => AudioServiceRepeatMode.none,
          }).ignore();
          return DBusMethodSuccessResponse();
        case ('Shuffle', DBusBoolean(value: final shuffle)):
          handler
              .setShuffleMode(
                shuffle
                    ? AudioServiceShuffleMode.all
                    : AudioServiceShuffleMode.none,
              )
              .ignore();
          return DBusMethodSuccessResponse();
        case ('Rate', DBusDouble(value: final rate)):
          // Zero means pause, by the specification.
          if (rate == 0) {
            handler.pause().ignore();
          } else if (rate > 0) {
            handler.setSpeed(rate.clamp(_minimumRate, _maximumRate)).ignore();
          }
          return DBusMethodSuccessResponse();
        case ('Volume', DBusDouble()):
          return DBusMethodSuccessResponse();
      }
    }
    return DBusMethodErrorResponse.propertyReadOnly();
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    final signature = methodCall.signature.value;
    switch ((methodCall.interface, methodCall.name)) {
      case (_root, 'Raise') when signature.isEmpty:
        // The application itself answers this; it brings its window forward.
        client
            ?.callMethod(
              destination: 'com.brisk.porta',
              path: DBusObjectPath('/com/brisk/porta'),
              interface: 'org.gtk.Application',
              name: 'Activate',
              values: [DBusDict.stringVariant(const {})],
            )
            .ignore();
      case (_root, 'Quit') when signature.isEmpty:
        break;
      case (_player, 'Play') when signature.isEmpty:
        handler.play().ignore();
      case (_player, 'Pause') when signature.isEmpty:
        handler.pause().ignore();
      case (_player, 'PlayPause') when signature.isEmpty:
        (handler.playbackState.value.playing ? handler.pause() : handler.play())
            .ignore();
      case (_player, 'Stop') when signature.isEmpty:
        handler.stop().ignore();
      case (_player, 'Next') when signature.isEmpty:
        handler.skipToNext().ignore();
      case (_player, 'Previous') when signature.isEmpty:
        handler.skipToPrevious().ignore();
      case (_player, 'Seek') when signature == 'x':
        _seekBy(Duration(microseconds: methodCall.values[0].asInt64()));
      case (_player, 'SetPosition') when signature == 'ox':
        _seekTo(
          methodCall.values[0].asObjectPath().value,
          Duration(microseconds: methodCall.values[1].asInt64()),
        );
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse();
  }

  void _seekBy(Duration offset) {
    if (!_canSeek) return;
    final target = handler.playbackState.value.position + offset;
    final length = handler.mediaItem.value?.duration;
    // Past the end means the next one, by the specification.
    if (length != null && target > length) {
      handler.skipToNext().ignore();
    } else {
      handler.seek(target.isNegative ? Duration.zero : target).ignore();
    }
  }

  /// [track] guards against a request made for a song that has since ended.
  void _seekTo(String track, Duration position) {
    final item = handler.mediaItem.value;
    if (!_canSeek || item == null || track != _trackId(item)) return;
    final length = item.duration;
    if (position.isNegative || (length != null && position > length)) return;
    handler.seek(position).ignore();
  }

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectMethod method(String name, [String arguments = '']) =>
        DBusIntrospectMethod(
          name,
          args: [
            for (final type in arguments.split(''))
              DBusIntrospectArgument(
                DBusSignature(type),
                DBusArgumentDirection.in_,
              ),
          ],
        );
    List<DBusIntrospectProperty> properties(String interface) => [
      for (final entry in _properties(interface).entries)
        DBusIntrospectProperty(
          entry.key,
          entry.value.signature,
          access:
              const {
                'LoopStatus',
                'Shuffle',
                'Rate',
                'Volume',
              }.contains(entry.key)
              ? DBusPropertyAccess.readwrite
              : DBusPropertyAccess.read,
        ),
    ];
    return [
      DBusIntrospectInterface(
        _root,
        methods: [method('Raise'), method('Quit')],
        properties: properties(_root),
      ),
      DBusIntrospectInterface(
        _player,
        methods: [
          for (final name in const [
            'Next',
            'Previous',
            'Pause',
            'PlayPause',
            'Stop',
            'Play',
          ])
            method(name),
          method('Seek', 'x'),
          method('SetPosition', 'ox'),
        ],
        signals: [
          DBusIntrospectSignal(
            'Seeked',
            args: [
              DBusIntrospectArgument(
                DBusSignature('x'),
                DBusArgumentDirection.out,
              ),
            ],
          ),
        ],
        properties: properties(_player),
      ),
    ];
  }
}
