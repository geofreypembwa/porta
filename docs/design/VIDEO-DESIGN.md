# PORTA Video — design, playback architecture and capabilities

Supporting phrase: *Your videos, within reach.* The screen-by-screen status is in the [Video screen matrix](VIDEO-SCREEN-MATRIX.md). How Video and Audio share resources is in the [media integration contract](MEDIA-INTEGRATION-CONTRACT.md). Evidence and open checks are in the [Phase 1 baseline](../milestones/phase-1-baseline.md) and [Release readiness](RELEASE-READINESS.md).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Work directly on `main`, not a separate branch or worktree. | Developer decision | Chosen by the developer at the start of this work. |
| Every new session opens Video on **Player**. Explore, its folder, the Player tab, scroll offsets and search history live in memory only. | Brief's proposed default, adopted | Consistent with Audio. |
| Sort order and list/grid view **are persisted per list**. | Brief requirement | The brief flagged Audio's sort reset. `VideoStore.setSort` and `setGrid` keep each list's choice across restarts. |
| Keep libmpv (media_kit) as the only engine. | Engineering recommendation | Already tested for video. One engine for both features. No new native libraries. |
| One app-wide `VideoPlayback` owning a `PlayQueue<VideoItem>` and one `VideoSession` at a time. | Brief requirement | Fullscreen, rotation, sheets, picture-in-picture and the floating player all reuse the same session and texture. |
| `PlayQueue` made generic and shared; `MediaCoordinator` added. | Shared change, documented first | Reuse the tested queue instead of copying it. Prevent two audible sessions. |
| Video metadata and thumbnails on Android come from `MediaMetadataRetriever` in a new `VideoSupport.kt`, through `SharedStorage.openReadOnly`. | Engineering recommendation | No new package. It reads container metadata and one frame per thumbnail, never the whole file. It uses the same path and permission checks as browsing. |
| Thumbnails try 10%, 33% and 50% of the duration and skip frames that are almost black. | Brief requirement | Avoids black opening frames. |
| Desktop has no thumbnails. MP4/MOV duration is read from the container; other formats learn their duration on first play. | Limitation | A second decoder per thumbnail would be heavy and unverified on this host. |
| Tapping a video makes the list the queue but **stops at the end**, unless it is a playlist, Play all, Shuffle, Add to queue, or Autoplay is on. Browse and Open with play a single video. | Brief's proposed default, adopted | Never start unexpected media because it is next in a folder. |
| Resume defaults to **Ask**, with Resume and Start over. Positions in the first or last 10 seconds, or in videos under 30 seconds, are not kept. | Brief's recommended default | Avoids meaningless resume prompts. |
| A view counts after **30 seconds of watching, or half the video if shorter**, measured from playback, not seeks. Recently watched records the same moment. | Brief's proposed policy, adopted | Pausing, seeking, rotating, opening sheets and rebuilding the player add no watching time. |
| *Record watch history* and *Remember where videos were left* are **separate switches**. | Brief asked to define this | History off does not lose Continue watching, and the reverse. |
| A video counts as watched when playback reaches the end by itself, or when marked by hand. Marking never changes the view count. | Brief requirement | Seeking near the end does not complete a video. |
| Hardware decoding failure retries **once** in software at the same position, with a message. | Brief requirement | No retry loops. Software decoding is never chosen silently for every video. |
| Subtitles are drawn by Flutter from the engine's subtitle text (media_kit's default, libass off). | Platform fact | Text styling works for SRT, WebVTT and text tracks. ASS styling is not preserved and bitmap subtitles are not shown. This is stated in the app. |
| Swipe-to-seek previews and commits **one** seek when the finger lifts. A full-width swipe covers up to 90 s. | Brief requirement | No decoder seek on every pointer event. |
| Brightness gesture changes **this window's** brightness only, and is restored when the player closes. ~~Volume gesture changes PORTA's player volume (0–100), never the system volume.~~ | Brief requirement (volume part superseded 2026-12-03) | Distinguishes screen brightness from picture brightness. |
| **Superseded 2026-12-03:** the player follows the X Player layout the developer asked for. Swipe **left side** up/down for volume and **right side** for brightness. On Android the volume swipe changes the **system media volume** in its own steps (no system panel shown); elsewhere it changes PORTA's player volume. The picture fills the screen in portrait too, and menus are panels over the picture. | Developer request | Matches the gesture layout of common phone players. The system volume is what the phone's buttons change, so the level shown matches them. |
| Leaving the player keeps the video playing in a floating mini player inside PORTA, with picture, Play/Pause and Close. | Brief (VID-19), adopted | It uses the same texture, so there is no second decoder. |

## Architecture

```
Home → Videos tile ──► VideoWorkspaceScreen ── Player (Videos · Playlists · Collections)
                            │                └─ Explore (volumes → folders → files)
DeviceLibrary (index) ──┐   ▼
LocalLibrary (saved) ───┼─► VideoLibrary ──► VideoPlatform ── porta/video ──► VideoSupport.kt
Video folders (desktop)─┘        │            (details, thumbnails, PiP, brightness)
                                 ▼
                           VideoStore (settings, sorts, playlists, history, positions,
                                 │      bookmarks, per-video delays, catalog)
   tap / Play all / Browse       ▼
   ───────────────────────► VideoPlayback ── PlayQueue<VideoItem>
                                 │      └── MediaCoordinator ◄── AudioController
                    one at a time▼
                         EngineVideoSession (PlaybackSession + media_kit VideoController)
                                 │ texture
          ┌──────────────────────┼──────────────────────┐
   VideoPlayerScreen       VideoMiniPlayer        Android picture-in-picture
   (portrait/fullscreen)   (floating, in PORTA)   (same Flutter view)
```

Example: tapping the third video in Explore calls `playVideos(context, folderVideos, start: 2)`. `VideoPlayback.playItems` replaces the queue and `_load` releases any previous session. It then reopens the file through `reopenFile`, which on Android re-checks access and returns a read-only descriptor, and creates an `EngineVideoSession` with the chosen decoder. When the session reports ready, `_ready` waits for a duration, because the engine ignores earlier seeks. It applies speed, volume and this video's saved delays, reads chapters, selects preferred-language tracks and loads a matching subtitle file. It then either seeks to the resume point or waits for the viewer's Resume / Start over choice, and finally claims audio and plays.

## Interactions

- **Controls:** tap to show or hide. They hide after the chosen delay while playing (3 s by default; "Never" is available), but never while paused, seeking, or while a sheet or menu is open.
- **Screen lock:** hides the controls and disables gestures. Tapping shows "Unlock controls". System Back while locked shows the unlock button instead of leaving.
- **Gestures:**
  - Double-tap the left third to skip back and the right third to skip forward. Repeated taps add up. Double-tap the middle to play or pause.
  - Swipe sideways to seek: right moves forward, left moves back. A pill shows the target time and the change, for example "09:58 [+00:16]", and the engine seeks once when the finger lifts.
  - Swipe up or down on the **left** for volume and on the **right** for brightness (Android). A level bar appears at that edge and the value in the middle ("Volume : 11", "Brightness : 80%").
  - Touch and hold the picture to play at the hold speed (2× by default; 1.5×–4×, optional vibration) until the finger lifts.
  - Pinch to zoom from 100% to 400%, and drag to pan while zoomed. Picture size → Reset zoom undoes it.
  - Each gesture can be turned off in Video settings. Every gesture has a visible control as an alternative.
- **Layout (2026-12-03):** the picture fills the screen in every orientation. Over it: a top bar (Back, title, Subtitles, Queue, More), a quick-action row (rotation lock on Android, Mute, Background play, Speed, and an arrow that opens a scrolling labelled toolbar: Night mode, A–B repeat, Pop-up play, Mirror, Auto rotate, Mute, Background play, Speed, Sleep timer), the timeline, and a bottom row (Lock, Previous, Play, Next, Picture size, Fullscreen; skip back and forward when the player is at least 520 dp wide). Desktop adds a Save frame button at the right edge.
- **Panels:** Speed, Picture size, Queue and More slide in over a dimmed picture, from the right in landscape and up from the bottom in portrait. Tapping the picture or Back closes them. Audio track, Subtitles, Bookmarks, A–B, Sleep timer and similar detailed choices still open their existing sheets.
- **Picture size:** Fit, Fill (cuts edges), Original (the video's own size, shrunk only to fit) and Stretch (distorts). Shapes: Original, 16:9, 4:3, 18:9, 19.5:9, 20:9, 21:9, 1:1, and cinema 1.85:1, 2.21:1, 2.35:1, 2.39:1. *Remember picture size* keeps the choice for later videos. Night mode dims the picture only; Mirror flips it.
- **Speed:** 0.25× to 8× in 0.05 steps, with chips and −/+ buttons. *Remember speed* keeps it for later videos and later visits.
- **Back order:** an open sheet or panel closes first; then the screen lock (shows unlock); then fullscreen (exits); then the player (returns to where it was opened). In lists, Back clears the selection first. In Explore, Back goes to the parent folder, and at Explore's top level returns to Library; only Back in Library leaves Videos. Home always opens Videos on Library (2026-12-03).
- **Keyboard (desktop):** Space play/pause, ←/→ seek by the skip intervals, ↑/↓ volume, F fullscreen, Esc exits fullscreen or the player, M mute, N/P next/previous, S subtitles, `.`/`,` next/previous frame, Ctrl+F search in the workspace. Shortcuts only act while the player has focus, so they never fire while typing in a dialog.
- **Motion:** the floating player and the workspace switch resize over 180–200 ms and the controls fade over 220 ms. Panels slide in over 300 ms and out over 220 ms; the quick toolbar slides and fades; Mirror turns the picture over; toggles change colour over 200 ms. All of it is skipped when the system asks for reduced motion.
- **Video list colours:** each row and grid card in the video lists is washed in its thumbnail's strongest colour, as strongly as the picture is colourful: a vivid purple scene gives a clear purple row, a grey one a faint wash, a black-and-white one none. The colour is read from the thumbnail decoded at 16 × 9 pixels and fades in when ready.

## Capabilities

**Key:** **Implemented** means wired to real engine or platform behavior with automated tests where noted. **Not verified on device** means it has not yet been observed on a phone or desktop build. **Not implemented** means no control is shown. **Blocked** means it waits on an agreed shared change.

| Feature | Status |
| --- | --- |
| Library from the device index, saved files and desktop folders; reconciliation on refresh; first-seen dates kept | Implemented (store tests) |
| Android metadata: duration, size, rotation, bitrate, frame count, HDR transfer flag, embedded title | Implemented, not verified on device |
| Android thumbnails (bounded 150 MB cache, invalidated by size and date, clear and disable in settings) | Implemented, not verified on device |
| Desktop thumbnails | Implemented (`DesktopThumbnails` offline `libmpv` frame capture, 150 MB LRU cache, clear in settings; tested with stub capture + opt-in native check) |
| Player and Explore workspaces, adaptive bottom switch, list/grid, persisted sorts, filters, selection | Implemented (widget tests) |
| Continue watching, Recently added, Recently watched, Most watched (with "1 view / N views"), Favorites | Implemented (controller and store tests) |
| Playlists: create, rename, describe, add, remove, reorder, search, play, shuffle, add to queue, delete; unavailable entries kept with Retry and Remove | Implemented |
| M3U/M3U8 import and export | Implemented on Android (SAF) and desktop; remote & unresolved relative entries skipped |
| Custom playlist artwork | Not implemented |
| Portrait player, fullscreen (immersive on Android), rotation lock, picture size, zoom and pan | Implemented, not verified on device |
| Auto-hiding controls, screen lock, double-tap, swipe seek, brightness and volume gestures | Implemented (lock: widget test) |
| Timeline with chapter and A–B markers, remaining-time toggle, single seek on release | Implemented |
| Thumbnail preview while seeking | Not implemented; no frame is shown rather than a made-up one |
| Embedded audio and subtitle tracks, preferred languages | Implemented |
| External SRT/WebVTT (UTF-8, ≤ 1 MiB), automatic matching by filename | Implemented (tests) |
| ASS/SSA styling, bitmap subtitles (PGS, VobSub), legacy encodings, TTML, MicroDVD | Not supported by the current setup; stated in settings |
| Subtitle and audio delay (±0.1 s / ±0.5 s, remembered per video) | Implemented (tests) |
| Subtitle appearance (size, colour, background, outline, position, presets) | Implemented |
| Speed 0.25× to 3× with pitch kept | Implemented |
| Chapters from the container | Implemented (tests) |
| Bookmarks with name and note | Implemented (store tests) |
| A–B repeat using the engine's native loop | Implemented (tests) |
| Frame stepping (engine `frame-step` / `frame-back-step`) | Implemented (tests) |
| Save current frame | Desktop only (system save dialog) |
| Sleep timer (minutes, custom, end of video) | Implemented; video only |
| Picture adjustments (brightness, contrast, saturation, gamma, hue), deinterlace, rotation | Implemented for the default renderer; not applied in the diagnostic MediaCodec output |
| Decoder choice (Automatic, Prefer hardware, Software) with one software fallback | Implemented (tests) |
| Diagnostics from engine properties (decoder in use, codecs, frame rates, dropped frames, A/V sync); privacy-conscious copy | Implemented |
| Android picture-in-picture (button and optional automatic) | Implemented, not verified on device |
| In-app floating player | Implemented (widget test) |
| Audio-only video playback with the screen off; video in the media notification | Implemented: shared `PortaMediaSession` + `Continue video audio in background` toggle in Video settings (default Off) |
| Audio effects or equalizer for video, output-device information | Not implemented |
| Rename, copy, move, delete, share of video files | Not implemented; PORTA has no file-operations framework yet |
| Edit display title (PORTA only, file unchanged) | Implemented |
| Custom thumbnail selection | Not implemented |
| HDR tone-mapping settings | Not implemented; HDR is shown only as source metadata |
| Excluded folders | Not implemented |
| Desktop sidebar layout, drag and drop, context menus | Not implemented; a wide window shows player details beside the picture |

### Containers and codecs

Decoding is libmpv/FFmpeg's. Earlier milestones observed these:

- **Linux (Milestone 07):** H.264/AAC in MP4 and MOV, VP8/Opus in WebM, H.264 with AAC and MP3 in Matroska, and MPEG-4 Part 2 in AVI.
- **Android emulator:** H.264/AAC with the diagnostic MediaCodec output only.

The other listed extensions (`m4v`, `3gp`, `mpeg`, `mpg`, `ts`, `mts`, `m2ts`, `flv`, `wmv`, `asf`, `ogv`) are recognized for listing; recognizing an extension does not mean the file plays. HEVC, AV1, VP9, AC-3, E-AC-3, DTS and 10-bit/HDR need real fixtures on each device. No DRM-protected playback is attempted.

### Black video on the Android emulator

This is still open. Milestone 12 traced it to the default mpv GPU/EGL output on the API 35 emulator. This work did not change the renderer: the default path is unchanged, and the MediaCodec diagnostic flag still works through `EngineVideoSession`. It must be checked on the Sharp AQUOS R7 by watching for moving pictures, not just an advancing timeline.

## Privacy

- Everything works offline. No posters, titles, subtitles or metadata are fetched.
- History, positions, bookmarks, playlists and preferences stay in app-private storage.
- Thumbnails live in the app cache, are capped at 150 MB, and can be cleared.
- Subtitle files are validated: UTF-8 only, at most 1 MiB, with cue structure checked. Playlists are capped at 4 MiB, and remote playlist entries are skipped.
- Folder listings never follow symbolic links, and Android access goes through `SharedStorage`'s existing checks.
- The diagnostics summary contains no filenames or paths.
- Original videos are never modified.
