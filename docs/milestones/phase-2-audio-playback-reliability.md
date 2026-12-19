# Phase 2 — Audio playback reliability (Stage 1)

**Status:** In progress. Code audit complete; device matrix below is run on `A202SH` (Android 14, `com.brisk.porta`) and each row is filled in only after it is observed.
**Scope:** Prove that music keeps playing, stops and resumes correctly under the conditions a phone actually meets, and replace silent failures with clear messages. No new features.
**Out of scope:** Writing tags into files (owner decision: PORTA-only edits), new library features (Stage 2), large-screen layout (Stage 3).

## 1. Code audit

What already works, from `audio_controller.dart` and `playback_session.dart`:

- A file that cannot be opened is flagged unavailable and the queue moves on. `_failed` stops after one full pass, so a queue where nothing plays does not loop (`_consecutiveFailures < queue.length`). Covered by `audio_controller_test.dart`.
- A decode failure while loading becomes `PlaybackStatus.failed` with a message, and the same skip rule applies.
- Audio focus that cannot be acquired is reported ("Audio is in use by another app. Try again.") instead of playing over another app.
- Crossfade is handled by a second `PlaybackSession` that fades in while the first fades out (`_maybeCrossfade`).

Gaps found, each to be settled by a device observation before any code change:

| ID | Gap | Why it matters | How it will be settled |
| --- | --- | --- | --- |
| G1 | `player.stream.error` is acted on only while `loading` (or after a video decoder failure). An error that arrives during playback is ignored. | If a card is pulled or a file becomes unreadable mid-track, playback may stall with no message. | Reproduce on the phone (R9). Treating any mpv error log as fatal is unsafe, because recoverable decode warnings also use it, so the fix, if needed, must be a stall check on position, not an error trigger. |
| G2 | Each track is a separate `PlaybackSession`. With crossfade at 0 s there may be an audible gap between tracks. | Albums recorded to play continuously (live, classical, mixes) are broken by silence. | Measure the gap (R5). Only a measured gap above ~100 ms justifies a design for gapless. |
| G3 | The unavailable-file message is one sentence for several causes (deleted, card removed, permission revoked). | The listener cannot tell what to do. | Review wording once R9 shows which cause is reachable. |

## 2. Device matrix

Procedures use `adb` where the platform allows it. `adb shell cmd media_session dispatch <play|pause|play-pause|next|previous|stop>` sends the same media key a headset or Bluetooth button sends, so row R1 exercises PORTA's session without extra hardware.

| ID | Check | Procedure | Pass when | Result |
| --- | --- | --- | --- | --- |
| R1 | Media buttons | Play a track. `adb shell cmd media_session dispatch pause`, then `play`, `next`, `previous`. | Each action takes effect within a second and the notification state follows. | Pending |
| R2 | Notification and lock screen | Play, lock the screen (`input keyevent 26`), wake it, read `dumpsys media_session`. | A `com.brisk.porta` session is active with title, artist, play state and the seek action while playing. | Pending |
| R3 | Background playback | Play, press Home, open another app for 60 s. | Playback continues and the notification stays. | Pending |
| R4 | Audio focus | Start playback in another app while PORTA plays, then return. | PORTA pauses and does not resume by itself over the other app. | Pending |
| R5 | Gap between tracks | Play the last 5 s of a track with crossfade off and watch the session position and state across the change (`dumpsys media_session`, repeated at 100 ms). | Record the measured gap in ms. Pass if under 100 ms, otherwise open a gapless design brief. | Pending |
| R6 | Crossfade | Set crossfade to 3 s and let a track end. | The next track begins before the first ends, and the queue does not double-advance. | Pending |
| R7 | Process death | Play, set a position, `am force-stop com.brisk.porta`, relaunch. | Home offers the track with the saved position and playback does not start by itself. | Pending |
| R8 | Equalizer and ReplayGain | Turn the equalizer on with a preset, then off. Play a tagged track with ReplayGain on. | No error message, playback stays up, and the engine status line matches. Audible change is for the owner to confirm. | Pending |
| R9 | Unreadable media mid-track | Needs the owner: eject or unmount the SD card while a track from it plays. | A clear message and the queue moves on, or a settled G1 fix. | Pending (physical) |
| R10 | Headset or Bluetooth disconnect | Needs the owner: unplug a wired headset or disconnect Bluetooth while playing. | Playback pauses. | Pending (physical) |

Rows marked physical cannot be driven over `adb` and need the owner at the phone.

## 3. Exit criteria

- Every row has an observed result, or is listed as deferred to the owner with the reason.
- Each confirmed gap has a regression test where the behaviour can be reached without a device, and a recorded measurement where it cannot.
- `flutter analyze` and `flutter test` are clean after the last edit, and the debug APK is re-run on the phone.
- [Release readiness](../design/RELEASE-READINESS.md) and [Progress](../PROGRESS.md) are updated with what was observed.
