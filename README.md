# PORTA

**Everything you keep, within reach.**

PORTA is a free, offline-first universal local file viewer and library workspace built with Flutter. It previews and plays your local files without accounts, ads or analytics, and keeps every original file untouched. It makes no network requests unless you turn on **Online features**, which start with update checks.

## What PORTA does

- **Adaptive BRISK interface:** warm light (parchment) and dark (charcoal and ember) themes with bundled offline typography. A floating dock (**Home**, **Browse**, **Recent**, **More**) on a phone, a slim rail on a phone held sideways, and a full sidebar only on desktop-sized windows.
- **Audio:** one app-wide player and queue with Android notification, lock-screen and headset controls.
  - *Library:* Tracks, Albums, Artists, Playlists, Genres and Folders; ranked search with highlighting; pull to refresh; music videos in the list.
  - *Now Playing:* a unified portrait screen with Lyrics, Equalizer and Queue in one rising sheet, and a landscape screen built around a turning record that you rotate to seek.
  - *Sound:* 10-band equalizer with presets, bass, treble, balance, mono, night mode and limiter; **volume boost to 200%** with a limiter; ReplayGain; crossfade; **gapless playback**; speed 0.5x to 3x.
  - *Listening tools:* synchronized `.lrc` lyrics with two-point timing calibration, sleep timer with wheels and **Stop after this track**, **Jump to time**, **A-B repeat**, bookmarks, display-tag editor.
  - *Your files:* share, open with, rename, **copy to / move to** another folder, delete to a restorable bin shared by every file type, share track info as text.
  - *Yours alone:* a **listening recap** for the year, kept on the device. An option to **play together with other apps**.
- **Images:** library and folders, bounded thumbnails, gallery, zoom/pan, view-only rotation, EXIF (`JPEG`, `PNG`, `GIF`, `WebP`, `BMP`).
- **Video:** library and folders, one player shared by portrait, fullscreen, picture-in-picture and a floating mini-player; gestures, subtitles, audio tracks, chapters, bookmarks, A-B loop.
- **Documents and Office:** `PDF` (outline, bookmarks, search, passwords), spreadsheets (`XLSX`, `XLSM`, `CSV`, `TSV`), offline `DOCX`/`PPTX`, static `HTML`, text and code with Go to line.
- **Browse, search and privacy:** native file and folder pickers, an optional device-wide index with filters, Favorites, named collections, and granular data clearing. No accounts, ads or analytics. No network access unless you opt in under Settings, Online features. Original files are never changed unless you rename, move or delete them.

## Project Identifiers & Targets

- **Dart package:** `porta`
- **Application / bundle ID:** `com.brisk.porta`
- **Primary release target:** Android (tested on an Android 14 phone, portrait and landscape)
- **Secondary testing target:** Linux desktop (Fedora / GTK)
- **Retained runners:** Windows, macOS, and iOS (standalone Flutter web is deferred; local static HTML viewing is supported)

## Quick Start

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib test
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

Sample test files are located in [test/fixtures/](test/fixtures).

## Landing page

`site/` holds PORTA's one-page website, a small Flutter web project that uses the same colours and fonts. See the Landing page section of [Development](docs/DEVELOPMENT.md).

## Releasing

PORTA is shared as a signed APK on GitHub Releases, built by a workflow when a version tag is pushed. See [Releasing](docs/DEVELOPMENT.md#releasing) for creating the signing key, the secrets, the over-install test and rollback.

## Documentation

- [AGENTS.md](AGENTS.md): engineering rules for contributors and AI assistants
- [Development](docs/DEVELOPMENT.md): setup, workflow, testing, phone checks, developer scripts and releasing (signing, tags, GitHub Releases)
- [Architecture](docs/ARCHITECTURE.md): module boundaries, data flows, the media contract and the decisions behind them
- [Product and roadmap](docs/PRODUCT.md): vision, requirements, what comes next and the checks open before a release
- [Progress](docs/PROGRESS.md): what is finished, what was checked and what is still open
- [Audio](docs/AUDIO.md), [Video](docs/VIDEO.md), [Documents](docs/DOCUMENTS.md) and [Images](docs/IMAGES.md): design, capabilities and a screen-by-screen matrix for each workspace
- [Milestones](docs/MILESTONES.md): evidence reports for finished phases
- [Changelog](CHANGELOG.md): changes in plain language
