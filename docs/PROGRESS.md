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
| Phase 2 Audio music videos, lyrics collection & queue | Implemented (automated tests pass; interactive device check pending) | Music videos in Audio with an include setting and Android folder heuristic; inline 16:9 Now Playing surface; Video thumbnail artwork fallback; `With Lyrics` collection with persisted added offline lyrics; redesigned Queue header, jump-to-current, clear, MV/LYRICS badges. See [Audio design](design/AUDIO-DESIGN.md) and [screen matrix](design/AUDIO-SCREEN-MATRIX.md). |
| Phase 2 Stage 3 Audio UX & blurred dock | Verified on phone (`A202SH`); automated tests pass | Theme-matched translucent `BackdropFilter` blur on overlaid `PremiumDock` with mini-player stacking clearance; `NestedScrollView` Audio Library scrolling (hero banner scrolls off top until offset `0`, while top detail, category tabs, list filters, and dock float smoothly); unified Back from Explore → Library → Home; storage-categorized `Folders` tab (`Internal storage`, conditional `SD card`) opening in Library mode (`AudioFolderScreen`); persisted user-added offline `.lrc` lyrics surfaced in **Listening collections → `With Lyrics`**. Verified interactive debug APK flows on `A202SH` (Android 14) with Sandstone Day theme, zero `flutter`/`AndroidRuntime` log errors. |

## Open Gates for Release & Phase 2

- **Physical Android media matrix:** Confirm wider video codecs/containers, hardware equalizer filter behavior, PiP, and lock-screen/Bluetooth controls across target devices. Keep `PORTA_ANDROID_MEDIACODEC=true` documented as an emulator diagnostic workaround. Check blurred bottom dock visuals across dark themes, end-to-end file-picker `.lrc` import persistence across cold restart, inline music-video playback, and the redesigned Queue on a phone.
- **16 KiB compatibility & production signing:** Validate release AAB/APK alignment and runtime startup on a 16 KiB ARM64 device, set up release signing outside Git, and confirm release manifests omit debug `MANAGE_EXTERNAL_STORAGE`.
- **Third-party notices & accessibility:** Audit full release artifact notices (libmpv/FFmpeg, PDFium, bundled OFL fonts, `office_viewer_engine_dart`, `audio_service`) and run physical TalkBack, large-text, reduced-motion, and `tool/` performance checks.
- **Phase 2 expansion:** Future workspace capabilities are tracked in [Roadmap](ROADMAP.md) and [Workspace roadmap](design/WORKSPACE-ROADMAP.md).
