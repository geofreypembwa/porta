# Roadmap

## Phase 1 — Universal Viewer & BRISK Workspace (Complete)

Phase 1 delivered the offline-first universal viewer, shared file-access/library layer, dedicated Images/Audio/Video/Documents workspaces, and the BRISK UI/navigation shell under `com.brisk.porta`. See [Phase 1 baseline](milestones/phase-1-baseline.md) for full details and [Progress](PROGRESS.md) for current verification status.

| Stage | Scope | Status |
| --- | --- | --- |
| Foundation & safety core | Five runners, bounded `FileAccess`, signature `routeFile`, `LocalLibrary`, Android SAF + optional debug `DeviceIndex` | Complete |
| Media & document viewers | Images (+ EXIF/gallery), Audio (+ EQ/lyrics/media session), Video (+ PiP/subtitles/floating), Documents (+ `pdfrx`, sparse `SpreadsheetGrid`, vendored `DOCX`/`PPTX`, static HTML/text) | Complete |
| BRISK redesign & Phase 1 cleanup | BRISK palette & artwork, adaptive `PortaSidebar` / `PremiumDock`, `com.brisk.porta` migration, dead-code removal, unified `ScrollCollapseTracker` | Complete |

## Phase 2 — Release Hardening & New Capabilities

Each approved Phase 2 milestone receives its own focused report under `docs/milestones/` with prerequisites, commands, observed results, and limitations.

| Milestone | Scope | Exit Criteria |
| --- | --- | --- |
| Release hardening (Android beta) | Physical media codec/EQ/PiP + background video/ReplayGain/crossfade/M3U verification, 16 KiB ARM64 runtime check, release signing & notice inventory, accessibility/large-text/TalkBack pass, and Linux desktop parity | Zero open release blockers in [Release readiness](design/RELEASE-READINESS.md); signed release artifact passes offline verification on target devices. |
| Phase 2 Storage UX & Media Pack | Direct in-app Home Storage/Downloads/SD/USB browsing, Settings storage/folder permissions, shared Android Audio/Video notification & background video toggle, cross-platform M3U import/export, offline desktop video thumbnails, and Audio ReplayGain + crossfade ([Milestone record](milestones/phase-2-storage-and-media.md)) | Clean `flutter analyze`, automated test coverage, APK build/launch verified; interactive media notification/ReplayGain/crossfade device pass tracked under release hardening. |
| Phase 2 Audio music videos, lyrics collection & queue UX | Music videos in Audio (include setting, Android folder heuristic, inline surface), `With Lyrics` collection with persisted user-added offline `.lrc` lyrics, and redesigned Queue header/badges/actions | Clean `flutter analyze`, automated test coverage, APK build/launch verified; interactive music-video, offline lyrics, and queue device pass tracked under release hardening. |
| Phase 2 Stage 3 Audio navigation, folders & glass dock | Theme-matched `BackdropFilter` translucent `PremiumDock` overlay; `NestedScrollView` scroll-away Audio hero vs. floating detail/category/filters/dock; Explore → Back → Library navigation; storage-grouped Audio `Folders` (`Internal storage`, conditional `SD card`) opening inside Library mode | Clean `flutter analyze`, full automated test coverage, and interactive phone verification in light/dark themes. |
| Phase 2 feature modules | New user-facing tools and workspace features (scoped per approved brief; see candidates in [Workspace roadmap](design/WORKSPACE-ROADMAP.md)) | Clean `flutter analyze`, automated test coverage, and verified device/desktop smoke checks per module. |
| Additional desktop & Apple runners | Validate native builds, file-access adapters, and packaging on Windows, macOS, and iOS | Native build, file-open smoke check, and platform-specific compatibility matrix recorded per target. |
