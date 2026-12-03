# Phase 2 Milestone 1 — Direct Storage Navigation & Media Upgrades

**Status:** Implemented and verified with static analysis, automated tests, Android debug APK build, launch, and interactive storage verification on Android 14 (`A202SH`, `com.brisk.porta`).  
**Scope:** Home/Browse Direct Storage UX + Settings relocation (Stage 1) and Offline-First Media & Playback Upgrades (Stage 2).

---

## 1. Stage 1 — Direct Storage Navigation & Settings Access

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

## 2. Stage 2 — Offline-First Media & Playback Upgrades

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

## 3. Verification Status & Remaining Device Checks

- **Static analysis:** Clean (`flutter analyze --no-pub`).
- **Automated unit & widget tests:** Passed offline (`NO_PROXY=127.0.0.1,localhost flutter test --no-pub`), with the opt-in native `libmpv` tests in `test/native_playback_test.dart` skipped on this host because system `libmpv` is not installed.
- **Android APK & interactive phone checks (`A202SH`, Android 14):**
  - Verified live on Home: **Internal storage**, mounted **SD storage**, and **Downloads** opened directly inside PORTA's folder browser (`com.brisk.porta`) without launching the *"On this device"* sheet or system picker; **Manage storage** opened **Library & storage** with **Manage storage access** and **Grant folder access**.
  - **Deferred interactive device checks:** Hands-on phone checks for USB OTG mount/unmount, background Video notification artwork/buttons while minimized, Android SAF M3U8 file round-trip, and listening check for ReplayGain + dual-session Crossfade remain open for user confirmation on device.

---

## 4. Follow-up — Audio Music Videos, Lyrics Collection & Queue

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
