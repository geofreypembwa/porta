# Phase 1 Baseline — Universal File Viewer & BRISK Workspace

**Status:** Phase 1 complete and verified on Fedora (Linux) and Android 14 (`com.brisk.porta`).  
**Application identity:** Dart package `porta` · Platform application/bundle ID `com.brisk.porta`.

This document replaces the fragmented Milestone 00–18 logs as the single, authoritative record of Phase 1 architecture, delivered capabilities, verified evidence, and open gates heading into Phase 2.

---

## 1. Foundation & Safety Model

- **Offline-first & private:** No accounts, ads, analytics, telemetry, or unrequested network calls. Local HTML previews run statically with scripts, forms, and external fetches blocked.
- **Untrusted file boundary:** Files open read-only through `SelectedFile` (`FileAccess` in [file_access.dart](../../lib/features/files/file_access.dart)). Regular-file checks reject named pipes and directories; bounded prefix/snapshot reads prevent unbounded memory allocations; originals are never modified.
- **Content-first routing:** [file_router.dart](../../lib/features/files/file_router.dart) inspects magic signatures before MIME types or filename extensions, separating unsupported, empty, damaged, and unreadable files cleanly.
- **Platform boundaries:**
  - **Android (`com.brisk.porta`):** Native adapters in `android/app/src/main/kotlin/com/brisk/porta/` handle Storage Access Framework (`MainActivity.kt`), bounded streaming/staging (`DocumentReader.kt`), optional debug shared-storage browsing (`SharedStorage.kt`), SQLite metadata indexing (`DeviceIndex.kt`), `FileProvider` sharing (`${applicationId}.shares`), and video thumbnails/PiP (`VideoSupport.kt`).
  - **Desktop & Apple runners:** Retain Linux (primary secondary test target), Windows, macOS, and iOS runners (`com.brisk.porta`).

---

## 2. Delivered Phase 1 Workstreams

### Core Shell, Navigation & BRISK Redesign
- Warm **BRISK** light (parchment) and dark (charcoal/ember) themes (`PortaPalette`, Plus Jakarta Sans + Inter, offline bundled fonts) in [porta_theme.dart](../../lib/app/porta_theme.dart) and branded splash/welcome flow.
- Adaptive layout (`HomeScreen`, `HomePage`, `BrowsePage`, `RecentPage`, `MorePage`, `PortaSidebar`, `PremiumDock`):
  - **Phone:** Elevated floating `PremiumDock` (**Home**, **Browse**, **Recent**, **More**) that stays anchored on Home and auto-collapses while scrolling secondary tabs, resetting reliably on Back navigation. (Superseded: pushed library workspaces no longer show the dock; see [Architecture](../ARCHITECTURE.md).)
  - **Desktop/Wide (`>= 840px`):** Grouped `PortaSidebar` (**Home**, **Browse**, **Recent**, **Search**, **Images**, **Videos**, **Audio**, **Documents**, **Favorites**, **My collections**, **Settings**).
- Shared library chrome ([brisk_library.dart](../../lib/shared/brisk_library.dart)) with BRISK banner artwork (`brisk_artwork.dart`), unified Library/Explore switching, persistent sorting/views, `Ctrl+K` / `Ctrl+O` shortcuts, and shared `ScrollCollapseTracker`.
- Unified file actions ([file_actions.dart](../../lib/features/files/file_actions.dart), [file_operations.dart](../../lib/features/files/file_operations.dart)): Favorite, named collections (create/rename/delete without deleting source files), file details, Android `FileProvider` sharing, folder location, and non-overwriting path rename/copy/move/delete with confirmation.
- Grouped **Settings** (`lib/features/settings/`) with Appearance, Library & storage, Supported formats, category settings, independent **Privacy & data** clearing, and About/licenses.

### Images
- [images_workspace.dart](../../lib/features/images/images_workspace.dart) & [image_viewer_screen.dart](../../lib/features/images/image_viewer_screen.dart):
  - JPEG, PNG, GIF, WebP, and BMP decoding with signature checks, 24 MiB Android staging cap / 16 MP guard, and bounded 320 px grid thumbnails (`image_thumbnail.dart`).
  - Gallery previous/next navigation, zoom/pan, view-only rotation, expanded mode, and EXIF metadata inspection (`exif_info.dart`).

### PORTA Audio
- See [Audio design](../design/AUDIO-DESIGN.md) and [Audio screen matrix](../design/AUDIO-DESIGN.md#screen-matrix).
- App-wide queue and playback (`AudioController` + `PlaybackSession` + `MediaCoordinator`), Android foreground media service (`PortaMediaSession` on `com.brisk.porta.playback`), and persistent `MiniPlayer`.
- **Player & Explore:** Tracks, Albums, Artists, Playlists (M3U/M3U8 import/export on desktop), Genres, Folders, Favorites, Recently played, Most played (30s / half-track play counting), and Recently added.
- **Now Playing & Tools:** Pure-Dart ID3/FLAC/Vorbis/Opus/MP4/WAV/AIFF tag and duration reader (`tag_reader.dart`), synchronized LRC lyrics with timing adjustment, playback speed (`0.5×–3×`), sleep timer countdown, bookmarks, in-app display-tag editor (`track_details_editor.dart`), and 10-band equalizer + effects (`equalizer_screen.dart`).

### PORTA Video
- See [Video design](../design/VIDEO-DESIGN.md), [Video screen matrix](../design/VIDEO-DESIGN.md#screen-matrix), and [Media integration contract](../design/MEDIA-INTEGRATION-CONTRACT.md).
- Shared `VideoPlayback` / `EngineVideoSession` texture across portrait player, fullscreen, Android picture-in-picture (`VideoSupport.kt`), and in-app floating mini-player; automatically pauses Audio when starting.
- Gesture controls (double-tap skip, seek, volume/brightness swipes, pinch-to-zoom, screen lock), embedded + auto-matched `.srt`/`.vtt` subtitles with delay/style controls, audio track selection, chapters, bookmarks, A–B loop, frame stepping, speed (`0.25×–3×`), and resume prompts.

### PORTA Documents & Offline Office Previews
- See [Documents design](../design/DOCUMENTS-DESIGN.md) and [Documents screen matrix](../design/DOCUMENTS-DESIGN.md#screen-matrix).
- **Documents workspace:** Type tabs (All, PDF, Word, Spreadsheets, Presentations, Text & code, Web, Other, Folders), Explore storage trees, Continue reading, Recently opened, and Recently added.
- **Viewers:**
  - **PDF (`pdfrx`):** Offline rasterization, zoom/pan/fit, Go to page, bookmarks, outline/TOC, search, and encrypted-PDF password prompts.
  - **Spreadsheets (`XLSX`/`XLSM`/`CSV`/`TSV`):** Sparse isolate reader (`xlsx_reader.dart`, `delimited_reader.dart`) and custom `SpreadsheetGrid` with sheet tabs, frozen headers, pinch zoom, formula inspection, Go to cell, and Find.
  - **Word & Presentations (`DOCX`/`PPTX`):** Vendored `office_viewer_engine_dart` (`third_party/office_viewer_engine_dart/`) with layout/alignment/page-splitting/table/slide-frame fixes and safe omission of unsupported embeddings/media.
  - **HTML & Text:** Static HTML preview + source toggle; UTF-8/UTF-16/Latin-1 text/code reader with line numbers, Go to line, wrapping, and search.

---

## 3. Phase 1 Cleanup Summary

Before sealing the Phase 1 baseline commit, the codebase underwent a cleanup pass:
- Migrated all platform runners, Kotlin sources, and Android notification channel IDs from `com.example.porta` to `com.brisk.porta`.
- Removed unused dependencies (`cupertino_icons`), orphaned assets (`assets/branding/gateway.svg`), dead code (`arch_artwork.dart`, legacy `PlaybackControls` widget, `porta_settings.dart`, unused theme/audio helpers), and stale Milestone 13 draft screens/screenshots.
- Consolidated duplicated scroll-collapse tracking into `ScrollCollapseTracker` ([brisk_library.dart](../../lib/shared/brisk_library.dart)) and dock scroll detection into `dockVisibilityForScroll` ([premium_dock.dart](../../lib/features/home/premium_dock.dart)).
- Split `BrowsePage` and `RecentPage` out of `HomeScreen`, isolated per-route `_LibraryDockShell` visibility so Back navigation always restores the phone dock, and eliminated test hit-test warnings.

---

## 4. Verified Phase 1 Baseline Evidence

- **Formatting & static analysis:** `dart format --output=none --set-exit-if-changed lib test tool` passed (`164 files`, 0 differences); `flutter analyze --no-pub` passed with `No issues found!`.
- **Automated suite:** `NO_PROXY=127.0.0.1,localhost flutter test --no-pub` passed **312 offline tests** with **0 hit-test warnings** (15 opt-in native playback tests skipped).
- **Android (`com.brisk.porta`):** `flutter build apk --debug` built `app-debug.apk`; installed cleanly via `adb install -r` onto Sharp AQUOS R7 (`A202SH`, Android 14 API 34); verified cold launch, Welcome -> Home onboarding flow, Browse, Documents workspace, Back navigation, and clean `logcat` with Vulkan Impeller and zero exceptions.
- **Linux desktop build:** Blocked on this host during final check because `mpv` development headers (`mpv.pc` / `libmpv`) are not installed (`flutter build linux --debug --no-pub` CMake error).

---

## 5. Open Release & Phase 2 Gates

Detailed release checklists live in [Release readiness](../design/RELEASE-READINESS.md) and Phase 2 module proposals in [Workspace roadmap](../ROADMAP.md#future-modules-the-digital-workspace). Remaining open gates before public production release:
- **Android video renderer & physical media matrix:** Verify wider codecs/containers, hardware equalizer filter availability, PiP, and Bluetooth/lock-screen controls across target Android devices (and keep the emulator `PORTA_ANDROID_MEDIACODEC` workaround documented).
- **16 KiB page-size runtime verification:** Confirm production AAB/APK splits and test on a 16 KiB ARM64 device (`getconf PAGE_SIZE == 16384`).
- **Signing, permissions & notices:** Configure production release signing outside Git, verify release manifest excludes `MANAGE_EXTERNAL_STORAGE`, and bundle complete third-party notices (FFmpeg/libmpv, PDFium, bundled OFL fonts, `office_viewer_engine_dart`, `audio_service`).
- **Accessibility & performance profiling:** Run physical-device TalkBack/screen-reader, large-text, reduced-motion, and large-library startup/scroll profiles (`tool/`).
