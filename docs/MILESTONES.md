# Milestones

Evidence reports for finished phases. Day-to-day status is in [Progress](PROGRESS.md).

## Phase 1 baseline

**Status:** Phase 1 complete and verified on Fedora (Linux) and Android 14 (`com.brisk.porta`).  
**Application identity:** Dart package `porta` · Platform application/bundle ID `com.brisk.porta`.

This document replaces the fragmented Milestone 00–18 logs as the single, authoritative record of Phase 1 architecture, delivered capabilities, verified evidence, and open gates heading into Phase 2.

---

### 1. Foundation & Safety Model

- **Offline-first & private:** No accounts, ads, analytics, telemetry, or unrequested network calls. Local HTML previews run statically with scripts, forms, and external fetches blocked.
- **Untrusted file boundary:** Files open read-only through `SelectedFile` (`FileAccess` in [file_access.dart](../lib/features/files/file_access.dart)). Regular-file checks reject named pipes and directories; bounded prefix/snapshot reads prevent unbounded memory allocations; originals are never modified.
- **Content-first routing:** [file_router.dart](../lib/features/files/file_router.dart) inspects magic signatures before MIME types or filename extensions, separating unsupported, empty, damaged, and unreadable files cleanly.
- **Platform boundaries:**
  - **Android (`com.brisk.porta`):** Native adapters in `android/app/src/main/kotlin/com/brisk/porta/` handle Storage Access Framework (`MainActivity.kt`), bounded streaming/staging (`DocumentReader.kt`), optional debug shared-storage browsing (`SharedStorage.kt`), SQLite metadata indexing (`DeviceIndex.kt`), `FileProvider` sharing (`${applicationId}.shares`), and video thumbnails/PiP (`VideoSupport.kt`).
  - **Desktop & Apple runners:** Retain Linux (primary secondary test target), Windows, macOS, and iOS runners (`com.brisk.porta`).

---

### 2. Delivered Phase 1 Workstreams

#### Core Shell, Navigation & BRISK Redesign
- Warm **BRISK** light (parchment) and dark (charcoal/ember) themes (`PortaPalette`, Plus Jakarta Sans + Inter, offline bundled fonts) in [porta_theme.dart](../lib/app/porta_theme.dart) and branded splash/welcome flow.
- Adaptive layout (`HomeScreen`, `HomePage`, `BrowsePage`, `RecentPage`, `MorePage`, `PortaSidebar`, `PremiumDock`):
  - **Phone:** Elevated floating `PremiumDock` (**Home**, **Browse**, **Recent**, **More**) that stays anchored on Home and auto-collapses while scrolling secondary tabs, resetting reliably on Back navigation. (Superseded: pushed library workspaces no longer show the dock; see [Architecture](ARCHITECTURE.md).)
  - **Desktop/Wide (`>= 840px`):** Grouped `PortaSidebar` (**Home**, **Browse**, **Recent**, **Search**, **Images**, **Videos**, **Audio**, **Documents**, **Favorites**, **My collections**, **Settings**).
- Shared library chrome ([brisk_library.dart](../lib/shared/brisk_library.dart)) with BRISK banner artwork (`brisk_artwork.dart`), unified Library/Explore switching, persistent sorting/views, `Ctrl+K` / `Ctrl+O` shortcuts, and shared `ScrollCollapseTracker`.
- Unified file actions ([file_actions.dart](../lib/features/files/file_actions.dart), [file_operations.dart](../lib/features/files/file_operations.dart)): Favorite, named collections (create/rename/delete without deleting source files), file details, Android `FileProvider` sharing, folder location, and non-overwriting path rename/copy/move/delete with confirmation.
- Grouped **Settings** (`lib/features/settings/`) with Appearance, Library & storage, Supported formats, category settings, independent **Privacy & data** clearing, and About/licenses.

#### Images
- [images_workspace.dart](../lib/features/images/images_workspace.dart) & [image_viewer_screen.dart](../lib/features/images/image_viewer_screen.dart):
  - JPEG, PNG, GIF, WebP, and BMP decoding with signature checks, 24 MiB Android staging cap / 16 MP guard, and bounded 320 px grid thumbnails (`image_thumbnail.dart`).
  - Gallery previous/next navigation, zoom/pan, view-only rotation, expanded mode, and EXIF metadata inspection (`exif_info.dart`).

#### PORTA Audio
- See [Audio design](AUDIO.md) and [Audio screen matrix](AUDIO.md#screen-matrix).
- App-wide queue and playback (`AudioController` + `PlaybackSession` + `MediaCoordinator`), Android foreground media service (`PortaMediaSession` on `com.brisk.porta.playback`), and persistent `MiniPlayer`.
- **Player & Explore:** Tracks, Albums, Artists, Playlists (M3U/M3U8 import/export on desktop), Genres, Folders, Favorites, Recently played, Most played (30s / half-track play counting), and Recently added.
- **Now Playing & Tools:** Pure-Dart ID3/FLAC/Vorbis/Opus/MP4/WAV/AIFF tag and duration reader (`tag_reader.dart`), synchronized LRC lyrics with timing adjustment, playback speed (`0.5×–3×`), sleep timer countdown, bookmarks, in-app display-tag editor (`track_details_editor.dart`), and 10-band equalizer + effects (`equalizer_screen.dart`).

#### PORTA Video
- See [Video design](VIDEO.md), [Video screen matrix](VIDEO.md#screen-matrix), and [Media integration contract](ARCHITECTURE.md#media-integration-contract).
- Shared `VideoPlayback` / `EngineVideoSession` texture across portrait player, fullscreen, Android picture-in-picture (`VideoSupport.kt`), and in-app floating mini-player; automatically pauses Audio when starting.
- Gesture controls (double-tap skip, seek, volume/brightness swipes, pinch-to-zoom, screen lock), embedded + auto-matched `.srt`/`.vtt` subtitles with delay/style controls, audio track selection, chapters, bookmarks, A–B loop, frame stepping, speed (`0.25×–3×`), and resume prompts.

#### PORTA Documents & Offline Office Previews
- See [Documents design](DOCUMENTS.md) and [Documents screen matrix](DOCUMENTS.md#screen-matrix).
- **Documents workspace:** Type tabs (All, PDF, Word, Spreadsheets, Presentations, Text & code, Web, Other, Folders), Explore storage trees, Continue reading, Recently opened, and Recently added.
- **Viewers:**
  - **PDF (`pdfrx`):** Offline rasterization, zoom/pan/fit, Go to page, bookmarks, outline/TOC, search, and encrypted-PDF password prompts.
  - **Spreadsheets (`XLSX`/`XLSM`/`CSV`/`TSV`):** Sparse isolate reader (`xlsx_reader.dart`, `delimited_reader.dart`) and custom `SpreadsheetGrid` with sheet tabs, frozen headers, pinch zoom, formula inspection, Go to cell, and Find.
  - **Word & Presentations (`DOCX`/`PPTX`):** Vendored `office_viewer_engine_dart` (`third_party/office_viewer_engine_dart/`) with layout/alignment/page-splitting/table/slide-frame fixes and safe omission of unsupported embeddings/media.
  - **HTML & Text:** Static HTML preview + source toggle; UTF-8/UTF-16/Latin-1 text/code reader with line numbers, Go to line, wrapping, and search.

---

### 3. Phase 1 Cleanup Summary

Before sealing the Phase 1 baseline commit, the codebase underwent a cleanup pass:
- Migrated all platform runners, Kotlin sources, and Android notification channel IDs from `com.example.porta` to `com.brisk.porta`.
- Removed unused dependencies (`cupertino_icons`), orphaned assets (`assets/branding/gateway.svg`), dead code (`arch_artwork.dart`, legacy `PlaybackControls` widget, `porta_settings.dart`, unused theme/audio helpers), and stale Milestone 13 draft screens/screenshots.
- Consolidated duplicated scroll-collapse tracking into `ScrollCollapseTracker` ([brisk_library.dart](../lib/shared/brisk_library.dart)) and dock scroll detection into `dockVisibilityForScroll` ([premium_dock.dart](../lib/features/home/premium_dock.dart)).
- Split `BrowsePage` and `RecentPage` out of `HomeScreen`, isolated per-route `_LibraryDockShell` visibility so Back navigation always restores the phone dock, and eliminated test hit-test warnings.

---

### 4. Verified Phase 1 Baseline Evidence

- **Formatting & static analysis:** `dart format --output=none --set-exit-if-changed lib test tool` passed (`164 files`, 0 differences); `flutter analyze --no-pub` passed with `No issues found!`.
- **Automated suite:** `NO_PROXY=127.0.0.1,localhost flutter test --no-pub` passed **312 offline tests** with **0 hit-test warnings** (15 opt-in native playback tests skipped).
- **Android (`com.brisk.porta`):** `flutter build apk --debug` built `app-debug.apk`; installed cleanly via `adb install -r` onto Sharp AQUOS R7 (`A202SH`, Android 14 API 34); verified cold launch, Welcome -> Home onboarding flow, Browse, Documents workspace, Back navigation, and clean `logcat` with Vulkan Impeller and zero exceptions.
- **Linux desktop build:** Blocked on this host during final check because `mpv` development headers (`mpv.pc` / `libmpv`) are not installed (`flutter build linux --debug --no-pub` CMake error).

---

### 5. Open Release & Phase 2 Gates

Detailed release checklists live in [Release readiness](PRODUCT.md#release-readiness) and Phase 2 module proposals in [Workspace roadmap](PRODUCT.md#future-modules-the-digital-workspace). Remaining open gates before public production release:
- **Android video renderer & physical media matrix:** Verify wider codecs/containers, hardware equalizer filter availability, PiP, and Bluetooth/lock-screen controls across target Android devices (and keep the emulator `PORTA_ANDROID_MEDIACODEC` workaround documented).
- **16 KiB page-size runtime verification:** Confirm production AAB/APK splits and test on a 16 KiB ARM64 device (`getconf PAGE_SIZE == 16384`).
- **Signing, permissions & notices:** Configure production release signing outside Git, keep the release manifest's permission list under test (`test/manifest_test.dart`; it includes `MANAGE_EXTERNAL_STORAGE`, see Decisions in Architecture), and bundle complete third-party notices (FFmpeg/libmpv, PDFium, bundled OFL fonts, `office_viewer_engine_dart`, `audio_service`).
- **Accessibility & performance profiling:** Run physical-device TalkBack/screen-reader, large-text, reduced-motion, and large-library startup/scroll profiles (`tool/`).

## Phase 2 storage and media

**Status:** Implemented and verified with static analysis, automated tests, Android debug APK build, launch, and interactive storage verification on Android 14 (`A202SH`, `com.brisk.porta`).  
**Scope:** Home/Browse Direct Storage UX + Settings relocation (Stage 1) and Offline-First Media & Playback Upgrades (Stage 2).

---

### 1. Stage 1 — Direct Storage Navigation & Settings Access

- **Dynamic volume discovery (`SharedStorage.kt`, `DeviceIndex.kt`, `MainActivity.kt`, `DeviceLibrary`):**
  - Mounted volumes now carry `primary`, `removable`, `readOnly`, `rootUri`, and `downloadsUri` metadata even before `DeviceIndex` finishes scanning, and `DeviceLibrary` listens to `storageVolumeChanges` to react when removable cards or USB drives connect or disconnect.
  - `DeviceVolume.kind` classifies mounted volumes into `internal`, conditional `sdCard`, and conditional `connected` (USB OTG / additional external storage).
- **Direct Home & Browse navigation (`home_page.dart`, `home_screen.dart`, `folder_browser.dart`):**
  - Home **Storage** and Browse **Locations** render **Internal storage**, **SD storage** (when available), **Downloads**, and any additional **connected storage** (when available).
  - Tapping any volume or **Downloads** opens directly inside PORTA's `BrowserFolderPage` (with **Downloads** rooted at `[Downloads]` so Back returns directly to Home), skipping the removed *"On this device"* (`AndroidStorageLocations`) page and never invoking the system file picker for Downloads.
  - When `All files access` is off (`DeviceAccess.limited`), PORTA checks persisted SAF `listRoots` for a matching tree grant first and otherwise displays an in-place prompt with direct actions for **Manage storage access** and **Grant folder access**.
- **Settings relocation (`device_library_screen.dart`):**
  - **Settings → Library & storage** (`DeviceLibrarySettings`) now houses both **Manage storage access** (`All files access`) and **Grant folder access** plus the list of granted SAF folders (openable or revocable directly from Settings).

---

### 2. Stage 2 — Offline-First Media & Playback Upgrades

- **Shared Android media notification & background video (`lib/features/media/android_media_session.dart`, `MediaCoordinator`, `VideoStore`, `VideoPlayback`, `VideoSettingsScreen`):**
  - Generalized `PortaMediaSession` (`AudioService`) under `lib/features/media/` to serve both `AudioController` and `VideoPlayback` cleanly through `MediaCoordinator.activeKind`, fixing field-level `MediaItem` diffing so async video thumbnail artwork (`artUri`) and durations publish reliably.
  - Added `VideoSettings.backgroundPlay` (default `false`), exposed in **Video settings** (`Continue video audio in background`), allowing users to keep video audio running in the background with notification and lock-screen controls when desired.
- **Cross-platform M3U/M3U8 import & export (`MainActivity.kt`, `system_file_picker.dart`, `m3u.dart`, `collection_screens.dart`, `video_collections.dart`):**
  - Enabled playlist M3U/M3U8 import and export on Android (via SAF `pickFile` + `ACTION_CREATE_DOCUMENT` `createTextFile`) alongside Desktop (`file_selector`), preserving strict offline-only guarantees (4 MiB UTF-8 read limit, remote URLs skipped, unresolved relative entries counted and skipped when no filesystem path exists on SAF imports).
- **Offline desktop video thumbnails (`desktop_thumbnails.dart`, `VideoPlatform`):**
  - Implemented `VideoPlatform.thumbnail` and `clearThumbnails` for Linux/macOS/Windows via an offline serialized `libmpv` image capture queue (`DesktopThumbnails`), with atomic `.tmp` writes, deterministic keys, and 150 MB LRU trimming matching `VideoSupport.kt`.
- **Audio ReplayGain & dual-session crossfade (`audio_track.dart`, `tag_reader.dart`, `audio_store.dart`, `playback_session.dart`, `audio_controller.dart`, `audio_settings_screen.dart`):**
  - Parsed `REPLAYGAIN_TRACK_GAIN`, `REPLAYGAIN_ALBUM_GAIN`, and Opus `R128_*` tags across Vorbis/FLAC/Opus, ID3v2 `TXXX`, and MP4 `----` atoms.
  - Added persisted **ReplayGain** (`Off`, `Track`, `Album`, `-6..+6 dB` preamp) applied pre-load via `libmpv` options and live property updates, plus **Crossfade tracks** (`Off`, `2..12 s`) with equal-power dual-session overlap and ref-counted Android `AudioSession` focus handoff.

---

### 3. Verification Status & Remaining Device Checks

- **Static analysis:** Clean (`flutter analyze --no-pub`).
- **Automated unit & widget tests:** Passed offline (`NO_PROXY=127.0.0.1,localhost flutter test --no-pub`), with the opt-in native `libmpv` tests in `test/native_playback_test.dart` skipped on this host because system `libmpv` is not installed.
- **Android APK & interactive phone checks (`A202SH`, Android 14):**
  - Verified live on Home: **Internal storage**, mounted **SD storage**, and **Downloads** opened directly inside PORTA's folder browser (`com.brisk.porta`) without launching the *"On this device"* sheet or system picker; **Manage storage** opened **Library & storage** with **Manage storage access** and **Grant folder access**.
  - **Deferred interactive device checks:** Hands-on phone checks for USB OTG mount/unmount, background Video notification artwork/buttons while minimized, Android SAF M3U8 file round-trip, and listening check for ReplayGain + dual-session Crossfade remain open for user confirmation on device.

---

### 4. Follow-up — Audio Music Videos, Lyrics Collection & Queue

**Status:** Implemented with clean static analysis and automated tests; Android build/device check pending.

- **Music videos in Audio (`audio_track.dart`, `audio_store.dart`, `audio_library.dart`, `audio_settings_screen.dart`):**
  - Standalone videos in music folders are included by default; **Include music videos in Audio** persists as `musicVideos`. Android infers music videos as videos whose parent folder already contains audio. Untagged MVs stay out of album/artist/genre groups.
- **Inline playback (`music_video_session.dart`, `video_surface.dart`, `audio_services.dart`, `now_playing_screen.dart`):**
  - `MusicVideoSession` wraps `PlaybackSession(video: true)` and exposes a `VideoController` through `VideoSurfaceSource`. Now Playing draws a 16:9 surface with tap-to-play/pause, and Audio keeps its own queue/history. Crossfade is skipped when either track is a video.
  - Notification artwork uses embedded artwork first, then a local Video thumbnail.
- **With lyrics (`audio_library.dart`, `collection_screens.dart`):**
  - Lazy detection of embedded lyrics and sibling `.lrc`/`.LRC`, cached for the session, with a refresh action in the collection.
- **Queue redesign (`queue_screen.dart`):**
  - Current-playback header, jump-to-current, clear, shuffle/restore, save/clear-upcoming menus, reorder, remove, dimmed played rows, and MV/LYRICS badges.
- **Verification:**
  - `flutter analyze --no-pub`: clean.
  - `flutter test --no-pub`: all tests pass, including new `test/audio_music_video_test.dart`.
  - Remaining: debug APK build/launch and interactive phone check for inline MV playback, background audio, thumbnail artwork, and the Queue.

## Phase 2 audio playback reliability

**Status:** In progress. Code audit complete; device matrix below is run on `A202SH` (Android 14, `com.brisk.porta`) and each row is filled in only after it is observed.
**Scope:** Prove that music keeps playing, stops and resumes correctly under the conditions a phone actually meets, and replace silent failures with clear messages. No new features.
**Out of scope:** Writing tags into files (owner decision: PORTA-only edits), new library features (Stage 2), large-screen layout (Stage 3).

### 1. Code audit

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

### 2. Device matrix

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

### 3. Exit criteria

- Every row has an observed result, or is listed as deferred to the owner with the reason.
- Each confirmed gap has a regression test where the behaviour can be reached without a device, and a recorded measurement where it cannot.
- `flutter analyze` and `flutter test` are clean after the last edit, and the debug APK is re-run on the phone.
- [Release readiness](PRODUCT.md#release-readiness) and [Progress](PROGRESS.md) are updated with what was observed.
