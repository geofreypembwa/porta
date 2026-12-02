// Opt in on a Linux host with libmpv: PORTA_NATIVE_MEDIA_TEST=1 flutter test
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/equalizer.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/media/playback_session.dart';

void main() {
  final enabled =
      Platform.isLinux &&
      Platform.environment['PORTA_NATIVE_MEDIA_TEST'] == '1';

  test(
    'the controller advances through a real queue and releases each file',
    () async {
      final opened = <String>[];
      final releases = <String>[];
      final controller = AudioController(
        store: AudioStore(),
        open: (track) async {
          final path = track.reference.toFilePath();
          opened.add(track.filename);
          return SelectedFile(
            details: track.details,
            access: _CountingAccess(path, () => releases.add(track.filename)),
            reference: track.reference,
          );
        },
        createPlayer: (file) => PlaybackSession(file, backgroundAudio: true),
      );
      addTearDown(controller.dispose);
      final tracks = [
        for (final name in ['tone.wav', 'tone.flac'])
          AudioTrack(
            reference: File('test/fixtures/media/$name').absolute.uri,
            details: FileDetails(name: name),
          ),
      ];

      await controller.playTracks(tracks);
      await _waitFor(() => controller.playing);
      expect(controller.track!.filename, 'tone.wav');

      // Seek near the end so the first track finishes by itself.
      await _waitFor(() => controller.state.duration > Duration.zero);
      await controller.seek(
        controller.state.duration - const Duration(milliseconds: 300),
      );
      await _waitFor(() => controller.track?.filename == 'tone.flac');
      await _waitFor(() => controller.playing);
      expect(releases, contains('tone.wav'));

      await controller.setRate(1.5);
      await _waitFor(() => controller.state.rate == 1.5);
      await controller.stop();
      expect(controller.active, isFalse);
      await _waitFor(() => releases.length == opened.length);
    },
    skip: !enabled,
  );

  test('the equalizer reaches the real engine as audio filters', () async {
    final controller = AudioController(
      store: AudioStore(),
      open: (track) async => SelectedFile(
        details: track.details,
        access: LocalFileAccess(track.reference.toFilePath()),
        reference: track.reference,
      ),
      createPlayer: (file) => PlaybackSession(file, backgroundAudio: true),
    );
    addTearDown(controller.dispose);
    await controller.playTracks([
      AudioTrack(
        reference: File('test/fixtures/media/tone.flac').absolute.uri,
        details: const FileDetails(name: 'tone.flac'),
      ),
    ]);
    await _waitFor(() => controller.playing);
    await controller.pause();

    await controller.setEffects(
      AudioEffects(
        enabled: true,
        preset: 'Rock',
        gains: equalizerPresets['Rock']!,
        bass: 3,
      ),
    );
    // `unsupported` here means this libmpv build lacks the FFmpeg filters;
    // PORTA then says so in Equalizer instead of pretending.
    expect(controller.effectsStatus, EffectsStatus.applied);

    await controller.setEffects(const AudioEffects());
    expect(controller.effectsStatus, EffectsStatus.bypassed);
    await controller.stop();
  }, skip: !enabled);
}

class _CountingAccess extends LocalFileAccess {
  _CountingAccess(super.path, this._released);

  final void Function() _released;

  @override
  Future<MediaLease> openMedia() async {
    final source = await super.openMedia();
    return MediaLease(source.uri, release: () async => _released());
  }
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for the native player.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
