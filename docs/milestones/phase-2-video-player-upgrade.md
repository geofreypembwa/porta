# Phase 2 — Video Player Upgrade (X Player–style controls) and Coloured Video Lists

**Status:** Implemented on `feature/audio-experience-upgrade`. Analysis and the full automated suite pass on the Fedora test computer (see Verification). **Not yet checked on a phone**: the phone was disconnected when the build was ready.
**Requested:** 2026-12-03, by the developer, with screenshots of another player as the reference. Its features and layout were rebuilt in PORTA's own look (dark overlay, ember accent). Its name, branding and colours were not copied.
**Confirmed decision:** in portrait the picture fills the screen with the controls over it, like the reference (developer's choice).

---

## What changed

| Area | Change | Files |
| --- | --- | --- |
| Gestures | Sideways swipe seeks (right forward, left back) with a "09:58 [+00:16]" preview and one seek on lift. **Left side** up/down = volume, **right side** = brightness, each with an edge level bar and a centre value. Touch-and-hold plays faster (default 2×) until release, with optional vibration. | `video_player_screen.dart` |
| System volume (Android) | The volume swipe and the More panel slider change Android's media volume in its own steps, without the system volume panel. Other platforms keep PORTA's player volume. Supersedes the earlier "never the system volume" decision (see [Video design](../design/VIDEO-DESIGN.md)). | `VideoSupport.kt` (`getVolume`, `setVolume`), `video_platform.dart` |
| Brightness level | `brightness()` now reports the system level while the window follows it, so the swipe starts from the brightness the viewer sees. | `VideoSupport.kt`, `video_platform.dart` |
| Layout | Full-screen picture in every orientation. Top bar: Back, title, Subtitles, Queue, More. Quick row: rotation lock (Android), Mute, Background play, Speed and a ">" that opens a labelled toolbar (Night mode, A–B repeat, Pop-up play, Mirror, Auto rotate, Mute, Background play, Speed, Sleep timer). Bottom: timeline; Lock, Previous, Play, Next, Picture size, Fullscreen (skip buttons from 520 dp). The details list under the picture is gone; its content moved into the panels. | `video_player_screen.dart` |
| Panels | Speed (0.25–8×, −/+, chips, Remember speed, Hold to speed up, hold speed, vibration), Picture size (Fit/Fill/Original/Stretch, standard and cinema shapes, Remember picture size, Reset zoom), Queue (autoplay switch, shuffle, Edit queue, thumbnails) and More (actions grid, Play grid, Repeat Off/All/One, brightness and volume sliders, decoder Auto/HW/SW). They slide from the right in landscape and up from the bottom in portrait. | `video_player_chrome.dart`, `video_player_screen.dart` |
| Motion | Panels slide in over 300 ms and out over 220 ms. Toolbar slide and fade, Mirror flip, Play icon change and toggle colours are all animated. Everything is instant with reduced motion. | as above |
| Settings | New: `rememberSpeed`, `longPressSpeedUp`, `longPressSpeed` (1.25–4), `longPressVibrate`, `rememberPicture`, `pictureFit`, `pictureAspect`. The speed range is widened from 0.25–3 to 0.25–8. `defaultSpeed` (stored but unused before) is now applied when Remember speed is on. | `video_store.dart`, `video_playback.dart` |
| Video lists | Each row and grid card takes its thumbnail's strongest colour, as strongly as the picture is colourful. The colour is read at 16 × 9 px and cached for 600 videos; it fades in. Black-and-white thumbnails and missing thumbnails keep the plain surface. | `video_tint.dart`, `video_common.dart`, `video_list_view.dart` |

### Not taken from the reference, and why

- **Cast, online subtitle download, AI subtitles and translation:** these need the network, and PORTA keeps local viewing offline.
- **Equalizer for video:** Audio has one; the video engine's audio filters are not wired up. This is a candidate for a separate change.
- **Screenshot button on phones:** saving a frame uses the desktop save dialog; Android has no save target for it yet. Desktop shows the button at the right edge.
- **HD "visual enhancer":** the existing *Adjust picture* (brightness, contrast, saturation, gamma, hue) is in the More panel instead.

### Example: control and data flow (volume swipe on Android)

The finger lands on the left half of the picture and moves up. The surface `GestureDetector` passes the move to `_scaleUpdate`. It sees a mostly vertical move that started on the left, so it chooses `_Drag.volume` and asks `VideoPlatform.mediaVolume()`. That calls `getVolume` on the `porta/video` channel and gets, for example, `(6, 15)`. Each later move converts the finger's travel into steps; three quarters of the screen height covers the whole range. When the step changes, it calls `setMediaVolume(7)` → `AudioManager.setStreamVolume(STREAM_MUSIC, 7, 0)`. `_showHud` updates the left level bar to 7/15 and the centre pill to "Volume : 7". When the finger lifts, `_scaleEnd` announces "Volume : 7" to screen readers, and the bar fades out 700 ms later.

## Tests

- `video_workspace_test`:
  - **swipes**: left side lowers the volume and shows "Volume : …"; the right side never changes the volume; a sideways swipe previews "[+…]" and seeks forward on lift.
  - **holding plays faster**: 2× while held, back to 1× on release.
  - **speed and picture panels**: 4× from a chip; Close; Remember picture size with 2.35:1 is stored; system Back closes the panel and stays in the player.
  - **More panel and quick actions**: Mute and Unmute, open and close the labelled toolbar, Night mode reports its toggled state, Repeat One.
- `video_test`:
  - Thumbnail colours: purple reads purple; yellow wins over grey and a little blue; black-and-white has no colour; vivid tints its row more than muted.
  - The stored speed clamp is now 8.

## Verification

- **Fedora test computer, 2026-12-03** (Flutter 3.50.0 / Dart 3.14.0; every tracked `.dart` file under `lib/` and `test/` and the Kotlin sources confirmed identical to this working tree): `flutter analyze` found no issues; `flutter test` passed (**344 passed, 16 skipped**).
- **Android build:** `flutter build apk --debug` succeeded on the Fedora test computer, so the new Kotlin channel methods compile.
- **Not run:**
  - Phone checks: the phone was not connected when this was ready; adb listed no devices.
  - Linux native build: the mpv development headers are missing on the Fedora computer.
- **To check on the phone:**
  - Gesture feel and sensitivity, and the system volume steps.
  - That brightness starts from the current level and is restored on leaving the player.
  - Hold-to-speed-up vibration.
  - Panel slide smoothness in both orientations.
  - Portrait full-screen layout on a 360 dp-wide phone.
  - List colours on real thumbnails in light and dark themes.
  - Scrolling smoothness of a long video list with colours.
