# Phase 2 — Video Player Upgrade (X Player–style controls) and Coloured Video Lists

**Status:** Implemented on `feature/audio-experience-upgrade` (first pass 98e53b1, swipe crash fix 9637b00). A second pass matched the controls to the reference player side by side on the developer's phone (see *Matching pass*). Analysis and the full automated suite pass on the Fedora test computer (see Verification).
**Requested:** 2026-12-03, by the developer, with screenshots of another player as the reference. Its features and layout were rebuilt in PORTA's own look (dark overlay, ember accent). Its name, branding and colours were not copied.
**Confirmed decisions:**
- In portrait the picture fills the screen with the controls over it, like the reference (developer's choice).
- **Left side** up/down = volume, **right side** = brightness, swapped from the reference. Each level bar shows on the edge **opposite** the finger, as the reference does (developer's choice, 2026-12-03).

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

## Matching pass (2026-12-03)

Both players ran the same episode on the developer's phone (Android 14), and their screens were compared one by one. Differences that changed how a control works were fixed:

| Area | Before | Now (as the reference) |
| --- | --- | --- |
| Bottom row | Lock, Previous, Play, Next, Picture size, Fullscreen | Lock \| skip back, Previous, Play, Next, skip forward \| Speed, Ratio. Fullscreen is desktop only. |
| Quick row and toolbar | Rotation lock icon; the toolbar had a close button and Sleep timer | "Switch to portrait/landscape", a "1X" speed chip; the toolbar has no close button, folds back when the controls hide, and its items are round labelled buttons |
| Panels | One page each, with −/+ speed buttons | Pages inside panels: Speed → Advanced settings → Long-press speed; Subtitle → track list. Back goes up one page. Closing a panel leaves the controls hidden. |
| Ratio | "Picture size" | Named "Ratio", with Screen/Standard/Cinema rows, *Remember ratio* and a "Switched to 16:9 aspect ratio." toast |
| Queue | Separate autoplay switch and shuffle button | "Queue (N)" with one play-mode button (Order, Repeat one, Shuffle, Repeat all, Play once); thumbnails show durations |
| More | No Share; no Custom section | Share (Android share sheet) in the bottom row; Custom → Screenshot shows or hides the screenshot button |
| Screenshot | Desktop only | A camera button at the right edge on phones too; saves a PNG to Pictures/PORTA (Android 10+) |
| Seek swipe | A pill in the middle | Controls hide; a seek bar at the bottom with "19:20 [+00:14]" over the thumb, and on Android the frame at the target above it. A full width is 2 minutes. |
| Volume and brightness | Bar on the finger's edge | Bar on the opposite edge; labels "Volume :  11", "Brightness :  27%" |
| Hold to speed up | A centre message | "▶ 2X speed playing" pill at the top; hold speeds 0.5×, 1.5×, 2×, 3×, 4× |
| System bars | Always shown | Hidden with the controls on phones, shown again with them |
| Toolbar labels | Fixed 72 dp: "Background play" broke as "Backgroun" / "d play" on the phone | Each button is as wide as its longest word in PORTA's font (72 dp at least), so labels break only between words |
| More → Volume slider | A dotted row of 15 step marks | A plain line, still moving in the system's 15 steps |
| Panel rows | Switch rows started at Material's 16 dp, links and headings at 20 dp, so "Long-press speed" sat out of line | Every row in a panel starts at 20 dp |
| Subtitle → Current subtitle | "Loki…English.srt · Unknown language", cut off | The subtitle's own name ("Loki…English.srt"); the full description stays on the track list page |

### Not taken from the reference, and why

- **Cast, online subtitle download, AI subtitles and translation:** these need the network, and PORTA keeps local viewing offline.
- **Equalizer for video:** Audio has one; the video engine's audio filters are not wired up. This is a candidate for a separate change.
- **Delete (More panel):** PORTA's video section has no delete action anywhere yet; deleting the playing file from the player would be a new feature with its own confirmation and storage rules.
- **Edit and Others (More panel):** the reference's video editor and its extra menu have no PORTA counterpart. Previous/Next frame and Diagnostics take that row instead.
- **HD "visual enhancer":** the existing *Adjust picture* (brightness, contrast, saturation, gamma, hue) is in the More panel instead.

### Example: control and data flow (volume swipe on Android)

The finger lands on the left half of the picture and moves up. The surface `GestureDetector` passes the move to `_scaleUpdate`. It sees a mostly vertical move that started on the left, so it chooses `_Drag.volume` and asks `VideoPlatform.mediaVolume()`. That calls `getVolume` on the `porta/video` channel and gets, for example, `(6, 15)`. Each later move converts the finger's travel into steps; three quarters of the screen height covers the whole range. When the step changes, it calls `setMediaVolume(7)` → `AudioManager.setStreamVolume(STREAM_MUSIC, 7, 0)`. `_showHud` updates the left level bar to 7/15 and the centre pill to "Volume : 7". When the finger lifts, `_scaleEnd` announces "Volume : 7" to screen readers, and the bar fades out 700 ms later.

Files changed in the matching pass: `video_player_screen.dart`, `video_player_chrome.dart` (`PlayerPanel` pages, `PanelAction`, `PanelLink`, `PlayerToast`), `video_sheets.dart` (speeds, Ratio rows), `video_store.dart` (`screenshotButton`, hold speed 0.5–4), `video_platform.dart` (`saveImage`, `previewFrame`, `releasePreview`) and `VideoSupport.kt` (MediaStore save, seek preview frames).

### Example: control and data flow (seek preview on Android)

A sideways swipe makes `_scaleUpdate` choose `_Drag.seek` and set `_seekTarget`, for example 19:20. `_requestFrame` sends `previewFrame(file:///…/Loki_E05.mp4, 19:20)` on the `porta/video` channel, unless a request is already running. On its worker thread `VideoSupport.previewFrame` opens the file once for the whole swipe, reads the nearest key frame at 240 px wide and returns it as a JPEG. When the bytes arrive, the seek strip shows them over "19:20 [+00:14]", and if the finger has moved on, the next frame is asked for. When the finger lifts, `_scaleEnd` seeks once and `releasePreview` closes the file.

## Tests

- `video_workspace_test`:
  - **swipes**: left side lowers the volume and shows "Volume : …"; the right side never changes the volume; a sideways swipe previews "[+…]" and seeks forward on lift.
  - **holding plays faster**: 2× while held, back to 1× on release.
  - **speed and ratio panels change the player and go back**: the "1X" chip opens Speed; 4× from a chip; Advanced settings and Long-press speed pages with "Back to …"; Ratio with *Remember ratio* and 2.35:1 stored, and its toast; system Back closes the panel and stays in the player.
  - **quick actions, the More panel and the Subtitle panel**: Mute and Unmute, the toolbar's Night mode reports its toggled state, Repeat one, the Subtitle page.
  - **toolbar labels break between words, never inside one**: "Background play" gets a width that keeps "Background" on one line; "Mute" keeps 72 dp.
- `video_test`:
  - Thumbnail colours: purple reads purple; yellow wins over grey and a little blue; black-and-white has no colour; vivid tints its row more than muted.
  - The stored speed clamp is now 8.

## Verification

**Matching pass (2026-12-03):** see the bottom of this section. The earlier first-pass record follows.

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

### Matching pass verification

- **Fedora test computer, after the final edits:** every changed `.dart` and Kotlin file was confirmed identical on both machines. `flutter analyze` found no issues; `flutter test` passed (**345 passed, 16 skipped**).
- **Android build:** the debug build with the new Kotlin (`previewFrame`, `releasePreview`, `saveImage`) compiled, installed and launched on the phone.
- **Phone (A202SH, Android 14), on screen, against screenshots of the reference:**
  - Passed: landscape layout; Speed and Ratio panels (16:9 selected, its toast); More panel top to bottom; expanded toolbar (after the label fix); Resume from a saved position; seek swipe with the frame preview ("1:01 [+0:29]" over the right frame); volume swipe (centre value, bar on the right; system media volume changed, then restored); brightness swipe (bar on the left); "▶ 4X speed playing" while held; the screenshot button saving a PNG to Pictures/PORTA with its toast; Share opening the Android share sheet with the video; portrait layout and the Speed panel sliding up in portrait.
  - Also passed on screen: the Advanced settings page (after aligning its rows), the Queue panel (thumbnail durations, the play-mode button stepping through every mode with its toast) and the Subtitle panel (switch on with the loaded .srt, Open file, style, delay).
  - Seen once, not reproduced: after a phone call, Resume once started at 0:01 instead of 6:00. Resume worked normally afterwards.
  - Noted: the screenshot toast appears about a second after the tap, while the frame is captured and saved as PNG.
  - The shorter "Current subtitle" value is covered by analysis and the suite but was not seen on screen: an incoming call arrived, and checks stopped so no tap could land on it.
  - Not checked: hold vibration, Pop-up play, Linux and desktop builds.
