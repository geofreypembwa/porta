# Phase 2 — Library Consistency Across Workspaces

**Status:** Implemented on `feature/audio-experience-upgrade`; analysis clean and automated tests pass on the Fedora test computer (see Verification). **Not yet checked on a phone.** **Awaiting review**: this work was chosen and done while the user was away (2026-12-03) and has not been approved.
**Scope:** Bring Videos, Images and Documents in line with the navigation and Library behaviour already approved for Audio ([Audio Experience](phase-2-audio-experience.md)). No playback, viewer, data or storage-access changes.

---

## Why

Audio's Library gained three behaviours the user asked for: Home opens it on Library, Back from Explore returns to Library before leaving, and the Folders tab groups folders by storage location and opens them inside Library. The other workspaces still opened Folders in Explore, left the workspace from Explore's top level, and used the older "compact header" toggle. The same tab behaving differently in each workspace is the inconsistency this milestone removes.

## Proposed decisions (applied by analogy to Audio, not yet approved)

| Decision | Workspaces |
| --- | --- |
| Home always opens the workspace on Library. | Videos, Documents (Images has no separate Explore entry from Home) |
| Back at Explore's top level returns to Library; only Back in Library leaves the workspace. Inside Explore, Back still goes to the parent folder first. | Videos, Images, Documents |
| The Folders tab lists every folder that directly holds media, flat, grouped under **Internal storage**, **SD card** and **Other locations** (only groups that have folders), sorted by name. | Videos, Images, Documents |
| A folder from the Folders tab opens as a list inside Library, with a caption showing its storage location and path. Back returns to the Folders tab. Explore is unchanged. | Videos, Images, Documents |
| The Library header (title banner, tabs, collection chips, status line) hides with the scroll, top first, before the list moves, and settles on the nearer end when the drag stops. It comes back on a workspace switch. | Videos, Images, Documents |

## What changed

- **Shared:** `lib/shared/storage_folders.dart` holds `StorageLocation`, `storageOf`, `folderNameOf`, `StorageGroupedFolders` and `StorageFolderCaption`, used by all four workspaces. `DeviceLibrary.volumeLocations` maps Android volume names to locations; `MediaFolder.withItems` lists the folders below a root that hold media.
- **Videos** (`lib/features/video/presentation/video_workspace.dart`): `openVideoWorkspace(workspace:)`, Explore `PopScope`, Folders tab and `_LibraryFolderPage`, and `CollapsingHeader` in place of `ScrollCollapseTracker`.
- **Images** (`lib/features/images/images_workspace.dart`): a folder opened from Library no longer switches to Explore; Back order is selection → folder or Favorites → Explore → leave. Library Folders tab grouped by storage; `CollapsingHeader` around the Library header.
- **Documents** (`lib/features/documents/presentation/documents_workspace.dart`): `openDocumentsWorkspace(workspace:)`, Explore root `PopScope`, Folders tab and `_LibraryFolderScreen`, and `CollapsingHeader` for Library. Explore keeps the status line that collapses with the scroll.
- **Home** (`lib/features/home/home_screen.dart`) passes the Library workspace for Audio, Videos and Documents.

### Example: control and data flow

On an Android phone with a card inserted, a user opens Videos from Home. `HomeScreen` calls `openVideoWorkspace(workspace: VideoWorkspace.player)`, so `VideoServices.workspace` is reset to Library. In the Folders tab, `StorageGroupedFolders` receives every `root.withItems` folder. For `/storage/1A2B-3C4D/Movies`, `storageOf` first checks `DeviceLibrary.volumeLocations` (built from the platform's `StorageVolumeKind.sdCard`), so the folder appears under **SD card** as "Movies", with "4 videos · /storage/1A2B-3C4D/Movies" below it. Tapping it pushes `_LibraryFolderPage`, which looks the folder up again on every library change, so ejecting the card shows "This folder is no longer available." Back pops to the Folders tab.

## Tests

- `video_workspace_test`: Videos opens on Library; Back from Explore returns to Library; Back in Library leaves; Home reopens on Library.
- `video_test`: `MediaFolder.withItems`.
- `brisk_libraries_test`: Images Folders shows "Other locations"; a folder stays in Library; Back from Images Explore returns to Library first.
- `documents_test`: Back from Explore returns to Library; Folders tab grouping and opening inside Library; **Library header hides with the scroll** (short drag settles back, long drag hides the tabs, switching workspaces restores them).
- The shared header mechanism keeps its own test in `collapsing_header_test`. Videos and Images have no scroll test of the header: their in-memory test libraries are empty, so the list cannot scroll.

## Verification

- **Fedora test computer, 2026-12-03, at commit `c78871a`** (Flutter 3.50.0 / Dart 3.14.0; every tracked file under `lib/` and `test/` confirmed identical to the commit): `flutter analyze` — no issues; `flutter test` — **all 333 passed, 16 skipped**.

- **Not run:** Linux native build and launch; phone checks (the test phone was disconnected). To confirm on a phone: Folders grouping with a real SD card, header hiding feel in Videos/Images/Documents, and Back order in each workspace.
