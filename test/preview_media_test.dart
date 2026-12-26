import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/preview/audio_preview.dart';
import 'package:porta/features/preview/video_preview.dart';
import 'package:porta/features/video/data/video_platform.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack _track(String name) => AudioTrack(
  reference: Uri.file('/music/$name.mp3'),
  details: FileDetails(name: '$name.mp3'),
  folder: '/music',
  duration: const Duration(minutes: 3),
  tags: AudioTags(title: name),
);

SelectedFile _file(AudioTrack track) => SelectedFile(
  details: track.details,
  access: TestFileAccess(Uint8List(0)),
  reference: track.reference,
);

class _Frames extends VideoPlatform {
  _Frames() : super(android: false);

  final asked = <Duration>[];
  var released = 0;

  @override
  Future<Uint8List?> previewFrame(
    Uri reference,
    Duration at, {
    int width = 240,
  }) async {
    asked.add(at);
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<void> releasePreview() async => released++;
}

void main() {
  test('hearing a song pauses the music, then gives it back', () async {
    final coordinator = MediaCoordinator();
    var playing = true;
    coordinator.register(
      MediaKind.audio,
      isPlaying: () => playing,
      pause: () async => playing = false,
      resume: () async => playing = true,
    );
    late FakePlayer own;
    final source = AudioPreview(
      _track('Other'),
      coordinator,
      (track) async => own = FakePlayer(_file(track)),
    );
    expect(playing, isTrue, reason: 'silent until play');
    await source.toggle();
    expect(playing, isFalse);
    expect(own.state.playing, isTrue);
    source.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(own.disposed, isTrue);
    expect(playing, isFalse, reason: 'the card moved on, not closed');
    source.closed();
    await Future<void>.delayed(Duration.zero);
    expect(playing, isTrue);
  });

  test('playing something else is not undone when the card closes', () async {
    final coordinator = MediaCoordinator();
    var playing = true;
    var resumed = 0;
    coordinator.register(
      MediaKind.audio,
      isPlaying: () => playing,
      pause: () async => playing = false,
      resume: () async => resumed++,
    );
    late FakePlayer own;
    final source = AudioPreview(
      _track('Other'),
      coordinator,
      (track) async => own = FakePlayer(_file(track)),
    );
    await source.toggle();
    // A video starts, from anywhere: the preview falls silent.
    await coordinator.claim(MediaKind.video);
    expect(own.state.playing, isFalse);
    source.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(resumed, 0, reason: 'the video is playing now');
  });

  test('a song that cannot be opened says so', () async {
    final source = AudioPreview(
      _track('Broken'),
      null,
      (track) async => FakePlayer(_file(track), fail: true),
    );
    await source.toggle();
    expect(source.failed.value, isTrue);
    source.dispose();
  });

  test('a song still opening stays silent once PORTA is left', () async {
    late FakePlayer own;
    final source = AudioPreview(
      _track('Other'),
      null,
      (track) async => own = FakePlayer(_file(track)),
    );
    final asked = source.toggle();
    source.hide();
    await asked;
    expect(own.state.playing, isFalse);
    source.dispose();
  });

  test('looking at a song leaves the queue and counts alone', () async {
    final audio = AudioServices.inMemory();
    final track = _track('Other');
    final source = AudioPreview(
      track,
      audio.controller.coordinator,
      (track) async => FakePlayer(_file(track)),
    );
    await source.toggle();
    await source.seek(const Duration(minutes: 2));
    source.dispose();
    expect(audio.controller.queue.isEmpty, isTrue);
    expect(audio.store.entry(track.reference)?.plays ?? 0, 0);
  });

  test('the video line has at most a hundred places along it', () async {
    final frames = _Frames();
    final source = FramePreview(
      Uri.file('/v/film.mp4'),
      const Duration(hours: 1, minutes: 40),
      frames,
    );
    await source.load();
    expect(source.steps, 101);
    expect(source.at(50), const Duration(minutes: 50));
    expect(source.label(100), '1:40:00 / 1:40:00');
    await source.frame(50);
    expect(frames.asked, [Duration.zero, const Duration(minutes: 50)]);
    // Places passed over while one is read are not read.
    final skipped = source.frame(1);
    final wanted = source.frame(2);
    await Future.wait([skipped, wanted]);
    expect(frames.asked.length, 3);
    source.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(frames.released, 1);
  });
}
