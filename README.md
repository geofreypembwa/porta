# PORTA

**Everything you keep, within reach.**

PORTA is a free, offline-first universal local file viewer and library workspace built with Flutter. It previews and plays your local files without accounts, ads, analytics, or unrequested network traffic, while keeping every original file untouched.

## Phase 1 Capabilities

- **Adaptive BRISK interface:** Warm light (parchment) and dark (charcoal & ember) themes, offline Plus Jakarta Sans and Inter typography, grouped desktop sidebar, and floating mobile `PremiumDock` with **Home**, **Browse**, **Recent**, and **More**.
- **Images:** Library & folder browsing, 320 px bounded thumbnails, gallery navigation, zoom/pan, view-only rotation, expanded mode, and EXIF metadata inspection (`JPEG`, `PNG`, `GIF`, `WebP`, `BMP`).
- **Audio:** Library & Explore workspaces, pure-Dart tag/duration parsing (`MP3`, `FLAC`, `Ogg`, `Opus`, `M4A`, `WAV`, `AIFF`), app-wide queue, Android foreground media session, playlists (`M3U`/`M3U8` on desktop), synchronized `.lrc` lyrics, sleep timer, bookmarks, display-tag editor, and 10-band equalizer/effects.
- **Video:** Library & Explore workspaces, shared playback across portrait/fullscreen/Android PiP/floating mini-player, touch & gesture controls, screen lock, embedded & sidecar `.srt`/`.vtt` subtitles, audio track switching, chapters, bookmarks, and A–B loop.
- **Documents & Office:** Type tabs & Explore folders, saved reading positions, `PDF` viewer (`pdfrx` with outline, bookmarks, search, password prompt), custom sparse spreadsheet grid (`XLSX`, `XLSM`, `CSV`, `TSV` with formulas and Find), offline `DOCX`/`PPTX` preview (`office_viewer_engine_dart`), static safe `HTML`, and `TXT`/code/JSON/XML with Go to line and encoding detection.
- **Browse, search & privacy:** Native file/folder pickers, optional Android debug device-index search with format/folder filters and session-only search history, Favorites, named collections, safe `FileProvider` sharing, and granular data clearing in Settings.

## Project Identifiers & Targets

- **Dart package:** `porta`
- **Application / bundle ID:** `com.brisk.porta`
- **Primary release target:** Android (tested on Android 14 physical hardware)
- **Secondary testing target:** Linux desktop (Fedora / GTK)
- **Retained runners:** Windows, macOS, and iOS (standalone Flutter web is deferred; local static HTML viewing is supported)

## Quick Start

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d linux
```

> **Note for local proxy environments:** If `HTTP_PROXY` / `HTTPS_PROXY` is exported without a loopback bypass, run widget/unit tests with `NO_PROXY=127.0.0.1,localhost flutter test --no-pub`.

On Android, build and install a debug APK on a connected device:

```bash
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Sample test files are located in [test/fixtures/](test/fixtures/).

## Documentation

- [AGENTS.md](AGENTS.md) — Contributor & AI agent engineering rules
- [Setup](docs/SETUP.md) — Fedora, Android SDK, VS Code, and runner setup
- [Development](docs/DEVELOPMENT.md) — Workflow, `tool/` benchmarks/probes, and doc map
- [Architecture](docs/ARCHITECTURE.md) — Module boundaries, native adapters, and data flows
- [Phase 1 Baseline](docs/milestones/phase-1-baseline.md) — Consolidated Phase 1 summary and open gates
- [Progress](docs/PROGRESS.md) & [Roadmap](docs/ROADMAP.md) — Status and Phase 2 direction
- [Changelog](CHANGELOG.md) — Phase 1 feature summary
