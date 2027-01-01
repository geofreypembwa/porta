import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/media/mpris.dart';

class _Handler extends BaseAudioHandler {
  final calls = <String>[];

  void show({bool playing = true, Duration position = Duration.zero}) {
    mediaItem.add(
      const MediaItem(
        id: 'audio:7',
        title: 'Song',
        artist: 'Singer',
        duration: Duration(minutes: 3),
      ),
    );
    playbackState.add(
      PlaybackState(
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
        systemActions: const {MediaAction.seek},
      ),
    );
  }

  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> skipToNext() async => calls.add('next');
  @override
  Future<void> seek(Duration position) async =>
      calls.add('seek ${position.inSeconds}');
  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async =>
      calls.add('shuffle ${shuffleMode.name}');
}

void main() {
  const player = 'org.mpris.MediaPlayer2.Player';
  late Directory folder;
  late DBusServer server;
  late DBusClient desktop;
  late DBusRemoteObject remote;
  late _Handler handler;
  late Mpris mpris;

  setUp(() async {
    // A bus of the test's own: the desktop's is never touched.
    folder = await Directory.systemTemp.createTemp('porta-bus-');
    server = DBusServer();
    final address = await server.listenAddress(DBusAddress.unix(dir: folder));
    handler = _Handler();
    mpris = (await Mpris.publish(handler, bus: DBusClient(address)))!;
    desktop = DBusClient(address);
    remote = DBusRemoteObject(
      desktop,
      name: Mpris.busName,
      path: DBusObjectPath('/org/mpris/MediaPlayer2'),
    );
  });

  tearDown(() async {
    await desktop.close();
    await mpris.close();
    await server.close();
    await folder.delete(recursive: true);
  });

  Future<Map<String, DBusValue>> read() => remote.getAllProperties(player);

  /// Replies come back before the handler's own future has run.
  Future<void> call(String name, [List<DBusValue> values = const []]) async {
    await remote.callMethod(player, name, values);
  }

  test('nothing loaded offers nothing to press', () async {
    final properties = await read();
    expect(properties['PlaybackStatus']!.asString(), 'Stopped');
    expect(properties['CanPlay']!.asBoolean(), isFalse);
    expect(properties['CanSeek']!.asBoolean(), isFalse);
  });

  test('a desktop is told what plays and when it changes', () async {
    final changes = StreamIterator(remote.propertiesChanged);
    final first = changes.moveNext();
    // The subscription has to reach the bus before the change is made.
    await read();
    handler.show(position: const Duration(seconds: 30));
    await first.timeout(const Duration(seconds: 5));

    final properties = await read();
    expect(properties['PlaybackStatus']!.asString(), 'Playing');
    final data = properties['Metadata']!.asStringVariantDict();
    expect(data['xesam:title']!.asString(), 'Song');
    expect(data['xesam:artist']!.asStringArray(), ['Singer']);
    expect(data['mpris:length']!.asInt64(), 180 * 1000000);
    expect(properties['Position']!.asInt64(), greaterThanOrEqualTo(30000000));
    await changes.cancel();
  });

  test('the keys reach the player', () async {
    handler.show(position: const Duration(seconds: 30));
    await call('PlayPause');
    await call('Next');
    await call('Seek', [const DBusInt64(10 * 1000000)]);
    await call('Seek', [const DBusInt64(-600 * 1000000)]);
    await remote.setProperty(player, 'Shuffle', const DBusBoolean(true));
    expect(handler.calls, [
      'pause',
      'next',
      'seek 40',
      'seek 0',
      'shuffle all',
    ]);
  });

  test('a position asked for another song is ignored', () async {
    handler.show();
    await call('SetPosition', [
      DBusObjectPath('/com/brisk/porta/track/audio_6'),
      const DBusInt64(5 * 1000000),
    ]);
    await call('SetPosition', [
      DBusObjectPath('/com/brisk/porta/track/audio_7'),
      const DBusInt64(999 * 1000000),
    ]);
    await call('SetPosition', [
      DBusObjectPath('/com/brisk/porta/track/audio_7'),
      const DBusInt64(5 * 1000000),
    ]);
    expect(handler.calls, ['seek 5']);
  });

  test('a jump is announced', () async {
    handler.show(playing: false);
    final seeked = DBusRemoteObjectSignalStream(
      object: remote,
      interface: player,
      name: 'Seeked',
    ).first;
    await read();
    handler.show(playing: false, position: const Duration(seconds: 90));
    final signal = await seeked.timeout(const Duration(seconds: 5));
    expect(signal.values.single.asInt64(), 90 * 1000000);
  });
}
