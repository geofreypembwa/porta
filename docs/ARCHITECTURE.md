# Architecture

## Overview

PORTA is a single Flutter application organized as a feature-first modular monolith (`porta`, application/bundle ID `com.brisk.porta`). Feature modules under `lib/features/` own their domain logic, persistence, and UI, while platform integrations stay behind narrow Dart interfaces and Android Kotlin adapters. See [ADR-002](#decisions).

```
lib/
  main.dart                 Bootstrap stores, audio/video services, and PortaApp
  app/                      App shell, BRISK palette & theme, one-time Welcome
  shared/                   Shared UI & helpers (PortaBrand, BriskArtwork, BriskLibrary, TextPromptDialog)
  features/
    home/                   HomeScreen, HomePage, BrowsePage, RecentPage, MorePage, PortaSidebar, PremiumDock
    files/                  SelectedFile/FileAccess, signature file_router, viewerFor, file_actions, file_operations, file_sharing
    bin/                    Bin (one bin for every file), BinFiles, delete question with Undo, BinScreen
    haven/                  Haven (locked private files): HavenLock, HavenFiles, HavenList, moveToHaven
    library/                LocalLibrary (Recent/Favorites/collections/SAF grants), LibraryView, FolderBrowser, BrowsePreferences
    device_library/         Android debug DeviceIndex bridge and search screen
    search/                 Memory-only SearchHistory
    gallery/                GalleryScreen, GalleryTimeline, ClipPage: Images' and Videos' files by day (no index of its own)
    images/                 ImagesWorkspace, bounded 320 px thumbnails, ImageViewerScreen, EXIF inspector
    audio/                  AudioLibrary, AudioStore, pure-Dart TagReader, AudioController, PortaMediaSession, Equalizer, Lyrics
    video/                  VideoLibrary, VideoStore, VideoPlayback/EngineVideoSession, subtitles, PiP & floating mini-player
    documents/              DocumentLibrary, DocumentStore, ReadingTracker, sparse XLSX/CSV SpreadsheetGrid, HTML/Text viewers
    office/                 Office archive admission & OfficeScreen (backed by third_party/office_viewer_engine_dart)
    pdf/                    PdfScreen backed by pdfrx/PDFium and bounded path leases
    media/                  Shared MediaCoordinator, PlaybackSession, PlayQueue, MediaFormat/playbackTime, FolderTree, LocalSubtitles
    settings/               Grouped Settings, History & data clearing, Supported formats, Library folders, About
android/app/src/main/kotlin/com/brisk/porta/
  MainActivity.kt           SAF picker/trees, FileProvider sharing, media descriptors, lifecycle hooks
  DocumentReader.kt         Bounded prefix reads & 24 MiB / PDF staging cache with orphan cleanup
  SharedStorage.kt          Mounted-volume discovery & scoped path validation, active once All files access is on
  DeviceIndex.kt            SQLite background media/document indexer & folder exclusions
  HavenKeys.kt              Haven's keys in the Android Keystore, fingerprint and screen-lock prompts, screenshot blocking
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
- **Audio focus:** `PlaybackSession` asks Android for focus when it starts playing unless `shareAudioFocus` (the "Play together with other apps" setting) says not to. `Interruptions` (`lib/features/media/interruptions.dart`) decides what follows a loss: a short one ends when Android says so; a permanent one releases the focus held and, for music, listens through `porta/sound` (`SoundState.kt`: anything sounding, a call, a recording, headphones; never which app) until it is quiet, then asks for focus again.
- **Sound chain:** the equalizer, volume boost and limiter are one mpv `af` filter chain built by `effectsChain` in `domain/equalizer.dart`. A boost above 100% adds gain and always a limiter.
- **Listening data:** `AudioStore` keeps settings in `porta-audio-v1.json` and the play counts and the per-month listening recap in the catalog file, which is written after a short delay. Every stored number and string is clamped when read.
- **Song files:** `TrackFiles` and `FileOperations` rename, copy and move files reachable by path, the shared `Bin` (`lib/features/bin/`) deletes and restores them, and `AudioStore.moveTrack` carries playlists, favorites, bookmarks and the queue to the new location.
- **Video:** `EngineVideoSession` pairs a `PlaybackSession` with `media_kit`'s texture controller so portrait, fullscreen, Android PiP, and the floating mini-player share one video surface without restarting playback.

## Online access

PORTA is offline by default. Online features live in `lib/features/online/` and are opt-in.

- **The user's choice:** `OnlineStore` holds a master switch (off until the user turns it on, asked once on the welcome screen), one switch per feature and a daily-check switch. `allows(feature)` is true only when the master and the feature are both on.
- **One gateway:** `NetworkGateway.get(feature, uri)` is the only code that reaches the network. It refuses a request when the feature is off, the address is not HTTPS, the host is not listed for that feature in `OnlineFeature`, or the port or user info is unusual. It follows at most three redirects and checks each one against the same rules, caps the size of the answer, sends only a `PORTA/<version>` user agent (no cookies, no device identifiers) and writes one line per request to the network activity list: which feature, which host, what kind of data. The transport (`HttpTransport`) is replaceable, so tests never touch the network.
- **Reserved features:** `OnlineFeature` already names covers (MusicBrainz and the Cover Art Archive) and subtitles, with their hosts decided or empty, but only the update check and lyrics are built.
- **Lyrics download:** `LyricsFinder` asks LRCLIB (`lrclib.net`). It cleans upload notes from the title and artist, asks for the exact song (`/api/get`), and searches (`/api/search`) when that has no timed lyrics it is sure of; timed beats plain, instrumentals are skipped and text over 512 KiB is dropped. A match is *certain* only when the length agrees within 3 seconds and, for a search result, title and artist match apart from capitals and punctuation. `LyricsSearchScreen` lists results for a title and artist the listener can edit (filled from the tags; a field the tags lack is filled from the file name, and then nothing is sent until the listener searches: the owner's decision of 2027-01-01, `songNameFromFile`) and saves only the one picked. `BatchLyricsScreen` (album and playlist menus) lists the songs first, asks one at a time, can be stopped, skips songs with lyrics or without a title and artist, saves certain matches only and never drops older added lyrics to make room. The first use asks to switch the feature on (turning on the master switch but leaving update checks off). Results are saved with `AudioStore.setAddedLyrics` under the source name LRCLIB.
- **Update check and install:** `UpdateChecker` reads the latest release of the public repository from the GitHub API, compares it with the running version and remembers the result. With the switch on it runs at most once a day when PORTA opens. On Android, `AppUpdater` (`lib/features/updates/`) can then download the APK for this phone or a small patch from the installed version, verify it against the release's SHA-256, and pass it to Android's installer through `UpdateInstaller`. It downloads when the person taps **Download update**, or by itself after the daily check when the connection is not metered (`ConnectivityManager.isActiveNetworkMetered`; unknown counts as metered, and a dropped download is not retried once the connection is metered). Android asks before installing. Settings → About → **App updates** shows the same controls as the Online features page. Elsewhere, or when the release has no matching APK, the update check shows a link that must be a page of this repository on github.com.
- **Boundary:** `test/online_boundary_test.dart` fails when any file outside `lib/features/online/` uses `HttpClient`, `package:http`, `Image.network` or similar, and when the main manifest asks for `INTERNET` more than once or allows cleartext traffic.
- **Android:** `INTERNET` is in the main manifest for this feature only, and `usesCleartextTraffic` is false. Previewing a file, including static HTML, never uses the network.

## Window and system bars

- **Edge to edge:** `main.dart` asks for `SystemUiMode.edgeToEdge` and the app supplies the bar styling itself. Both system bars are transparent, icons follow the running theme, and the contrast scrim is off (`portaSystemBars` in `porta_theme.dart`, applied through `MaterialApp.builder` so it tracks light, dark and system). Without this the operating system keeps the app out of the insets and paints its own band underneath, which shows as a strip below the last surface on every screen.
- **Where the dock lives:** the phone `PremiumDock` belongs only to `HomeScreen`'s four primary activities (Home, Browse, Recent, More). Pushed library workspaces (Audio, Video, Documents) show no dock and leave with Back; on wide windows `_LibrarySidebarShell` keeps the desktop sidebar beside them. Without a dock, `bottomOverlayClearance` falls back to the system bottom inset and the mini-players sit directly above it.
- **What this asks of a screen:** because the window now reaches the display edges, the bottom-most surface of a screen is responsible for the area behind the gesture handle. The floating dock reserves `viewPadding.bottom` and the Now Playing section puts `SafeArea` outside its fixed height, so both absorb the inset while their own background continues underneath. Any new fixed-height bottom bar must do the same rather than relying on the window being inset for it.

## Documents & Offline Office Engine

- **PDF:** `PdfScreen` uses `pdfrx` (PDFium) over seekable file leases with outline navigation, bookmarks, search, and encrypted-PDF password prompts.
- **Spreadsheets:** `XLSX`, `XLSM`, `CSV`, and `TSV` open in `SpreadsheetScreen` backed by sparse isolate readers (`xlsx_reader.dart`, `delimited_reader.dart`) and `SpreadsheetGrid` without materializing dense empty cells.
- **Word & Presentations:** `DOCX` and `PPTX` validate OOXML archives (`office_package.dart`, safely stripping unsupported `/embeddings/` chart blobs, media, and embedded fonts with a user notice) and render via the vendored `third_party/office_viewer_engine_dart` package.
- **HTML & Text:** `StaticHtmlView` parses a restricted static HTML subset with scripts and external requests disabled; `TextDocumentView` handles UTF-8, UTF-16, and Latin-1 fallback within a 512 KiB budget.

## Media integration contract

Audio and Video are separate features with their own controllers, queues, histories and screens. They share a small set of media infrastructure under `lib/features/media/`. This document records what is shared, who owns what, and how one affects the other. Change it before changing any shared file.

### Shared components

| Component | File | Owner | Used by |
| --- | --- | --- | --- |
| Playback engine wrapper | `media/playback_session.dart` | Shared | Audio (`AudioController`, `MusicVideoSession`), Video (`EngineVideoSession`) |
| Inline video surface contract | `media/video_surface.dart` (`VideoSurfaceSource`) | Shared | Audio Now Playing (`MusicVideoSession`), any future video-backed player |
| Queue logic | `media/play_queue.dart` (`PlayQueue<T>`) | Shared | `PlayQueue<AudioTrack>`, `PlayQueue<VideoItem>` |
| Playback arbitration | `media/media_coordinator.dart` | Shared | Both controllers |
| Folder trees | `media/folder_tree.dart` | Shared | Video Explore (Audio keeps its earlier copy in `audio/domain/audio_groups.dart`) |
| Atomic JSON storage | `audio/data/json_file.dart` | Audio, reused | Video store |
| Tag and duration reader | `audio/domain/tag_reader.dart` | Audio, reused | Video reads MP4/MOV duration on desktop |
| Offline video thumbnails | `video/data/video_platform.dart` | Video, reused | Audio falls back to a cached thumbnail for music videos without embedded artwork |
| M3U parsing | `audio/domain/m3u.dart` | Audio, reused | Video playlist import |
| Device index | `device_library/` + `DeviceIndex.kt` | PORTA | Both libraries page it by kind; neither scans on its own |
| Favorites and collections | `library/local_library.dart` | PORTA | Both, filtered by file category |
| Android media session | `audio/playback/android_media_session.dart` | Audio | Audio only (see below) |

### Arbitration rules

`MediaCoordinator` decides which session may be audible. Each controller registers `isPlaying`, `pause` and `resume`, and calls `claim` before it makes sound.

1. **Audio to Video.** Starting a video with sound pauses Audio and records that Video paused it. The Audio queue, position and history are untouched.
2. **Video ends or closes.** Audio resumes only when the viewer turned on *Resume music after a video* (off by default) and Audio was paused by that video. PORTA never starts loud playback unexpectedly.
3. **Video to Audio.** Starting Audio pauses Video. Video saves its position, so Continue watching is correct.
4. **Resuming by hand** clears the "paused by" record, so a later video close never resumes something the viewer already controlled.
5. **Muted video.** Muting a video does not release its claim. Music stays paused while a video is the active session. Letting music continue under a muted video is not implemented.
6. **Images, PDFs and documents** never claim and never pause anything.
7. **Sleep timers** belong to one controller. A Video sleep timer never pauses Audio, and the reverse.

#### Music videos opened from Audio

A standalone video file listed in Audio is Audio-owned. It plays through `AudioController` and `MusicVideoSession`, appears in the Audio queue, and uses Audio's history and media session. `MusicVideoSession` is a `PlaybackSession(video: true)` that also implements `VideoSurfaceSource`, so Now Playing can draw the inline 16:9 surface without involving Video's controller.

Opening the same file from Video remains Video-owned: it uses Video's controller, queue, history and full-screen player. Neither path copies the other's queue. Crossfade is skipped when either side of a transition is a video.

### Android media controls

The notification, lock screen, headset and Bluetooth controls are published by `PortaMediaSession` ([android_media_session.dart](../lib/features/media/android_media_session.dart)) and follow whichever controller holds the active claim in `MediaCoordinator` (`Audio` or `Video`):

- When Video takes focus, the notification updates to the active video (title, `'PORTA Video'` label, cached thumbnail artwork when available, duration and transport actions: play, pause, next, previous, seek, skip back, stop).
- Stopping Video or letting Audio reclaim focus returns controls cleanly to the Audio queue if still active.
- For a music video opened from Audio, the session belongs to Audio and falls back from embedded artwork to the Video thumbnail cache through `AudioServices.artworkFor`, staying completely offline.

Buttons, in order (Android 13 and newer draws the card itself and shows at most two besides previous, play and next):

| State | Buttons |
| --- | --- |
| Song playing, loading or moving to the next one | previous, pause, next, skip back, heart (Favorites) |
| Song paused or finished | previous, play, next, skip back, X (stop) |
| Video, Haven file, or a track that cannot be a favorite | the same, always with X |

- On Android 12 and older the plugin leaves custom buttons out of the notification, so the heart is missing there.
- With synced lyrics the current line is published as the artist, using the song's saved timing. The artist returns before the first line and in gaps. Haven files never have their lyrics read.
- **Icons are named only in Dart**, so the release build's resource shrinker cannot see their use. `res/raw/keep.xml` keeps them; `playback_notification_test.dart` fails if a named icon is missing or not kept. Without the icon the plugin throws before it starts the notification.
- When nothing is left to play, `PlaybackNotification.kt` takes the service out of the foreground. The plugin alone cannot remove the notification while PORTA is open, because its Activity stays bound to the service. The file sits in the plugin's package to reach the running service, so check it when `audio_service` is updated.
- Tapping the notification opens Now Playing (or the video player) over the current screen: `PlaybackTapOpener` (`lib/app/playback_tap.dart`) listens to `PortaMediaSession.notificationTaps` and does nothing when the player already shows. A Haven file is not brought up this way.
- Each cover gets a new file name, because the plugin caches pictures by name.
- Launcher icons come from `tool/app_icon.svg` through `tool/make_app_icons.sh`; the Android 8+ icon is a vector (`porta_launcher_*.xml`) and the Linux `.svg` in `linux/icons/` is kept by hand.

### Background behavior

- Audio continues in the background through the foreground service. A music video opened from Audio follows the same rule: its audio keeps playing while PORTA is in the background.
- Video pauses about 0.6 s after PORTA leaves the screen unless **Continue video audio in background** (`backgroundPlay`) or Android picture-in-picture is active. Closing picture-in-picture while in the background pauses when `backgroundPlay` is off.

### Data compatibility

- Audio data files (`porta-audio-v1.json`, `porta-audio-catalog-v1.json`) keep their version. `musicVideos` is a new optional Audio setting; missing data means `true`, so existing libraries include music videos after upgrading.
- Video uses its own files (`porta-video-v1.json`, `porta-video-catalog-v1.json`).
- `PlayQueue` became generic and moved from `audio/domain/` to `media/`. It is not persisted, so no data migration is needed.

## Decisions

Project decisions, oldest first. Each record says what was decided and why. New decisions are added at the end.

### ADR-001 — Technology stack

**Status:** Accepted (Phase 1 baseline)  
**Recorded:** 20 November 2026 · Updated: 2 December 2026

#### Context

PORTA needs one maintainable application codebase across Android, Linux, Windows, macOS, and iOS. Android is the first release platform, with early Linux testing to validate portability and modular native boundaries. Local file viewing requires offline rendering and native engines without external network dependencies.

#### Decision

Use Dart and Flutter (`porta`) as a feature-first modular monolith, developed primarily on Fedora with VS Code, Android Studio for SDK/device tooling, and Git for version control. Retain all five runners (Android, Linux, Windows, macOS, iOS) using the application/bundle identifier `com.brisk.porta`. Defer the standalone Flutter web target while supporting local static HTML previews.

Core Phase 1 rendering and playback libraries are encapsulated behind feature adapters (`media_kit` + `media_kit_video` + `audio_service` + `audio_session` for media, `pdfrx` for PDF, vendored `office_viewer_engine_dart` + `office_viewer` for DOCX/PPTX, `html` for static HTML, and custom sparse isolate readers for XLSX/XLSM/CSV/TSV).

#### Consequences

- Shared UI, routing, file-access policies, and offline stores work consistently across Android and Linux with high automated test coverage.
- Platform-specific integrations (Android SAF/MediaStore/FileProvider/PiP, desktop folder pickers, native media/PDF toolchains) remain isolated in focused adapters, allowing engines to be replaced or upgraded independently in Phase 2.
- Production release signing, complete third-party binary license notices, and 16 KiB ARM64 runtime verification remain release-gate prerequisites tracked in [Release readiness](PRODUCT.md#release-readiness).

### ADR-002 — Feature-first modular monolith

**Status:** Accepted for the project foundation  
**Recorded:** 20 November 2026

#### Context

The initial viewer will need features with different dependencies and platform capabilities. Porta should preserve a common experience and keep the project easy to learn while allowing the app to grow into a workspace.

#### Decision

Organize one deployable Flutter application by feature. A feature owns its UI and behavior. Use shared contracts where multiple features need the same behavior, and isolate file access and native renderer integrations behind adapters. Keep core viewing independent of a backend and user account.

A top-level layer-first structure would spread even a small viewer across many folders. Separate services or separately installed modules add deployment and coordination overhead. Feature-first organization gives each initial viewer a clear home while permitting internal layers when its size warrants them.

#### Consequences and follow-up

Feature boundaries and platform capabilities must remain explicit. Introduce shared abstractions when a second concrete use justifies them. The exact folders, file descriptor contract, session lifetime, routing, and persistence choices are proposed in [Architecture]() and will be refined against actual implementation. Renderer replacement and distinct platform adapters are supported by the design. Runtime plugins and a backend would require separate decisions.

### ADR-003 · Local file library

Status: accepted for the PORTA redesign. Release and migration checks remain open.

The first viewer needs a small amount of state that survives restart. It does not need a database index of user storage. A bounded, versioned JSON snapshot in the application support directory stores onboarding, appearance, references and optional history. `LocalLibrary` queues writes and replaces the snapshot after the temporary file is flushed. The UI retains the previous saved state and shows a status message when a write fails. The app does not read the original document to save a reference.

Use Flutter's `path_provider` 2.1.6 as a direct dependency. This is the same version already resolved in the repository. It supports Android, Linux, Windows, macOS and iOS and carries the BSD 3-Clause license. Existing Flutter listenables cover this state. SQLite or an external state-management framework would be justified if the product later needs a larger indexed library or concurrent writers. [Official package and license](https://pub.dev/packages/path_provider/versions/2.1.6).

A desktop library entry carries a file URI. Standard access uses the normal operating-system permissions. Android stores a content URI only after obtaining a persistable read grant from the system picker. The native bridge checks current grants when reopening and uses existing readers and leases. After a successful snapshot replacement, the final reference can be removed from Android read grants. Cleanup failures are reported and retried on a later update or startup. Startup reconciles orphaned grants when the snapshot can be read. An Open with selection is temporary. No broader storage grants are requested. Android backup and device transfer exclude the library snapshot. Access on sandboxed Apple targets and restore behavior on OEM Android builds still need native tests.

The gateway is a provisional vector reconstruction. Flutter paints the two paths using theme-derived foregrounds and Android renders equivalent vectors for launch. Inter and Plus Jakarta Sans are bundled with OFL texts from the official Google Fonts repository. They load from the installed bundle. [Inter source and license](https://github.com/google/fonts/tree/main/ofl/inter) · [Plus Jakarta Sans source and license](https://github.com/google/fonts/tree/main/ofl/plusjakartasans).

### ADR-004 · Changing files: bin, rename, share, open with

Status: accepted for Audio. Extended on 2026-12-24 to one bin for every kind of file, at the owner's request; see "One shared bin" below.

PORTA's rule is to preserve originals. The listener asked for deleting songs (to a bin or for good), renaming them, sharing them and opening them in another app. Two of those change files, so this record states how far the rule bends and what keeps it safe.

#### Decisions

- **Only on request, only by path.** A file is changed only when the listener picks Rename or Delete and confirms. Songs PORTA reaches only through a content URI (a file from the system picker) are never renamed or deleted; their menus omit those rows. Share and Open with work for both kinds.
- **Delete goes to a bin first.** "Delete…" offers Move to bin (the default button) or Delete for good. Moving is a rename into a hidden `.porta-bin` folder at the top of the same storage volume (shared storage, memory card), or beside the song elsewhere. It is atomic, instant and keeps the bytes. The bin folder holds a `.nomedia` file and the stored files start with a dot, so music scans and other apps skip them, and the library also ignores anything inside `.porta-bin` when "Include hidden files" is on.
- **Delete for good asks twice** and cannot be undone. Moving to the bin shows an Undo.
- **The bin empties itself** after 30 days (`BinItem.keepDays`) when PORTA starts or the Bin screen opens. Restore puts the song back in its folder; a taken name becomes `name (restored)`, never an overwrite.
- **PORTA keeps what it knows while a song is binned** (playlists, play counts, saved position, edits, lyric timing) so Restore is complete, and forgets it when the song is removed for good. A rename moves all of it to the new name. Favorites and Recent drop a binned song (they would otherwise show a missing file).
- **Edit track details is unchanged:** it stores titles and artists in PORTA and never rewrites the file's tags. Writing tags into MP3, MP4 and FLAC files is a separate, riskier feature and is not built. Rename changes the file name only; the message says so when a title tag exists.
- **The file index is told.** After a rename, bin or delete, the Android index forgets the old path immediately (`deviceIndexForget`) and, for a rename or a restore, a refresh finds the new one. Without this the old name stayed in lists until the next manual scan. A leftover entry for a file that is already gone is removed instead of reported as a failure.
- **Share and Open with** use the existing `FileProvider` (`<id>.shares`). Open with excludes PORTA from its own chooser. PORTA does not read the people or apps in the system chooser.

#### One shared bin

- **One owner.** `Bin` in `lib/features/bin/` keeps the list (`porta-bin-v1.json`, up to 2000 files) and is the only code that moves files in and out. Audio, Video, Documents, Images and Home share one instance, made in `main.dart`. Folder, stamp and `.nomedia` rules are unchanged (`BinFiles`).
- **Followers.** Each workspace registers a `BinFollower`: `onLeft` (take it out of lists and the queue, keep the data), `onRestored` (move the data if the name changed) and `onForgotten` (drop the data). Every follower hears about every file, so a song deleted from Browse also leaves the queue.
- **Renames and moves use the same followers.** `renameFile`, `transferFiles` and Audio's own versions call `followMovedFile`, which updates `LocalLibrary` and then `Bin.announceMoved`; each workspace's `onMoved` carries its data, queue and playing item to the new place. Call `Bin.findChanged` once after the last file. New code that changes a file's path must use `followMovedFile`, or playlists and positions are lost.
- **Recorded before it is moved,** so a file is never hidden without an entry that leads back to it. An entry whose file never left is dropped at the next start. If the list cannot be read or saved, nothing is moved and the list is not written over.
- **Storage that is not connected:** the clean-up and Empty bin keep those entries. Deleting such an entry by itself takes it off the list and says the file may still be there.
- **Older song bins** are adopted at start-up; the entries leave `AudioStore` only after the shared bin has saved them.
- **Still true:** Favorites, collections and Recent drop a binned file, and Restore does not bring that membership back.

#### What was not done

- No tag writing, no per-song rename of title, no trash on content-URI files, no cross-volume bin (a bin per volume avoids slow copies).
- A rename shows the new name at once in the open lists, but the library re-reads the index a moment later, so the song can flicker out of a list for a few seconds on a very large library.

### ADR-010 · Shared features look and work the same everywhere

Status: accepted on 2026-12-24. All four parts are built: moved files, dates and messages, menus, and sorting and selecting.

#### Context

Audio, Videos, Images, Documents, Browse and Haven each grew their own menus, dates, messages and sort lists, and these drifted apart.

#### Rules

- **Dates and sizes** come from `lib/shared/file_labels.dart`: `24 Dec 2026`, `24 Dec 2026, 08:05`, `19 KB`. Gallery and Bin may say "Today" and "Yesterday".
- **Short messages** use `showMessage` (`lib/shared/messages.dart`), or `ScaffoldMessengerState.say` when the screen may be gone. Only a message with a button builds its own `SnackBar`.
- **Asking for a name** uses `showTextPrompt`; `fileName: true` selects the name without its extension.
- **File actions** use these words, in this order, after the workspace's own actions (Play, Resume, playlists): Add to Favorites / Remove from Favorites, Add to a collection (songs and videos: Add to playlist), Share, Open with…, Print, Convert to PDF, PDF tools…, Copy to…, Move to…, Rename file, Locate in storage, File information, Move to Haven, Delete…. An action that cannot work for a file is left out. Haven keeps its own shorter list.
- **Grid or list** is `GridToggle`, and the choice is saved. **Empty, loading and error** states are `ListNotice`. A list that can rescan refreshes when pulled down.
- **Back order** is `BackSteps` (`lib/shared/back_steps.dart`): a held selection (`BackHold`) or search closes first, then lists go to their top, then the first tab shows, then the screen leaves. A screen's own folder step checks `backStepFirst`. Screens on top use the theme's transition.
- **Filters** open from `FilterButton` and close with `FilterSheetActions` (`lib/shared/list_filter.dart`). A list that is its own place remembers its filters; a list shape shared by many places (a folder, show or album) starts unfiltered.
- **Looking for files** shows `BusyLine` (`lib/shared/busy_line.dart`), which keeps its room. A library keeps what it listed while the device index is partial (`stillOnDevice`).
  - The words, icons and order live once, in the `FileAction` enum (`lib/features/files/file_action_list.dart`). `fileActions` (`file_actions.dart`) says what each does for any file; a workspace replaces only what it does differently (`trackFileActions`, `videoFileActions`, `documentFileActions`) and shows them with `fileActionTiles`. To add an action everywhere, add it to those two places.
- **Sorting** uses the names Name, Title, Date modified, Date added, Size and File type. Choosing the current order again reverses it. Orders are an enum that implements `SortChoice`, shown by `SortButton` (`lib/shared/sort_sheet.dart`); the enum's names are what is saved, so never rename them. Dates, sizes, lengths and counts start with the big end. A value that is not known comes last both ways (`compareKnown`).
- **Selecting** uses `SelectionBar` (`lib/shared/selection_bar.dart`), and `showBatchActions` for its Actions sheet; a section passes what only it can do as `own`.

`test/shared_style_test.dart` fails when a screen writes its own date, size or plain message. `test/file_menus_test.dart` opens the file menus and fails when one differs from the list. `test/sort_and_select_test.dart` does so for a sort menu or selection bar of its own.

### ADR-011 · Continue where you left off

Status: proposed, approved as a design on 2026-12-26; R1 to R4 are built ([Product](PRODUCT.md#continue-where-you-left-off-built)).

- **One source:** the saved positions in the Audio, Video and Documents stores. Home, the section rows and the full list read the same entries and draw the same card, from `lib/features/continue/`.
- **Resume means resume:** a Continue card starts at the saved spot and offers Start over. The Resume setting governs files opened from lists.
- **The music queue** is saved on the device and restored paused: no sound, audio focus or notification before Play. Haven files and files opened from outside the library are never written to it.
- **Forgetting is not deleting:** Remove and Clear all drop saved positions only, and can be undone without changing their order. A card is only hidden while Undo is on screen (`ContinueRemovals`); the store is written after it closes.

### ADR-008 · Haven: a locked place for private files

Status: accepted on 2026-12-24. Android; on Linux since 2027-01-01 with encrypted files ([ADR-018](#adr-018--porta-on-linux)).

#### Decisions

- **Locked, not encrypted.** Files move into PORTA's own storage, where other apps, the gallery and a USB cable cannot read them on a normal phone. Root access can. Each record says `protection: "none"`, so encryption can be added file by file later. Uninstalling PORTA deletes what is in Haven.
- **On disk:** `<support>/haven/<random id>.data` holds the bytes and `<random id>.json` the name, old address, size and dates. All files share one folder; there is no central list to lose.
- **On screen:** one list, newest first, with type chips, sort by name or size, and multi-select. Files open in the usual viewers.
- **Copy, compare, then delete,** in both directions. A move that is cut short can leave a second copy, never none. Nothing is written over; a taken name becomes `name (restored)`.
- **What PORTA knows is kept but hidden** while a file is in Haven, through the same `BinFollower`s as the bin. Lists ask `Bin.isAway`, which covers both.
- **Private viewing:** `SelectedFile.private` with no `reference`. No history, saved place, cover, picture-in-picture or online lyrics; the notification says "Private playback". Locking closes the viewer and stops playback.

#### Adding "Move to Haven" to a file type

Haven takes any file type and needs no change for a new one. Every menu built on `fileActions` already has the option (see ADR-010). For a button of your own:

1. Show the row only when `HavenScope.read(context) != null`, and enable it only when `FileOperations.canModify(reference)`. Label it "Move to Haven" with `Icons.lock_outline`, beside "Move to…".
2. Close your sheet, then make this one call with the screen's `context`, not the sheet's:

```dart
final moved = await moveToHaven(
  context,
  haven: HavenScope.read(context)!,
  files: [LibraryFile(item.reference, item.details)],
  library: localLibrary, // drops it from Favorites, collections and Recent
  onChanged: reload,
);
```

It asks, opens the PIN pad, shows progress with Cancel, moves the files, tells the result and locks again. It returns whether any file moved. Do not call `HavenFiles.moveIn` from a menu, and do not move or copy the file yourself.

3. If your workspace keeps anything about a file (places, marks, playlists), register a `BinFollower` and leave out files for which `bin.isAway(reference)` is true. If you already do this for the bin, Haven is covered.
4. If your viewer is new, open it through `viewerFor`, and save, share and look up nothing when `reference` is null or `private` is true.
5. Test that the row shows with Haven, is absent without it, and that the file leaves your list.

### ADR-009 · Print and PDF output use Android's own classes

Status: accepted on 2026-12-24. Android only.

#### Decisions

- **No new package.** Printing uses `PrintManager` and a `PrintDocumentAdapter`; PDFs are laid out with `android.graphics.pdf.PdfDocument` and `StaticLayout`; pages are drawn with `PdfRenderer`. They handle every script the phone can show and add nothing to the app. Files: `PrintSupport.kt`, `PdfComposer.kt`, `PdfRasterizer.kt`, reached over the existing `porta/file_picker` channel (`printFile`, `printPlan`, `composePdf`, `renderPdfPages`).
- **Dart makes a plan, Android lays it out.** `lib/features/convert/` turns a Word, sheet, table, slide, text or picture file into a short list of blocks (headings, paragraphs, tables, pictures, page breaks) using the readers the viewers already have. Android returns the PDF bytes; Dart saves them with `FileOperations.saveNewNextTo`, so nothing is overwritten. The same plan can be printed from memory.
- **Honest about what is kept.** Conversion keeps text and structure, not looks: no pictures or tables from Word, no formulas or charts from Excel, no shapes from slides. The menu says so before anyone converts.
- **Shrinking makes pictures.** A smaller copy is the pages drawn as JPEGs and wrapped by `pdfrx`; text can no longer be selected. Nothing is saved when the copy would not be at least 10% smaller.
- **Not decided yet:** editing a PDF's title and author. `pdfrx` cannot write document info; an incremental update written by hand is possible but risks corrupt files and needs a way to check the result.

### ADR-012 · Files dropped onto PORTA on a computer

Status: accepted on 2026-12-26 by the owner. Videos only so far.

- **`desktop_drop` 0.8.0** (Apache-2.0, mixin.dev): Linux, Windows and macOS; no network code and no Android permissions. 0.9 needs a newer `cross_file` than `file_selector` allows today. `super_drag_and_drop` was passed over: it downloads prebuilt native binaries while building.
- The package is used only in `lib/features/video/presentation/video_drop.dart`. A drop plays the files; nothing is moved, copied or added to the library's folders.
- It also ships Android and iOS code. On Android the drop area is never built.

### ADR-013 · Film and series details come from TMDB, with the viewer's key

Status: chosen by the owner on 2026-12-26. TMDB over Wikipedia for its covers and descriptions.

- **Off by itself.** Like every online feature, `OnlineFeature.filmDetails` does not start on with the master switch. Hosts: `api.themoviedb.org`, `image.tmdb.org`.
- **One at a time, on request.** The viewer taps "Find details", sees and can change the title, and picks the result. Sent: that title (and `include_adult=false`); no year, season, episode, file name or path. Cover requests carry no key.
- **The viewer's own key**, an API Read Access Token typed in Settings, sent only in the `Authorization` header. This is the one feature that sends something tied to an account. It is kept in `porta-online-v1.json`, which is left out of backup and device transfer, and never in the repository or the activity list.
- **TMDB's terms:** their logo and notice beside what came from them, non-commercial use only, and nothing kept beyond six months (`FoundDetails.keptFor`).
- The viewer's own poster and details, and files beside a film, come first.

### ADR-016 · Updates install from inside PORTA

Status: accepted on 2026-12-27. Built for Android from 0.0.2; desktop keeps the release link. Changed by the owner's decision of 2026-12-27: with the daily check on, a newer release for this phone is downloaded in the background; it still installs only on a tap.

- **Opt-in, and install only on a tap.** The update check stays opt-in. When the daily check is on and finds a newer release with a build for this phone, `OnlineServices.checkForUpdateIfDue` downloads it in the background (`AppUpdater.download`). It is checked as for any download and installed only when the person taps **Install** in Settings → Online features. With the daily check off, nothing is downloaded until the person taps **Download update**.
- **One retry.** A download that stops on a dropped connection or a timeout is tried once more after two seconds (`AppUpdater.retryDelay`); other failures are shown at once.
- **Back from Android settings.** After the person allows PORTA to install apps in Android settings, returning to PORTA opens Android's installer by itself (`UpdateTile` uses `AppLifecycleListener.onResume`).
- **Small first, then whole.** The release workflow attaches `PORTA-<new>-<abi>-from-<old>.patch` for the last three releases and each phone type. The phone downloads the patch only when it is smaller than the whole APK and the installed APK can be found; otherwise it downloads the whole APK. A patch that fails to fit falls back to the whole APK.
- **Checked before install.** Every download is limited to its listed size and checked against the SHA-256 GitHub published; the rebuilt APK is checked byte for byte. Android still checks the signing key, so a differently signed APK is never installed over the app, and data stays.
- **Native boundary.** `UpdateInstaller` and `UpdateSupport.kt` (channel `porta/updater`) find the installed APK, check whether Android allows installing from PORTA, open that Android setting, and start Android's installer. Data is removed on the next start after an update.
- **Recovery.** Android cannot install an older version over a newer one. A bad release is removed from GitHub and replaced by a higher version.

### ADR-015 · Large text is drawn a piece at a time

Status: chosen on 2026-12-26 while the owner was away, on an outside review.

- One paragraph of a whole file took seconds for a single long line, so files over 512 KB were refused.
- Files over 64 KB, or with a line over 4,000 characters, are cut into pieces (at most 2,000 characters or 40 lines) and only those near the line shown are laid out. Text and code open up to 4 MB; HTML stays at 512 KB. No new package.
- **Cost:** selection reaches only the drawn pieces, so **Select all** is replaced by **Copy all**, which takes the file's text. A dragged selection across pieces stays partial.
- **Revisit when:** selecting across a whole large file is needed.

### ADR-014 · Holding a file previews it

Status: chosen by the owner on 2026-12-26.

- **Hold looks, a button selects.** In file lists, holding opens the preview card (`lib/features/preview/`); **Select** on the card starts selecting. Pictures and Gallery keep hold and drag to select.
- **Looking is not opening.** A preview reads only: no Recent, Continue, reading position, watched state, play count or queue change, nothing written to disk, no network, and work stops when the card closes.
- **One card, one source per kind.** `PreviewSource` gives the steps of the line, their names and a picture; lists only say which files the card moves through.
- **Video** on a phone reads still frames (`VideoPlatform.previewFrame`, at most 1280 px wide); on a computer a muted, paused player is sought. **Music** plays on a player of its own, borrowing the speaker through `MediaKind.preview`, and pauses when PORTA leaves the screen.

### ADR-006 · Document page tools and marks never change the original

**Status:** Proposed. Chosen by the assistant under the owner's instruction to "go with the best options" while they were away (2026-12-23); the owner has not reviewed it.

- **Page tools** (Extract, Rotate and Delete pages, and Merge PDFs) build a new PDF in memory and save it next to the original with `FileOperations.saveNewNextTo`. It picks a free name (`name (page 2).pdf`, then `name (page 2) (copy).pdf`), writes, checks the length and removes a partial file. It never replaces a file. PDFs with a password are refused; PORTA does not remove passwords.
- **Highlights, underlines, strikethroughs and notes** are PORTA's own records in `porta-document-notes-v1.json` (app-private storage), keyed by the file's reference and bounded (500 per document, 200 documents). The PDF is not written, so the marks do not travel with the file. The cost is accepted; a flattened copy saved as a new file is a possible later step.
- **Limits of the key:** the marks follow the file's path. If the file is replaced by a different one at the same path, its marks are drawn on the new content.
- **Why:** it keeps the rule that files change only by an explicit action and are never overwritten, and it needs no new package.
- **Revisit when:** the owner wants marks inside the PDF (needs a writing engine and a decision on in-place edits).

### ADR-007 · Libraries and experiences

**Status:** Accepted by the owner, 2026-12-24.

- **A library is complete and by type.** Images lists every picture, Videos every video, Audio and Documents likewise. Nothing is hidden from a library because an experience also shows it.
- **An experience is a way to enjoy some of those files,** and may mix types. Gallery (camera photos and clips by date) is the first; Clips and Movies inside Videos follow the same rule.
- **An experience has no scanner, index or copy of its own.** It reads the libraries, so one file has one identity: a favorite, a rename or a delete shows everywhere.
- **`LibraryCategory` stays a list of file types.** It drives search filters and the bin, so an experience is never added to it.

### ADR-017 · Almost every file opens

**Status:** 2027-01-01. The owner's request and answers reached this session through the session coordinating the release.

- **Macro files show their words.** DOCM and PPTM are read as simple view from their XML text parts only. Macros, ActiveX and embedded objects are never read or run. This narrows the earlier rule that macro packages are refused; the full Office preview still refuses them.
- **7z and RAR are read by copied code with PORTA's limits** (the owner's decision of 2027-01-01, on the coordinator's question and again in two sessions' terminals). As published, `koni_sevenz` and `koni_rar` 0.9.0 (MIT; no network, process or native code) let a hostile file past their limits: an 84-byte 7z took 922 MB of memory, and a 450 KB one held the parser for 45 seconds. The choices were this, libarchive built as native code, or leaving the formats out. Only the reading parts are copied, into `third_party/koni_reading` (see its `PORTA_CHANGES.md`); PORTA maintains them. Their decoders run apart from the screen and are stopped after a minute; memory has no such net, so each size read from a file is checked. A format, or a part of one, whose memory and time cannot be bounded is left out: RAR's PPMd blocks and its filter bytecode interpreter are not carried. RAR2.0, passwords and split volumes are not either.

### ADR-018 · PORTA on Linux

**Status:** 2027-01-01. The owner's approvals reached this session through the session coordinating the release; adding `dbus` and `cryptography` the owner confirmed directly.

- **One copy runs.** A later launch hands its file to the open window (channel `porta/launch`) and ends, because every copy writes the same data files.
- **The runner links `libgcc_s` ahead of the Flutter engine.** The engine exports its own `_Unwind_*`; mixed with the system's, cancelling a thread crashed the app when no sound server was there. Keep the order when `linux/runner/CMakeLists.txt` changes.
- **The first download is a `tar.gz`** built on Ubuntu 24.04 and added to the same release as the APKs. Flatpak comes later. PORTA does not update itself on Linux.
- **Media keys:** PORTA's own MPRIS service over `dbus` (already in the app through `wakelock_plus`).
- **Haven on Linux encrypts its files** with AES-256-GCM from the system's OpenSSL (`libcrypto`, through `dart:ffi`), because Linux keeps no app-private storage to lock them in. The owner first approved `cryptography` and changed to OpenSSL when it measured about 20 MiB/s against about 2 GB/s. `cryptography` stays only for the Argon2id PIN key, which OpenSSL 3.0 (Ubuntu 24.04) does not have. Without a usable `libcrypto` nothing is moved. The PIN is also protected through the system keyring over `dbus`; there is no fingerprint. Losing both PIN and recovery code loses the files, and PORTA says so before anything is moved in. The original stays until the encrypted copy is verified. An unlocked copy made for viewing is removed afterwards, and again at the next start. Windows will need its own answer. The first Linux release does not wait for Haven.

### ADR-019 · Almost every picture opens

**Status:** 2027-01-01. The owner's request and approval of the two packages reached this session through the session coordinating the release.

- **One path to the screen.** A format the engine cannot read is turned into one it can (BMP, or a JPEG or PNG found inside the file) in `images/formats/`, so the viewer, thumbnails, editor and memories need no case of their own.
- **Packages:** `flutter_svg` 2.6.0 (MIT) with `vector_graphics`, `vector_graphics_codec`, `vector_graphics_compiler` and `path_parsing`, for SVG; `image` 4.13.1 (MIT, already in the build through `media_kit` and `pdfrx`), for EXR and the TIFF files PORTA's own reader leaves. Both versions are pinned. `flutter_svg` depends on `http`, which the build already held; PORTA loads SVG from text only.
- **Own readers first** where they are small (TGA, Netpbm, QOI, PCX, PSD, KRA/ORA, ICNS, RAW previews) or do better (TIFF: `image` does not turn a rotated scan and fails on small palettes).
- **SVG is hostile input:** no external loading, no scripts, a limit on the text and on embedded pictures; the compiler itself stops circular and over-expanding `<use>`.

### ADR-020 · PORTA may talk to devices on the home network

**Status:** 2027-01-01. Approved by the owner ("yes i agree to home network features"), passed on by the session coordinating the release. Built so far: the gate (`HomeGate` in `lib/features/online/`, plain HTTP and SSDP only) and a read-only DLNA client (`lib/features/home_network/dlna.dart`), opened by **Media servers** on Browse. A film or song goes to the player as an address already checked to be on the home network; the player then reads it itself, so a redirect or playlist sent by that server is not held to the rule. The owner confirmed the matching rule in `AGENTS.md` directly. The plan is in [Product](PRODUCT.md#casting-and-other-storage-plan-2027-01-01).

- **Opt-in.** Off until the person switches it on, like every online feature.
- **A second gate** in `lib/features/online/`, beside `NetworkGateway`: it lets PORTA reach only a device or server on the local network that the person chose (found there, or typed in), and what it did is listed in network activity. `NetworkGateway` keeps its HTTPS and listed-hosts rule for the internet.
- **Protocols other than HTTPS** are allowed through that gate (DLNA, Chromecast, SMB, SFTP).
- **Casting to DLNA TVs:** `HomeGate.serve` starts `CastServer` (`lib/features/online/`) after its checks: bound to the address on the TV's network, answering only the chosen TV, only GET and HEAD, at a random address with no file name, and closed when casting ends or the screen is left. `DlnaRenderers` and `CastSession` (`lib/features/home_network/`) tell the TV what to do. Haven files are refused; the stream is not encrypted.
- **How `HomeGate` holds to it:** the master switch and the feature's own switch must be on; a request goes only to a host the person chose, whose every address is private or link-local (a name is looked up and the checked address is used), over Wi-Fi or a cable, never following a redirect. Before a device is chosen only the description it pointed to in a search is read, and only from its own address.
- **What leaves the phone:** a path goes only to the server it came from, with the sign-in typed for that server; a TV gets the file being cast and, if wanted, its title. PORTA answers requests only while casting.
- **Not covered:** cloud accounts, stream addresses ([ADR-021](#adr-021--typed-stream-addresses-yes-conversion-while-casting-not-yet)), and the choices still open in the plan (the Chromecast protocol, an unencrypted media stream, new packages, which share protocols). Each feature still needs its own approved stage.

### ADR-021 · Typed stream addresses yes, conversion while casting not yet

**Status:** 2027-01-01. Both answered by the owner ("yes I agree to both"), passed on by the session coordinating the release. Nothing is built. The owner confirmed the matching rule in `AGENTS.md` directly.

- **PORTA may open a stream address the person types,** on the home network or the internet, only while that feature is switched on.
- **Only typed addresses.** A playlist or any other local file never makes PORTA fetch anything on its own.
- **Built (2027-01-01):** `lib/features/online/stream_player.dart` and `stream_address.dart`, behind the `streams` switch. Settled while building, for the owner to change if wanted: http, https, rtsp, rtmp, rtmps and srt (no FTP, which sends a password in the clear); plain HTTP allowed; no history or saved addresses; network activity names the server only. A stream may still send the player to other hosts, and `NetworkGateway` cannot check each request, because the player fetches the bytes.
- **What stops files:** the stream player's protocol list has no `file`, so nothing from the network can read the device; players for local files list no network protocol and follow no references. `test/online_boundary_test.dart` checks the lists and `test/native_stream_test.dart` checks the real engine.
- **Casting converts nothing for now.** A TV gets a file only if it can play it as it is. Converting may be taken up later.

### ADR-022 · Lyrics may be written into a song file

**Status:** accepted by the owner, 2027-01-01, with the matching exception in `AGENTS.md`.

- **The exception:** "originals are never overwritten" gives way for one action, **Add lyrics to song file**, asked for and confirmed each time. Nothing else writes into a file.
- **Never in place:** `embedLyrics` builds a hidden copy beside the song, reads it back from disk (the audio byte for byte, every other frame or block, the parsed details, the lyrics), checks the original has not changed meanwhile, and renames the copy over it. Any failure or interruption before the rename leaves the original; at worst a `.porta-lyrics-*.tmp` file stays behind.
- **Refuse rather than guess:** links, ID3v2.2, unsynchronisation, extended headers, footers, unknown bytes after the frames, odd FLAC blocks and text over 64 KiB are left alone.
- **Formats:** MP3 (an ID3v1-only file keeps its words by copying them into the new ID3v2 tag) and FLAC. M4A later.

### ADR-023 · A lyrics file may be replaced, with a backup

**Status:** accepted by the owner, 2027-01-02 (asked in the coordinating session and confirmed in the building session), with the matching exception in `AGENTS.md`.

- **The exception:** **Save lyrics file** may replace the `.lrc` beside a song, asked for each time with "Replace Song.lrc?". No other file is covered.
- **Order:** the new text is written to a hidden file and read back; the old file is copied to `Song.lrc.bak` (or the next free number, reserved so that no earlier backup is overwritten) and read back; only then is the new file renamed over the old name, which is therefore never missing. Any failure leaves the old file.
- **Refused:** a link, anything that is not a plain file, and a file over 8 MiB.

### ADR-005 · All files access in release builds

**Status:** Accepted on the owner's request, 2026-12-22. Replaces the earlier plan to keep `MANAGE_EXTERNAL_STORAGE` in debug builds only.

- **Why:** the shared-storage code (the Android file index, music-folder scans, and rename, copy, move and bin by path) switches on only when the manifest declares All files access. The first release build declared nothing, so it reported storage as "unavailable" and never offered a way to grant access. Android has no pop-up for this permission; the person turns it on in Android's own settings page, which PORTA opens from its prompts.
- **What it allows and what PORTA still promises:** PORTA can read the files on shared storage to find them by name and open them, and change files only when the person renames, copies, moves, bins or deletes. Nothing is uploaded; online features are separate, opt-in and never send file names or paths.
- **Limits:** Android 11 and newer only. On Android 7 to 10 the system picker and authorized folders remain the way in. Google Play restricts this permission; PORTA is shared through GitHub Releases, so this is not a store issue today but would need a justification if a store release is ever planned.
- **Kept honest by:** `test/manifest_test.dart` lists the exact permissions of the release manifest, so adding or removing one is a decision. Revert by deleting the one `uses-permission` line; the picker-based flow still works.

**Dock contrast (2026-12-26, taken while the owner was away, on an outside review):** the dock's fill went from 14–18% to 90–92% opaque. Its labels were 1.9:1 over dark cards in the light theme; no see-through fill can promise 4.5:1 over any card. The blur and the lack of border and shadow stay. Reversible if the owner prefers the glass look with another way to reach the contrast.
