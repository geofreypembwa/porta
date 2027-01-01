import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/media/interruptions.dart';

/// A player and a phone: [music] is PORTA playing, [other] what else sounds.
class _Rig {
  _Rig({this.background = true, this.video = false}) {
    interruptions = Interruptions(
      playing: () => music,
      pause: () async => music = false,
      lost: () async => released++,
      resume: () async => _play(),
      resumeLater: () async {
        if (refused) return false;
        _play();
        return true;
      },
      background: background,
      goOn: video ? null : () => setting,
      look: () async => (busy: other, headphones: headphones),
      now: () => time,
    );
  }

  final bool background, video;
  late final Interruptions interruptions;

  bool music = true, other = false, headphones = false;
  bool setting = true, refused = false;
  int plays = 0, released = 0;
  var time = DateTime(2027);

  void _play() {
    music = true;
    plays++;
  }

  /// Another app takes the sound and never says it is done.
  Future<void> takenForGood() => interruptions.handle(
    AudioInterruptionEvent(true, AudioInterruptionType.unknown),
  );

  Future<void> takenBriefly() => interruptions.handle(
    AudioInterruptionEvent(true, AudioInterruptionType.pause),
  );

  Future<void> givenBack() => interruptions.handle(
    AudioInterruptionEvent(false, AudioInterruptionType.pause),
  );

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      time = time.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
  }
}

void main() {
  testWidgets('music goes on after another app’s sound ends', (tester) async {
    final rig = _Rig()..other = true;
    await rig.takenForGood();
    expect(rig.music, isFalse);
    expect(rig.released, 1, reason: 'the next play must ask for the sound');

    await rig.pass(tester, 20);
    expect(rig.plays, 0, reason: 'the other sound is still playing');

    rig.other = false;
    await rig.pass(tester, 2);
    expect(rig.plays, 0);
    await rig.pass(tester, 1);
    expect(rig.plays, 1);
    expect(rig.interruptions.waiting, isFalse);
    await rig.pass(tester, 30);
    expect(rig.plays, 1);
  });

  testWidgets('a gap between two short videos does not count', (tester) async {
    final rig = _Rig()..other = true;
    await rig.takenForGood();
    await rig.pass(tester, 5);
    rig.other = false;
    await rig.pass(tester, 2);
    rig.other = true;
    await rig.pass(tester, 5);
    expect(rig.plays, 0);
    rig.interruptions.cancel();
  });

  testWidgets('an app that has not made a sound yet gets longer', (
    tester,
  ) async {
    final rig = _Rig();
    await rig.takenForGood();
    await rig.pass(tester, 8);
    expect(rig.plays, 0);
    await rig.pass(tester, 2);
    expect(rig.plays, 1);
  });

  testWidgets('after ten minutes the music stays stopped', (tester) async {
    final rig = _Rig()..other = true;
    await rig.takenForGood();
    rig.time = rig.time.add(const Duration(minutes: 10));
    await rig.pass(tester, 1);
    rig.other = false;
    await rig.pass(tester, 30);
    expect(rig.plays, 0);
    expect(rig.interruptions.waiting, isFalse);
  });

  testWidgets('a pause by the person, or something else started, ends the '
      'wait', (tester) async {
    for (final end in [
      (_Rig rig) => rig.interruptions.cancel(),
      (_Rig rig) => Interruptions.somethingStarted(),
    ]) {
      final rig = _Rig()..other = true;
      await rig.takenForGood();
      await rig.pass(tester, 3);
      end(rig);
      rig.other = false;
      await rig.pass(tester, 30);
      expect(rig.plays, 0);
    }
  });

  testWidgets('pulled headphones keep the music stopped', (tester) async {
    final rig = _Rig()
      ..other = true
      ..headphones = true;
    await rig.takenForGood();
    await rig.pass(tester, 3);
    rig
      ..headphones = false
      ..other = false;
    await rig.pass(tester, 30);
    expect(rig.plays, 0);
  });

  testWidgets('a refused start is tried again', (tester) async {
    final rig = _Rig()..refused = true;
    await rig.takenForGood();
    await rig.pass(tester, 20);
    expect(rig.plays, 0);
    rig.refused = false;
    await rig.pass(tester, 10);
    expect(rig.plays, 1);
  });

  testWidgets('paused music, the setting off, a video or a screen player '
      'are left alone', (tester) async {
    for (final rig in [
      _Rig()..music = false,
      _Rig()..setting = false,
      _Rig(video: true),
      _Rig(background: false),
    ]) {
      await rig.takenForGood();
      await rig.pass(tester, 30);
      expect(rig.plays, 0);
      expect(rig.released, 1);
    }
  });

  testWidgets('a short interruption ends when Android says so', (tester) async {
    final rig = _Rig();
    await rig.takenBriefly();
    await rig.takenBriefly();
    expect(rig.music, isFalse);
    await rig.givenBack();
    expect(rig.plays, 1);
    await rig.givenBack();
    expect(rig.plays, 1);
    expect(rig.released, 0);

    final video = _Rig(video: true);
    await video.takenBriefly();
    await video.givenBack();
    expect(video.plays, 1, reason: 'videos keep going on after a call');

    final off = _Rig()..setting = false;
    await off.takenBriefly();
    await off.givenBack();
    expect(off.plays, 0);
  });

  testWidgets('a short interruption that turns out to be for good', (
    tester,
  ) async {
    final rig = _Rig()..other = true;
    await rig.takenBriefly();
    await rig.takenForGood();
    rig.other = false;
    await rig.pass(tester, 10);
    expect(rig.plays, 1);
    await rig.givenBack();
    expect(rig.plays, 1);
  });
}
