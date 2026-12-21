# Architecture

## Overview

PORTA is a single Flutter application organized as a feature-first modular monolith (`porta`, application/bundle ID `com.brisk.porta`). Feature modules under `lib/features/` own their domain logic, persistence, and UI, while platform integrations stay behind narrow Dart interfaces and Android Kotlin adapters. See [ADR-002](decisions/ADR-002-architecture.md).

```
lib/
  main.dart                 Bootstrap stores, audio/video services, and PortaApp
  app/                      App shell, BRISK palette & theme, one-time Welcome
  shared/                   Shared UI & helpers (PortaBrand, BriskArtwork, BriskLibrary, TextPromptDialog)
  features/
    home/                   HomeScreen, HomePage, BrowsePage, RecentPage, MorePage, PortaSidebar, PremiumDock
    files/                  SelectedFile/FileAccess, signature file_router, viewerFor, file_actions, file_operations, file_sharing
    library/                LocalLibrary (Recent/Favorites/collections/SAF grants), LibraryView, FolderBrowser, BrowsePreferences
    device_library/         Android debug DeviceIndex bridge and search screen
    search/                 Memory-only SearchHistory
    images/                 ImagesWorkspace, bounded 320 px thumbnails, ImageViewerScreen, EXIF inspector
    audio/                  AudioLibrary, AudioStore, pure-Dart TagReader, AudioController, PortaMediaSession, Equalizer, Lyrics
    video/                  VideoLibrary, VideoStore, VideoPlayback/EngineVideoSession, subtitles, PiP & floating mini-player
    documents/              DocumentLibrary, DocumentStore, ReadingTracker, sparse XLSX/CSV SpreadsheetGrid, HTML/Text viewers
    office/                 Office archive admission & OfficeScreen (backed by third_party/office_viewer_engine_dart)
    pdf/                    PdfScreen backed by pdfrx/PDFium and bounded path leases
    media/                  Shared MediaCoordinator, PlaybackSession, PlayQueue, MediaFormat/playbackTime, FolderTree, LocalSubtitles
    settings/               Grouped Settings, Privacy & data clearing, Supported formats, Library folders, About
android/app/src/main/kotlin/com/brisk/porta/
  MainActivity.kt           SAF picker/trees, FileProvider sharing, media descriptors, lifecycle hooks
  DocumentReader.kt         Bounded prefix reads & 24 MiB / PDF staging cache with orphan cleanup
  SharedStorage.kt          Optional debug mounted-volume discovery & scoped path validation
  DeviceIndex.kt            SQLite background media/document indexer & folder exclusions
  VideoSupport.kt           MediaMetadataRetriever thumbnails/details & Android Picture-in-Picture
```

## Untrusted File Access & Routing

Every open path—system picker, saved reference, folder browser, or Android *Open with*—flows through one pipeline:

`selection → SelectedFile (FileAccess) → routeFile (signature check) → viewerFor → viewer → dispose & release`

- **Regular-file & size safety:** `LocalFileAccess` checks for regular files (rejecting named pipes/directories) and guards against files growing mid-read. Android `DocumentReader` enforces a 24 MiB cap on ordinary staged snapshots (with separate bounded handling for PDFs) and cleans up abandoned temp files on process startup.
- **Content-first routing:** `routeFile` reads bounded prefixes (16 bytes for images, 256 bytes for media, ZIP/compound headers for Office) and ignores misleading extensions/MIME types.
- **Original preservation:** Viewers open read-only snapshots or file descriptors. In-app edits (audio display tags, image rotation, bookmarks, reading positions) live in PORTA's private JSON stores (`LocalLibrary`, `AudioStore`, `VideoStore`, `DocumentStore`, `ImageStore`), never mutating source files unless the user explicitly invokes `FileOperations` (rename/copy/move/delete with confirmation).

## Media Coordination & Shared Services

- **Single audible session:** `MediaCoordinator` in `lib/features/media/` coordinates `AudioController` and `VideoPlayback` so starting video pauses music (with optional resume after).
- **Audio:** `AudioController` owns the `PlayQueue` and at most one `PlaybackSession` via `TrackPlayer`, attaching `PortaMediaSession` (`com.brisk.porta.playback`) on Android for notification, lock-screen, and headset/Bluetooth controls, plus FFmpeg `af` filter chains for the 10-band equalizer.
- **Gapless:** while a track plays, `AudioController` opens the next track's player about eight seconds before the end (`_prepareNext`), applies the sound settings, and starts it the moment the current one ends (`_handOver`). It is dropped when the queue changes, the user skips, a sleep stop is set, or crossfade is on. Crossfade keeps its own overlapping-players path.
- **Audio focus:** `PlaybackSession` asks Android for focus when it starts playing unless `shareAudioFocus` (the "Play together with other apps" setting) says not to.
- **Sound chain:** the equalizer, volume boost and limiter are one mpv `af` filter chain built by `effectsChain` in `domain/equalizer.dart`. A boost above 100% adds gain and always a limiter.
- **Listening data:** `AudioStore` keeps settings in `porta-audio-v1.json` and the play counts and the per-month listening recap in the catalog file, which is written after a short delay. Every stored number and string is clamped when read.
- **Song files:** `TrackFiles` and `FileOperations` rename, copy, move, bin and delete files reachable by path, and `AudioStore.moveTrack` carries playlists, favorites, bookmarks and the queue to the new location.
- **Video:** `EngineVideoSession` pairs a `PlaybackSession` with `media_kit`'s texture controller so portrait, fullscreen, Android PiP, and the floating mini-player share one video surface without restarting playback.

## Window and system bars

- **Edge to edge:** `main.dart` asks for `SystemUiMode.edgeToEdge` and the app supplies the bar styling itself. Both system bars are transparent, icons follow the running theme, and the contrast scrim is off (`portaSystemBars` in `porta_theme.dart`, applied through `MaterialApp.builder` so it tracks light, dark and system). Without this the operating system keeps the app out of the insets and paints its own band underneath, which shows as a strip below the last surface on every screen.
- **Where the dock lives:** the phone `PremiumDock` belongs only to `HomeScreen`'s four primary activities (Home, Browse, Recent, More). Pushed library workspaces (Audio, Video, Documents) show no dock and leave with Back; on wide windows `_LibrarySidebarShell` keeps the desktop sidebar beside them. Without a dock, `bottomOverlayClearance` falls back to the system bottom inset and the mini-players sit directly above it.
- **What this asks of a screen:** because the window now reaches the display edges, the bottom-most surface of a screen is responsible for the area behind the gesture handle. The floating dock reserves `viewPadding.bottom` and the Now Playing section puts `SafeArea` outside its fixed height, so both absorb the inset while their own background continues underneath. Any new fixed-height bottom bar must do the same rather than relying on the window being inset for it.

## Documents & Offline Office Engine

- **PDF:** `PdfScreen` uses `pdfrx` (PDFium) over seekable file leases with outline navigation, bookmarks, search, and encrypted-PDF password prompts.
- **Spreadsheets:** `XLSX`, `XLSM`, `CSV`, and `TSV` open in `SpreadsheetScreen` backed by sparse isolate readers (`xlsx_reader.dart`, `delimited_reader.dart`) and `SpreadsheetGrid` without materializing dense empty cells.
- **Word & Presentations:** `DOCX` and `PPTX` validate OOXML archives (`office_package.dart`, safely stripping unsupported `/embeddings/` chart blobs, media, and embedded fonts with a user notice) and render via the vendored `third_party/office_viewer_engine_dart` package.
- **HTML & Text:** `StaticHtmlView` parses a restricted static HTML subset with scripts and external requests disabled; `TextDocumentView` handles UTF-8, UTF-16, and Latin-1 fallback within a 512 KiB budget.
