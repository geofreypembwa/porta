# Progress

## Phase 1 Summary

| Area | Status | Notes & Evidence |
| --- | --- | --- |
| Foundation & safety boundaries | Complete | `com.brisk.porta` across 5 runners, offline-first architecture, bounded untrusted-file access, content-signature router. |
| BRISK shell, Home & Settings | Complete | Adaptive `PortaSidebar` / `PremiumDock`, `HomePage`, `BrowsePage`, `RecentPage`, `MorePage`, grouped Settings & `Privacy & data`, `FileProvider` sharing, non-overwriting file operations. |
| Images workspace & viewer | Complete | `JPEG`, `PNG`, `GIF`, `WebP`, `BMP` signature checks, 320 px thumbnails, gallery navigation, zoom/pan, view-only rotation, EXIF dialog. |
| PORTA Audio workspace | Complete | Player/Explore, `AudioController` + `PortaMediaSession`, pure-Dart tag/duration parser, synchronized `.lrc` lyrics, track-detail editor, 10-band equalizer & effects, M3U/M3U8 (desktop). |
| PORTA Video workspace | Complete | Player/Explore, shared `MediaCoordinator`, fullscreen/PiP/floating player, gestures, screen lock, embedded & sidecar `.srt`/`.vtt` subtitles, A–B loop, chapters, diagnostics. |
| PORTA Documents & Office | Complete | Library/Explore, `pdfrx` PDF (outline, bookmarks, search), sparse `SpreadsheetGrid` (`XLSX`/`XLSM`/`CSV`/`TSV`), vendored `office_viewer_engine_dart` (`DOCX`/`PPTX`), static safe HTML & UTF-8/UTF-16/Latin-1 text. |
| Phase 1 cleanup & verification | Verified | See [Phase 1 baseline](milestones/phase-1-baseline.md) for baseline test, Linux build, and Android 14 (`A202SH`) verification evidence. |
| Phase 2 Storage UX & Media Upgrades | Implemented (Storage UX verified on phone; automated tests pass) | Direct Home/Browse volumes (Internal, conditional SD/connected storage) & in-app Downloads browser; `Manage storage access` & `Grant folder access` relocated to Settings; shared Audio+Video Android media session + background video audio option; Android M3U/M3U8 import/export; desktop offline video thumbnails; Audio ReplayGain & crossfade. See [Phase 2 milestone](milestones/phase-2-storage-and-media.md). |
| Phase 2 Audio Experience UI upgrade | Implemented; analysis clean and full test suite passes on the Fedora test computer; launched on the test phone | Shared bottom chrome (dock hides, mini-player stays), sequential Audio header hiding, flagship Now Playing with artwork colours, Queue sheet, Library-first navigation, storage-grouped Folders. See [Phase 2 Audio Experience](milestones/phase-2-audio-experience.md). |
| Phase 2 Library consistency (Videos, Images, Documents) | Implemented; awaiting review; automated checks on Fedora; not checked on a phone | Audio's Library-first navigation, Back-to-Library from Explore, storage-grouped Folders opening inside Library, and the hiding Library header applied to the other workspaces. See [Library consistency](milestones/phase-2-library-consistency.md). |
| Phase 2 UI polish pass | Implemented; awaiting review; automated checks on Fedora; not checked on a phone | Immersive image viewer, dock fixes (tall navigation bar overflow, selected tab in workspaces), Recent heading and row icons, list control and empty-state layout, video skip icons, Explore storage icons. See [UI polish pass](milestones/phase-2-ui-polish.md). |
| Phase 2 Video player upgrade & coloured video lists | Implemented; analysis clean and full suite passes on Fedora (344 passed, 16 skipped); not checked on a phone | Developer-requested player in the style of a reference app: full-screen portrait, swipe seek preview, left-side volume (Android system volume) and right-side brightness with level bars, hold to speed up, quick-action row and labelled toolbar, sliding Speed/Picture/Queue/More panels, 0.25–8× speed, remembered speed and picture size; video rows tinted from their thumbnails. See [Video player upgrade](milestones/phase-2-video-player-upgrade.md). |

## Open Gates for Release & Phase 2

- **Physical Android media matrix:** Confirm wider video codecs/containers, hardware equalizer filter behavior, PiP, and lock-screen/Bluetooth controls across target devices. Keep `PORTA_ANDROID_MEDIACODEC=true` documented as an emulator diagnostic workaround.
- **16 KiB compatibility & production signing:** Validate release AAB/APK alignment and runtime startup on a 16 KiB ARM64 device, set up release signing outside Git, and confirm release manifests omit debug `MANAGE_EXTERNAL_STORAGE`.
- **Third-party notices & accessibility:** Audit full release artifact notices (libmpv/FFmpeg, PDFium, bundled OFL fonts, `office_viewer_engine_dart`, `audio_service`) and run physical TalkBack, large-text, reduced-motion, and `tool/` performance checks.
- **Phase 2 expansion:** Future workspace capabilities are tracked in [Roadmap](ROADMAP.md) and [Workspace roadmap](design/WORKSPACE-ROADMAP.md).
