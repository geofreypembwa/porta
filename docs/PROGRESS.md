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
| Phase 1 cleanup & verification | Verified | See [Phase 1 baseline](milestones/phase-1-baseline.md) for current automated test, Linux build, and Android 14 (`A202SH`) verification evidence. |

## Open Gates for Release & Phase 2

- **Physical Android media matrix:** Confirm wider video codecs/containers, hardware equalizer filter behavior, PiP, and lock-screen/Bluetooth controls across target devices. Keep `PORTA_ANDROID_MEDIACODEC=true` documented as an emulator diagnostic workaround.
- **16 KiB compatibility & production signing:** Validate release AAB/APK alignment and runtime startup on a 16 KiB ARM64 device, set up release signing outside Git, and confirm release manifests omit debug `MANAGE_EXTERNAL_STORAGE`.
- **Third-party notices & accessibility:** Audit full release artifact notices (libmpv/FFmpeg, PDFium, bundled OFL fonts, `office_viewer_engine_dart`, `audio_service`) and run physical TalkBack, large-text, reduced-motion, and `tool/` performance checks.
- **Phase 2 expansion:** Future workspace capabilities are tracked in [Roadmap](ROADMAP.md) and [Workspace roadmap](design/WORKSPACE-ROADMAP.md).
