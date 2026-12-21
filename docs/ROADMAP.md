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
| Phase 2 Audio overhaul | Unified Now Playing, landscape vinyl player, lyrics calibration, professional equalizer, file actions with a bin, search and library refinements ([Progress](PROGRESS.md)) | Done and seen on the physical test phone; automated tests pass. |
| Audio feature rounds 1 to 7 | Sleep timer wheels and Stop after this track, Jump to time and A-B repeat, volume boost to 200%, gapless and play together with other apps, listening recap, share track info, copy to / move to | Done. Verified per row in [Progress](PROGRESS.md). |
| Audio feature round 8: Safe folder | A PIN-locked, PORTA-private folder for files of every type, left out of search, Recent and every library, with Move to Safe and Move out. Needs its own stage; plan in [Progress](PROGRESS.md) | PIN lock, private storage, hooks in Audio, Images, Videos, Documents and Browse, and tests; plain wording on what is and is not encrypted. |
| Release and updates | Signed APK on GitHub Releases built from a version tag ([Releasing](RELEASING.md)); then an opt-in in-app "Check for updates" that verifies the download | Real signing key created and backed up, secrets added, workflow run once on a tag, and an over-install test on a phone with real data. The update check needs the `INTERNET` permission and a public release page. |
| Audio track extras (remainder) | Launcher shortcut for a song or playlist and Set as ringtone | Each needs a check on a phone that can be changed (home screen, ringtone); Set as ringtone also needs the "Modify system settings" permission. |
| Merge the parallel Audio redesign | `origin/main` holds five commits from another contributor (2026-12-03) redesigning Now Playing, the mini-player, the queue and the dock | Agree with that contributor which design stays, merge once, rerun the full suite. A trial merge conflicts in 13 files. |
| Phase 2 feature modules | New user-facing tools and workspace features (scoped per approved brief; see candidates under Future modules below) | Clean `flutter analyze`, automated test coverage, and verified device/desktop smoke checks per module. |
| Additional desktop & Apple runners | Validate native builds, file-access adapters, and packaging on Windows, macOS, and iOS | Native build, file-open smoke check, and platform-specific compatibility matrix recorded per target. |

## Future modules (the digital workspace)

The next release work belongs to the universal viewer. Fix or formally scope Android video on physical hardware, write a supported-format and platform matrix, complete notices and signing, and verify native memory and 16 KiB compatibility. The BRISK workspace roadmap follows those gates.

| Future module | Required decisions and prerequisites | First measurable increment |
| --- | --- | --- |
| Local conversion | Choose a narrowly supported, redistributable offline engine. Design save-as and cancellation. | Convert a fixture locally and verify the input stays byte-identical. |
| Metadata editing | Agree on writable formats and permissions. Require explicit edits, previews and safe export. | Round-trip a representative file with the requested metadata change and no payload damage. |
| Downloading | Set an explicit user-requested network and save policy. Design cancellation, progress and a permission review. | Download a known test file to a user-selected location with visible progress and cancel behavior. |
| Private Space | Review the threat model, key storage and recovery, locking, migration and deletion. | Independently verify a prototype on physical devices before describing the feature as protected. |
| Network locations and cloud | Define opt-in credentials and sync boundaries, conflict behavior, and offline fallback. | Validate one provider on test data after explicit authorization and privacy review. |
| Document editing | Select a supported format and engine. Assess fidelity, undo, and exports before modifying originals. | Open, edit and save a copy of a test document while preserving the source. |
