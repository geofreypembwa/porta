# Changelog

All notable user- and contributor-facing capabilities in PORTA are summarized here.

## [Unreleased] — Audio music videos & queue UX

### PORTA Audio
- Music videos are listed and played inside Audio, with an **Include music videos in Audio** setting (on by default) and an Android rule that includes videos from folders that already contain audio.
- Music videos open with an inline 16:9 surface in Now Playing; tap the surface to play or pause. Crossfade is skipped around video tracks, and notification artwork falls back to a local Video thumbnail.
- New **With lyrics** listening collection for tracks with embedded lyrics or a sibling `.lrc`/`.LRC`.
- Redesigned Queue with a current-playback header, jump-to-current, clear, shuffle/restore, reorder, remove, and MV/LYRICS badges.
- Queue and music-video behavior covered by `test/audio_music_video_test.dart`; the existing stress flow now uses the Queue's Back to Now Playing control.

## [1.0.0-phase1] — Phase 1 Baseline

### Application Shell & BRISK Design
- Warm **BRISK** light (parchment) and dark (charcoal & ember) themes with bundled offline `Inter` and `Plus Jakarta Sans` typography, gateway branding, and one-time onboarding.
- Responsive navigation: floating `PremiumDock` (**Home**, **Browse**, **Recent**, **More**) that auto-collapses while scrolling secondary tabs and restores on Back (pushed library workspaces show no dock), plus grouped desktop `PortaSidebar` and keyboard shortcuts (`Ctrl+O`, `Ctrl+K`).
- Home dashboard with gateway hero, live **Continue where you left off** cards (reading, video, audio), real library counts, **Recently opened**, **Favorites**, **My collections**, and **Storage & locations**.
- Unified **Settings** (`Appearance`, `Library & storage`, `Supported formats`, category settings, granular `Privacy & data` clearing, and `About` with package notices).
- Application and bundle identifier standardized to `com.brisk.porta` across Android, Linux, Windows, macOS, and iOS.

### Browse, Search & File Management
- Native single/multiple file pickers, Android Storage Access Framework folder grants, desktop folder browsing, and optional Android debug shared-volume SQLite index (`DeviceIndex`).
- Global search across indexed and known files with category, format, and folder filters plus memory-only search history.
- Unified file actions sheet and batch selection: Favorites, named collections (create, rename, add/remove, delete without deleting source files), file details, Android `FileProvider` sharing, locate folder, and non-overwriting path rename/copy/move/delete with confirmation.

### Images
- **Images** workspace (`All images` / `Folders` tabs, `Favorites`, search, sorting, list/grid views) with bounded 320 px thumbnails.
- Offline `JPEG`, `PNG`, `GIF`, `WebP`, and `BMP` decoding with signature validation, 24 MiB Android staging cap, gallery previous/next navigation, zoom/pan, view-only rotation, expanded mode, and EXIF inspection.

### PORTA Audio
- **Audio** Player and Explore workspaces (`Tracks`, `Albums`, `Artists`, `Playlists`, `Genres`, `Folders`) with collapsible scroll headers, per-list saved sort, and `Compact lists` toggle.
- Pure-Dart metadata/duration/artwork/lyrics reader for `MP3`, `FLAC`, `Ogg`, `Opus`, `M4A`, `WAV`, and `AIFF`, cached locally.
- App-wide queue (`AudioController`), persistent `MiniPlayer`, full `Now Playing` screen, Android notification/lock-screen/headset controls (`PortaMediaSession`), synchronized `.lrc` lyrics with timing offset, speed (`0.5×–3×`), sleep timer, bookmarks, in-app display-tag editor, M3U/M3U8 import/export (desktop), and 10-band equalizer with presets, bass boost, balance, and mono controls.

### PORTA Video
- **Video** Player and Explore workspaces with `Continue watching`, `Recently added`, `Recently watched`, `Most watched`, `Favorites`, playlists, and volume folder browsing.
- Single `VideoPlayback` texture shared across portrait, fullscreen, Android picture-in-picture, and in-app floating mini-player; coordinated with Audio via `MediaCoordinator`.
- Gesture controls (double-tap skip, swipe seek/volume/brightness, pinch zoom), screen lock, embedded & sidecar `.srt`/`.vtt` subtitles with timing/style controls, audio track selection/sync, chapters, bookmarks, A–B repeat, frame stepping, speed (`0.25×–3×`), and playback diagnostics.

### PORTA Documents & Offline Office
- **Documents** Library and Explore workspaces (`All`, `PDF`, `Word`, `Spreadsheets`, `Presentations`, `Text & code`, `Web`, `Other`, `Folders`) with reading progress and resume prompts.
- **PDF (`pdfrx`):** Offline page rendering, zoom/pan/fit, Go to page, bookmarks, table-of-contents outline, text search, and encrypted-PDF password prompts.
- **Spreadsheets (`XLSX`/`XLSM`/`CSV`/`TSV`):** Custom sparse isolate parser and `SpreadsheetGrid` with sheet tabs, frozen headers, pinch zoom, formula inspection, Go to cell, and Find.
- **Word & Presentations (`DOCX`/`PPTX`):** Offline previews via vendored `office_viewer_engine_dart` with alignment, page/table splitting, line spacing, and slide-frame fixes, plus safe omission notices for unsupported embeddings/media.
- **HTML & Text:** Static HTML preview + source toggle (no scripts or remote fetches) and UTF-8/UTF-16/Latin-1 text/code reader with line numbers, Go to line, wrapping, and search.
