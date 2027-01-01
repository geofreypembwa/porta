# PORTA Video — design, playback architecture and capabilities

Supporting phrase: *Your videos, within reach.* The screen-by-screen status is in the [screen matrix](#screen-matrix). How Video and Audio share resources is in the [media integration contract](ARCHITECTURE.md#media-integration-contract). Evidence and open checks are in the [Phase 1 baseline](MILESTONES.md#phase-1-baseline) and [Release readiness](PRODUCT.md#release-readiness).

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
| Swipe-to-seek previews and commits **one** seek when the finger lifts. A full-width swipe covers up to 2 minutes (90 s before 2026-12-03). | Brief requirement | No decoder seek on every pointer event. |
| Brightness gesture changes **this window's** brightness only, and is restored when the player closes. ~~Volume gesture changes PORTA's player volume (0–100), never the system volume.~~ | Brief requirement (volume part superseded 2026-12-03) | Distinguishes screen brightness from picture brightness. |
| **Superseded 2026-12-03:** the player follows the X Player layout the developer asked for. Swipe **left side** up/down for volume and **right side** for brightness. On Android the volume swipe changes the **system media volume** in its own steps (no system panel shown); elsewhere it changes PORTA's player volume. The picture fills the screen in portrait too, and menus are panels over the picture. | Developer request | Matches the gesture layout of common phone players. The system volume is what the phone's buttons change, so the level shown matches them. |
| Leaving the player keeps the video playing in a floating mini player inside PORTA, with picture, Play/Pause and Close. | Brief (VID-19), adopted | It uses the same texture, so there is no second decoder. |
| **Clips** is a tab of Videos, for short upright videos in a full-screen feed that is swiped. The Videos tab still lists everything. | Owner decision, 2026-12-24 | People with many reels want to flick through them; the list is for finding one ([ADR-007](ARCHITECTURE.md#adr-007--libraries-and-experiences)). |
| A clip is upright and at most three minutes long. "Not a clip" and "Show in Clips" correct it and win over the rule. Camera videos join only when asked. | Engineering recommendation, approved in the plan | Shape and length are known for every video and need no network. Camera clips already have Gallery. |
| Clips play through the one `VideoPlayback`, "casually": repeating, and leaving no position, history or view. | Engineering recommendation, approved in the plan | Fifty swiped clips would bury the film in Continue watching. |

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
  - Swipe sideways to seek: right moves forward, left moves back, up to 2 minutes across the full width. The controls hide and a seek bar shows at the bottom with the elapsed and total times. Over its thumb is the target time and the change, for example "19:20 [+00:14]". On Android the frame at the target shows above the time, read one frame at a time from a file kept open only for the swipe. The engine seeks once, when the finger lifts.
  - Swipe up or down on the **left** for volume and on the **right** for brightness (Android). The value shows in the middle ("Volume :  11", "Brightness :  80%"). Its level bar shows on the **opposite** edge so the finger never covers it: the volume bar on the right, the brightness bar on the left. The sides are the developer's choice and are swapped from the reference player's; the bar placement matches it.
  - Touch and hold the picture to play at the hold speed (2× by default; 0.5×, 1.5×, 2×, 3× or 4×, optional vibration) until the finger lifts. A "▶ 2X speed playing" pill shows at the top.
  - Pinch to zoom from 100% to 400%, and drag to pan while zoomed. Ratio → Reset zoom undoes it.
  - Each gesture can be turned off in Video settings. Every gesture has a visible control as an alternative.
- **Layout (XPlayer-matched controls over full-screen picture):** the picture fills the screen in every orientation, and on phones the system bars hide with the controls (restoring `SystemUiMode.edgeToEdge` when leaving or exiting fullscreen). Over the picture:
  - Top bar: Back, title, Subtitle, Queue, More.
  - Quick row: Switch to portrait/landscape (phones), Mute, Background play, a speed chip ("1X"), and an arrow that opens a scrolling labelled toolbar (Night mode, A–B repeat, Pop-up play, Mirror, Landscape/Portrait, Mute, Background play, Speed). The toolbar folds back when the controls hide.
  - A Screenshot button at the right edge (More → Custom → Screenshot turns it off). On Android it saves a PNG to `Pictures/PORTA` (Android 10 and later) and says so; desktop asks where to save.
  - The timeline, then the bottom row: Lock | skip back (landscape), Previous, Play, Next, skip forward (landscape) | Speed (landscape), Ratio, Fullscreen (desktop).
- **Panels:** Speed, Ratio, Queue, More and Subtitle slide in over the picture, from the right in landscape and up from the bottom in portrait. Pages inside a panel ("Advanced settings", "Long-press speed", the subtitle track list) open in place with a back arrow. Tapping the picture closes the panel and leaves the controls hidden; system Back goes up one page, then closes. Short messages ("Switched to 16:9 aspect ratio.") show as a toast near the bottom.
  - **Speed:** the current speed, a 0.25×–8× slider, chips (0.25×, 0.5×, 1×, 1.25×, 1.5×, 2×, 4×, 8×) and Advanced settings (Remember speed, Long press to speed up, Long-press speed, Long press vibration).
  - **Ratio:** Screen (Fit, Fill, Original, Stretch), Standard (16:9, 4:3, 18:9, 19.5:9, 20:9, 21:9, 1:1), Cinema (1.85:1, 2.21:1, 2.35:1, 2.39:1) and *Remember ratio*. Fill cuts the edges; Stretch distorts; Original is the video's own size, shrunk only to fit.
  - **Queue:** "Queue (N)" with a play-mode button that steps through Order, Repeat one, Shuffle, Repeat all and Play once. Rows have a drag handle, a thumbnail with the duration, the name and Remove; the playing video is highlighted.
  - **More:** Audio track, Subtitle, Background play, Pop-up play, Bookmark, Favorites, Playlist and Information; Play option (A–B repeat, Timer, Adjust picture, Chapters); Repeat mode; Brightness and Volume sliders; HW/SW decoder; Custom (Screenshot button); Previous frame, Next frame, Share (Android) and Diagnostics.
  - **Subtitle:** an on/off switch, Current subtitle (track list), Open file, Subtitle style and Subtitle delay.
- Night mode dims the picture only; Mirror flips it.
- **Back order:** an open panel closes first (backing up nested pages); then the screen lock (shows unlock); then fullscreen (exits); then the player (returns to where it was opened). In lists, Back clears the selection first. In Explore, Back goes to the parent folder.
- **Keyboard (desktop):** Space play/pause, ←/→ seek by the skip intervals, ↑/↓ volume, F fullscreen, Esc exits fullscreen or the player, M mute, N/P next/previous, S subtitles, `.`/`,` next/previous frame, Ctrl+F search in the workspace. Shortcuts only act while the player has focus, so they never fire while typing in a dialog.
- **Motion:** the floating player and the workspace switch resize over 180–200 ms and the controls fade over 220 ms. Panels slide in over 300 ms and out over 220 ms; the quick toolbar slides and fades; Mirror turns the picture over; toggles change colour over 200 ms. All of it is skipped when the system asks for reduced motion.
- **Video list colours:** each row and grid card in the video lists is washed in its thumbnail's strongest colour (`video_tint.dart`), fading in when the 16 × 9 sample is ready.

## Clips

Code: `domain/clips.dart` (the rule), `presentation/clips_view.dart` (the tab) and `presentation/clip_feed.dart` (the feed).

- **Tab:** a grid of covers, newest first, with the count, Shuffle and a **Camera videos** switch. Long press opens the usual video menu.
- **Feed:** starts at the clip tapped. Swipe sideways (or up and down, a setting) for the next or previous one; each repeats until you move on, or with auto-advance the next one follows when it ends. Tap to pause, touch and hold for the hold speed, drag the thin line at the bottom to seek. At the side: Favorite, Share, Delete and More (Open in player, Mute, Add to playlist, Not a clip, Information, Move to Haven). Arrow keys, Space and Esc work on a computer.
- **One clip ahead:** once a clip plays, the next is opened behind it, paused and silent (`VideoPlayback.prepare`), so a forward swipe only starts it, shortly before the page stops. A clip that was not prepared (going back, or a fast second swipe) opens when the page comes to rest, because opening it mid-swipe made the swipe stutter. Only the one player on screen is heard.
- **Cover:** shown until the picture starts. Leaving the feed stops it. "Open in player" turns the repeat off and counts the video as watched from then on (`VideoPlayback.watchFully`). Clips in Gallery play the same way.
- **Remembered:** the correction in `VideoRecord.clip`; `VideoSettings` keeps `cameraClips`, `clipsUp`, `clipAutoNext`, `clipMuted` and `clipSpeed`. Mute and speed chosen in the feed apply to clips only (`VideoPlayback.useClipSound` and `leaveClips`).
- **Still screens:** the video plugin creates its surface after the next frame, so `EngineVideoSession` asks for one; without it the feed's still cover timed out after 10 seconds.
- **Folders:** with clips in more than one folder, an **All folders** button lists them with their counts, and one can be shown alone; the choice lasts while the tab does.

## Music videos

Code: `lib/features/media/music_video.dart` (the rule, shared with Audio), `data/video_library.dart` and `presentation/music_view.dart`.

- On a phone, a video in the same folder as songs. On a computer, a video in one of Audio's music folders, even when it is in no video folder.
- The person's correction (`VideoRecord.music`) wins. A music video is not listed as a movie or episode unless it was put in Movies by hand.
- The **Music** tab is a video list (list or grid, sorting, Play all, Shuffle).

## Computer and sound

- **Equalizer** (player, More): the filter chain Audio uses (`lib/shared/equalizer.dart`), saved for videos separately and sent as the engine's `af`.
- **Computer:** right-click opens a video's menu; from 1100 px wide (never on Android) the sections are a sidebar.
- **Drag and drop:** video files dropped on the Videos window play, up to 200; other files and folders are left alone (ADR-012).
- **Not done yet:** HDR settings (real HDR files must be tested first), and the phone matrix (codecs, 10-bit, picture-in-picture, notification, lock screen, Bluetooth).

## Tools

- **Trim:** Android's `MediaExtractor` and `MediaMuxer` copy the samples into a new MP4 beside the original (`name (trim).mp4`, numbered when taken). The cut starts at the key frame at or before the chosen time. Formats the muxer cannot hold say so.
- **Clean up:** "likely duplicate" means the same size in bytes and length in seconds; it is a guess, so nothing is preselected. Only "Move to bin" is offered.
- **Recap:** time per title per day, up to 400 days, in the video catalog file. Nothing is counted while watch history is off; clearing history clears it.
- **Kids view:** needs Haven set up. It has its own wall and a player with only play, pause and Back, records no history, and Back asks for the PIN. It cannot stop Android's Home button or notifications, and closing PORTA ends it.

## Finding and organising

- **Explore folders:** cover from the first video; pinned ones head the start page; menu to play all, add to a playlist, move its videos (the shared Move, which never overwrites and keeps playlists and positions), pin and hide. Hidden folders are only left out of Videos and are shown again from Video settings. Renaming a folder itself is not offered: it would change the paths of other files in it that Audio and Documents refer to.
- **Lists:** Watch later is an ordinary playlist made on first use. Smart lists (title words, tag, stars, length, unwatched; up to 30) are rules worked out when shown. Own collections are playlists marked "Show in Collections".
- **Posters:** a JPEG, PNG or WebP up to 8 MB is copied into PORTA's own storage; the original is not touched. "Use picture as poster" in the player is Android only.
- **Search:** title matches come first. "Search inside subtitle files" reads only subtitle files beside videos (not tracks inside them), five lines a video, 100 in all.

## Subtitles

- **Files:** SRT, WebVTT, ASS and SSA up to 1 MB, in UTF-8, UTF-16 with a byte-order mark or Latin-1 (`lib/shared/decode_text.dart`, shared with Documents). ASS/SSA lose their styling; drawings are dropped.
- **Look:** font (the usual one, PORTA's two, the device's serif and mono), bold, size, colour, background and its strength, outline, height; up to 10 own styles by name.
- **Placing:** a sample line is dragged and pinched, then Done or Cancel. Left and right placement is not offered.
- **Second subtitle:** a track of the video or another file, through the engine's `secondary-sid`. It is chosen again for each video.

## Player comforts

- **Gestures:** `gestureSensitivity`, `swapGestureSides` and `doubleTapNext` in `VideoSettings`.
- **Leaving PORTA:** one choice that sets `autoPip` and `backgroundPlay`; no permission to draw over other apps.
- **Portrait controls:** rotate, speed and the arrow; mute and background play are under the arrow. Landscape is unchanged.
- **Floating window:** `FloatingVideo` sits above the app's navigator, shows the same session, keeps its place and width, and steps aside for a full player, Clips and picture-in-picture.
- **Skip intro:** for episodes, a chapter named Intro or Opening, else the start and end marked for that season (`VideoStore.markIntro`). PORTA does not detect intros.

## Movies and Series

Code: `domain/shows.dart` (the rules), `domain/details.dart`, `data/film_files.dart`, `presentation/movies_view.dart`, `film_page.dart`, `details_editor.dart` and `series_view.dart`. Both read the one library and have no index of their own ([ADR-007](ARCHITECTURE.md#adr-007--libraries-and-experiences)).

- **A movie** is 40 minutes or longer, outside the camera's folders and not an episode. An unknown length means no. On a computer, lengths are read at once for MP4, MOV and M4V; other files learn theirs when first played.
- **Banner:** with three or more films, the first one not yet started is shown large above the wall, with Play.
- **An episode** has `S01E02`, `1x02`, `Season 1 Episode 2` or `Episode 2` in its name, or sits in a season folder (`Season 1`, `Show S02`). The show's name is the text before the marker, else the folder. Camera videos are never episodes.
- **One show:** spellings that differ in case, punctuation, a year, a site or release tag are one show; `(US)` and `(UK)` stay apart from each other. Two shows with the same name from different years are shown as one.
- **Names** come from the file name or the title set in PORTA, never from the title tag inside the file.
- **Corrections** (`VideoRecord.movie`, `VideoRecord.series`) win over the rules.
- **Screens:** Movies is a 2:3 poster wall (a film frame over a blurred copy) with Continue watching for films only; a tap opens the film page. Series shows a card for each show; a show opens on the season being watched, with **Next** and season chips, and lists episodes with the usual video menu and selection.
- **Film page:** poster, title, year, length, resolution, format and size; Play or Resume, Start over, Favorite and Add to playlist; the subtitle files found. Watch later comes with Stage 5.
- **Own details** (title, year, up to 10 tags, stars, a note) are kept in PORTA's Video data, follow a renamed or moved file and go when it is deleted for good. They win over what is found beside the film.
- **Countdown:** when playback would move on by itself and the full player is showing, a card gives 5 seconds, with Cancel and Play now. Seeking, pausing, Play or leaving calls it off. With the mini player, pop-up or background playback, and in Clips and repeat one, the next video starts at once. The setting is `VideoSettings.countdown`, on by default.
- **Files beside a film** are untrusted: `<name>.jpg` or `<name>-poster.jpg` (8 MiB at most) and `<name>.nfo` (64 KiB; title, year, plot and genre only, no XML parser). `poster.jpg`, `folder.jpg` and `movie.nfo` count only when the folder holds one video. Links are not followed.

## More containers (plan)

Part of [Every file opens](DOCUMENTS.md#every-file-opens-the-formats-plan) (2027-01-01). M4V, 3GP, WMV and ASF, FLV, MPEG-TS (TS, MTS, M2TS), MPEG-PS (MPG) and OGV are already listed by the libraries; PORTA has to recognise their first bytes to hand them to the player. The engine is the bundled libmpv (its Android build lists their demuxers and video decoders). **Built** (recognised and sent to the player). A file the engine cannot decode says so and keeps its details. None of these has been played on a device yet.

## Capabilities

**Key:** **Implemented** means wired to real engine or platform behavior with automated tests where noted. **Not verified on device** means it has not yet been observed on a phone or desktop build. **Not implemented** means no control is shown. **Blocked** means it waits on an agreed shared change.

| Feature | Status |
| --- | --- |
| Library from the device index, saved files and desktop folders; reconciliation on refresh; first-seen dates kept | Implemented (store tests) |
| Looks for new, moved and deleted files on opening and on return (last scan over a minute old), on pull-down and from Refresh library; keeps the list while a scan runs; leaves out saved files that are gone | Implemented (`video_test.dart`, `library_rescan_test.dart`); seen on an Android 14 phone except the scan-in-progress and missing-card cases |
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
| Thumbnail preview while seeking | Implemented on Android (`VideoSupport.previewFrame` / `releasePreview` for `file://` and `content://`) |
| Embedded audio and subtitle tracks, preferred languages | Implemented |
| External SRT/WebVTT (UTF-8, ≤ 1 MiB), automatic matching by filename | Implemented (tests) |
| ASS/SSA styling, bitmap subtitles (PGS, VobSub), legacy encodings, TTML, MicroDVD | Not supported by the current setup; stated in settings |
| Subtitle and audio delay (±0.1 s / ±0.5 s, remembered per video) | Implemented (tests) |
| Subtitle appearance (size, colour, background, outline, position, presets) | Implemented |
| Speed 0.25× to 8× with pitch kept, optional Remember speed & hold-to-speed-up | Implemented |
| Chapters from the container | Implemented (tests) |
| Bookmarks with name and note | Implemented (store tests) |
| A–B repeat using the engine's native loop | Implemented (tests) |
| Frame stepping (engine `frame-step` / `frame-back-step`) | Implemented (tests) |
| Save current frame / Screenshot | Android (`Pictures/PORTA` via MediaStore) and Desktop (system save dialog) |
| Sleep timer (minutes, custom, end of video) | Implemented; video only |
| Picture adjustments (brightness, contrast, saturation, gamma, hue), deinterlace, rotation | Implemented for the default renderer; not applied in the diagnostic MediaCodec output |
| Decoder choice (Automatic, Prefer hardware, Software) with one software fallback | Implemented (tests) |
| Diagnostics from engine properties (decoder in use, codecs, frame rates, dropped frames, A/V sync); privacy-conscious copy | Implemented |
| Android picture-in-picture (button and optional automatic) | Implemented, not verified on device |
| In-app floating player | Implemented (widget test) |
| Audio-only video playback with the screen off; video in the media notification | Implemented: shared `PortaMediaSession` + `Continue video audio in background` toggle in Video settings (default Off) |
| Audio effects or equalizer for video, output-device information | Not implemented |
| Rename, copy, move, delete, share of video files | Implemented with the shared file actions ([ADR-010](ARCHITECTURE.md#adr-010--shared-features-look-and-work-the-same-everywhere)) |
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

- Everything works offline, and nothing is fetched by itself. Film and series details come from TMDB only when the viewer switches that on and asks for one title (ADR-013); the file name is only the suggestion in the box they can edit. Subtitle download is planned as an opt-in Online feature ([Architecture](ARCHITECTURE.md#online-access)).
- History, positions, bookmarks, playlists and preferences stay in app-private storage.
- Thumbnails live in the app cache, are capped at 150 MB, and can be cleared.
- Subtitle files are validated: UTF-8 only, at most 1 MiB, with cue structure checked. Playlists are capped at 4 MiB, and remote playlist entries are skipped.
- Folder listings never follow symbolic links, and Android access goes through `SharedStorage`'s existing checks.
- The diagnostics summary contains no filenames or paths.
- Original videos are never modified.

## Roadmap

Approved by the owner on 2026-12-26. Each stage is built, tested, documented and committed on its own, with approval before the next. Videos opens as it does now, each new section is one more tab, and the landscape player layout stays.

### Stage 1: Movies and Series (first to be built)

**Built so far:** the rules, both tabs and the corrections ([Movies and Series](#movies-and-series)). The film page and your own details are built too. So is the end-of-video countdown. Checked on a phone in portrait; landscape not seen.
Views over `VideoLibrary` with no index of their own (ADR-007), as pure rules like `domain/clips.dart`. Order: the person's correction, music video, series, movie.
- **Series:** `S01E02` or `1x02` in the name, or a `Season N` folder. Show name from the text before the marker, else the folder above. Show, season, episode; next unwatched on top.
- **Movies:** 40+ minutes, outside `isCameraFolder`. Unknown length is not a movie.
- **Screens:** poster wall with Continue; series grid and show page. Reuse `CoverGrid`, `CoverCard`, `VideoThumbnail`, `VideoListView`. Posters are a film frame over a blurred fill.
- **Film page:** tapping a movie opens poster, length, resolution, Play or Resume, subtitles, Watch later.
- **Own details (films and series):** title and year (the file is not renamed), stars and a note, genre tags usable in filters and smart lists; read a `poster.jpg` or `.nfo` beside the file (untrusted input: size limits, no links followed).
- **End of video:** countdown to the next one, cancellable.
- **Corrections:** "Not a movie", "Show in Movies", "Not part of a series", kept in `VideoRecord` beside `clip`.
- Check the header with more tabs, narrow and landscape.

### Stage 2: Clips and Music videos
- **Clips:** swipe sideways by default, up as a setting; auto-advance option; view by source folder; remembered mute and a speed choice.
- **Music videos:** Audio's rule (a video in a folder that holds songs), written once for both; desktop uses Audio's music folders. Grid, Play all, Shuffle, corrections.

### Stage 3: player
- Cleaner screen: fewer buttons at first, the rest under More (portrait; landscape unchanged).
- Gesture settings: sensitivity, which side does volume or brightness, double-tap actions.
- Pop-up setting for leaving PORTA: pop-up, audio only or pause. No "display over other apps" permission. In-app mini player can be dragged and resized.
- Skip intro, optional in settings. Proposed, to confirm when built: mark start and end once per season, and use a chapter named Intro.

### Stage 4: subtitles
- Font and boldness; drag and pinch to move and resize; saved own styles with background opacity.
- Two subtitles at once, after an engine test.
- UTF-16 and Latin-1 files (reuse the Documents decoding); ASS/SSA as plain text if a real test is clean.

### Stage 5: finding and organising
- **Explore:** folder covers in a grid, pinned folders, folder actions (play all, hide from Videos, rename or move; never overwrite, and playlists and positions follow).
- **Lists:** playlist covers, smart lists from rules, own collections with a page, one-tap Watch later.
- **Posters:** choose a frame or your own picture, stored by PORTA.
- **Search:** inside subtitle files with a jump to the line; ranking and highlighting like Audio; more filters, remembered.

### Stage 6: tools
- **Trim:** fast cut without re-encoding (Android's own tools), always a new file; say when a format cannot be cut.
- **Cleanup:** space used, likely duplicates, watched and old, broken files; deleting only through the bin.
- **Stats:** local recap like Audio's (week, month, year, most watched, series progress).
- **Kids view:** only chosen folders and videos (new files in a chosen folder appear), leaving needs the Haven PIN, no delete or share.

### Stage 7: desktop and playback depth
- Right-click menus, a sidebar in Videos, drag and drop (new package: vetted and approved first).
- Video equalizer from Audio's filter chain (moved to shared). HDR: test real files before offering settings.
- Phone matrix: HEVC, AV1, VP9, 10-bit, AC-3, DTS, picture-in-picture, notification, lock screen, Bluetooth.

### Stage 8: optional film details from the internet (needs its own approval)
The owner wants this as an opt-in feature, off by default, behind `NetworkGateway`. Before building: choose the service and hosts, check its terms and whether it needs a key, and settle what is sent. PORTA never sends a file name or path, so the person types or confirms the title and year that are searched. Results are saved locally and work offline; fake-transport tests, a settings switch, Product and changelog lines.

### Not planned
Online subtitle download (its own later decision). Bitmap subtitles need another renderer.

## Screen matrix

All Video surfaces use PORTA's BRISK light and dark theme tokens ([Phase 1 baseline](MILESTONES.md#phase-1-baseline)); the playback stage stays black. Screen-reader, large-text, and wider hardware codec checks are tracked in [Release readiness](PRODUCT.md#release-readiness).

**Status key:**

- **Implemented, tested:** connected to real behavior and covered by a named test.
- **Implemented:** connected to real behavior, no dedicated test.
- **Partial:** some behavior is missing, and the row says what.
- **Not implemented:** no screen or control exists.
- **Blocked:** waits on an agreed shared change.

Test files: `video_test.dart` (domain, store, controller, coordination) and `video_workspace_test.dart` (widgets).

| ID | Surface | Status | What it does | Empty, loading and error states | Tests |
| --- | --- | --- | --- | --- | --- |
| VID-01 | Player workspace | Implemented, tested | Header with Back, Videos, Search and More. Tabs: Videos, Clips, Playlists, Collections, Folders. Continue watching strip (hidden when empty), collection shortcuts, Play all, Shuffle, Sort, Filter, list/grid, Select. The bottom switch hides on scroll down and returns on scroll up. | No videos, loading, access needed, add folder, reading details, 20,000 limit | Session memory |
| VID-02 | Explore workspace | Implemented, tested | All video files, one row per storage volume that has videos, and Saved in PORTA. | No folders / loading | Session memory |
| VID-03 | Storage locations | Implemented | Only volumes that contain indexed videos, with SD card icons. | Missing volume returns to Explore | Folder tree |
| VID-04 | Folder contents | Implemented | Breadcrumbs, volume subtitle, counts, subfolders first (list or grid), files with original names, size, format and date. Search covers this folder and its subfolders, and can widen to all videos. | No videos directly here; no matches | — |
| VID-05 | Continue watching | Implemented, tested | The shared Continue card (title, time, progress bar; no thumbnail): tap to resume, ✕ to remove, hold for Start over, Mark as watched, Locate and File information. Can be turned off (Video or Continue settings). Lists keep Remove from Continue watching in their menu. | Positions off / nothing in progress | Resume tests |
| VID-06 | Recently added | Implemented | Ordered by first discovery, which refreshes never reset. | No videos | Store tests |
| VID-07 | Recently watched | Implemented, tested | Newest first. Remove an entry, or clear with confirmation. | History off / nothing watched | View rule |
| VID-08 | Most watched | Implemented, tested | Top 100 by views, labelled "1 view" or "N views". | Appears after watching | View rule |
| VID-09 | Favorites | Implemented | PORTA's shared Favorites filtered to video. | None yet | — |
| VID-10 | Playlists | Implemented | New playlist, Import M3U (desktop), list with counts. | None yet | Store tests |
| VID-11 | Playlist details | Implemented | Play, Shuffle, Add to queue, search within, unavailable entries kept with Retry and Remove. | Empty; unavailable entry | — |
| VID-12 | Playlist editing | Partial | Rename, description, drag to reorder, remove, delete (videos stay), export M3U8 (desktop). Custom artwork is not implemented. | Failed saves reported | Store tests |
| VID-13 | Search | Implemented | Debounced whole-library search across title, filename, extension and folder, plus playlist names. Uses the shared list for sorting, filters and selection. Session search history. | No matches; incomplete-index note | — |
| VID-14 | Portrait player | Implemented | 16:9 picture with overlay controls. Below it: title, facts, Favorite, Playlist, Bookmarks, Information, More, and the queue. Wide windows place details beside the picture. | Opening spinner; error message over the picture | Floating player test |
| VID-15 | Fullscreen player | Implemented | Immersive on Android, native window fullscreen on desktop, rotation lock. Exiting restores system bars and orientation. | — | — |
| VID-16 | Controls | Implemented | Top: Back, title, picture-in-picture, More. Centre: previous, back, play/pause, forward, next. Bottom: timeline, lock, subtitles, audio, speed, picture size, fullscreen. They auto-hide while playing. | — | — |
| VID-17 | Screen lock | Implemented, tested | Hides controls and gestures. Tap shows Unlock. Back shows Unlock. | — | Lock test |
| VID-18 | System picture-in-picture | Implemented | Button, plus optional automatic entry. Keeps playing in the window; closing it while in the background pauses. | "Picture-in-picture is unavailable on this device." | — |
| VID-19 | In-app floating player | Implemented, tested | Live picture, title, Play/Pause and Close above PORTA's navigation and in Video pages. Tap to expand. It never creates a second decoder. | — | Floating player test |
| VID-20 | Queue | Implemented | Position, reorder, remove, shuffle and restore, save as playlist, clear upcoming, jump, repeat and autoplay. | Unavailable entries marked | Controller tests |
| VID-21 | Subtitle selection | Implemented | Off, embedded tracks with language (or "Unknown language") and codec, loaded file name. | — | Sidecar test |
| VID-22 | External subtitles | Partial | Load SRT or WebVTT (UTF-8, ≤ 1 MiB) and match files by name. ASS, SSA, SUB/IDX, TTML, MicroDVD and legacy encodings are not supported. | Invalid file messages | Matching tests |
| VID-23 | Subtitle appearance | Partial | Size, colour, background, outline, distance from the bottom, four presets. Subtitles move above visible controls. No font or alignment choice. | Note about styled and bitmap subtitles | — |
| VID-24 | Subtitle timing | Implemented, tested | ±0.1 s and ±0.5 s, "earlier" and "later" wording, reset, remembered per video. Explains that drift can't be fixed. | — | Delay test |
| VID-25 | Audio tracks | Implemented | Tracks with language, codec and channels; mute. Preferred language. | One-track note | — |
| VID-26 | Audio timing | Implemented, tested | Same controls as subtitle timing, applied through the engine's `audio-delay`. | — | Delay test |
| VID-27 | Speed | Implemented | 0.25×–3× slider and presets, Reset to normal, pitch kept. | — | — |
| VID-28 | Picture size | Implemented | Fit, Crop to fill, Stretch, aspect overrides, Reset zoom. | — | — |
| VID-29 | Picture adjustments | Partial | Brightness, contrast, saturation, gamma, hue, deinterlace, rotation, Reset. No mirroring or sharpness. Not applied by the diagnostic MediaCodec output. | — | — |
| VID-30 | Chapters | Implemented, tested | List with times, current chapter, tap to seek, markers on the timeline. Suggests bookmarks when there are none. | No chapters | Chapter test |
| VID-31 | Bookmarks | Implemented, tested | Add at the current position with a name, rename, note, delete, seek. | None yet | Store tests |
| VID-32 | A–B repeat | Implemented, tested | Set A, set B (must come after A), clear, markers on the timeline. | "Point B must come after point A." | A–B test |
| VID-33 | Sleep timer | Implemented | 5–60 minutes, custom, end of video, off. Pauses the video only. | Invalid custom value | Sleep test |
| VID-34 | File information | Implemented | General, Video, Audio, Subtitles and Chapters groups with present values only. Copy, Add to playlist. | Explains when codecs appear | — |
| VID-35 | Diagnostics | Implemented | Engine-reported values, speed, copy summary without paths. | "Not reporting values right now." | — |
| VID-36 | Metadata and thumbnails | Partial | Display title kept in PORTA only, Refresh video details, clear and disable thumbnails. No custom thumbnail and no in-file writing. | — | — |
| VID-37 | Sort and filter | Implemented | 11 sorts plus default order, descending, persisted per list. Filters for Favorites, watched state, length, orientation and format. | No matches, with Clear filters | Sort test |
| VID-38 | Multiple selection | Implemented | Long-press, count, Select all / Select none, cancel, Back cancels. Play, shuffle, play next, queue, playlist, Favorites, mark watched or unwatched. | — | — |
| VID-39 | File actions | Implemented, tested | Resume, Start over, Play next, Add to queue, watched state, Continue watching removal, display title, then the shared file actions (ADR-010). | — | — |
| VID-40 | Watch history | Implemented | Separate switches for history and positions; clear history, views and positions. | — | Store tests |
| VID-41 | Settings | Implemented | Playing (with Gestures and controls, Subtitles and audio, Decoding), Display, Library, History with one link to the clearing page for Video, About playback. Also reachable from PORTA Settings → Videos. | Failed saves reported | `settings_pages_test.dart` |
| VID-42 | Library management | Partial | Refresh, desktop folders, Library & storage link, refresh details, thumbnails. No excluded folders. | Status banner | — |
| VID-43 | Empty and error states | Implemented | The states listed in each row. Decoder failure falls back once to software. | — | Fallback tests |
| VID-45 | Clips | Implemented, tested | A tab of short upright videos and a full-screen feed, see [Clips](#clips). | No clips, with how one is recognised | `clips_test.dart` |
| VID-44 | Tablet and desktop | Partial | Wide player layout, responsive grids, keyboard shortcuts, native fullscreen. No sidebar, drag and drop or context menus. | — | — |
