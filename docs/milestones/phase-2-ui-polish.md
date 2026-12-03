# Phase 2 — UI Polish Pass (Images viewer, shell, lists)

**Status:** Implemented on `feature/audio-experience-upgrade`; analysis and automated tests pass on the Fedora test computer (see Verification). **Not yet checked on a phone.** **Awaiting review**: chosen and done while the user was away (2026-12-03).
**Scope:** Visual and layout fixes outside Audio, found by rendering phone-sized screenshots (360 × 780 dp, real fonts, 30 dp status bar, 20 dp gesture bar) in throwaway widget tests on the Fedora test computer. No data, storage or playback changes.

---

## How the problems were found

No phone was connected, so each screen was rendered as an image by a scratch golden test (never committed; deleted after each run) with PORTA's Inter and Plus Jakarta Sans fonts and the Material icon font loaded. Real fonts matter: the test suite's default font hides wrapping and overflow that real text causes.

## Changes

| Area | Problem | Change | Files |
| --- | --- | --- | --- |
| Image viewer | Grey canvas; bars and controls took space from the photo; the control row wrapped to two lines on a phone. | **Immersive viewer.** A dark canvas is used whatever the app theme is. The title bar, the format line and the controls float over the photo. A single tap hides or shows them without moving the picture. The controls sit in one compact pill. Still images get a dim, blurred backdrop decoded at 48 px. Rotation, zoom, Expand and Back behave as before. | `lib/features/images/image_viewer_screen.dart` |
| Phone dock | Fixed 94 px height *including* the system inset, so any bottom inset above about 18 dp overflowed (3-button navigation: about 30 px). Pre-existing since Phase 1. | The inset is added below the dock's 84 px. | `lib/features/home/premium_dock.dart` |
| Phone dock in workspaces | Always highlighted **More**, even when the workspace was opened from Home. | Keeps the tab the workspace was opened from. | `lib/features/home/home_screen.dart` |
| Recent | Heading wrapped to two lines; rows showed empty checkboxes instead of file types. | Clear history is an icon button (same tooltip and confirmation). Rows show their file type until a selection starts. | `lib/features/home/recent_page.dart`, `lib/features/library/library_view.dart` |
| Images Library | Empty-library card shrank to half width. | Full width. | `lib/features/images/images_workspace.dart` |
| Videos list | Play all plus five icons wrapped Select onto its own line on 360–400 dp phones. | Below 440 dp, Play all is an icon-only filled button (same tooltip); tap targets stay 48 dp. | `lib/features/video/presentation/video_list_view.dart` |
| Video player | Skip buttons always showed a plain replay arrow and "10", whatever the setting. | Show 5, 10 or 30 when set; a plain arrow otherwise. | `lib/features/video/presentation/video_player_screen.dart` |
| Explore (Audio, Videos, Documents) | Top-level folder icons guessed SD card from the volume name; Documents always showed an SD card. | Use the shared `storageOf` classification, as the Folders tabs do. | the three workspace files |

### Example: control and data flow (immersive viewer)

Tapping *Beach.jpg* in Recent routes it to `ImageViewerScreen`. The screen first shows the photo with its title, the line "JPEG · 4032 × 3024 · 3.3 MiB" and the control pill. A single tap on the photo reaches the canvas `GestureDetector`. After the double-tap window ends, `onTap` calls `_toggleExpanded`, which flips `_expanded`. The `AnimatedSwitcher`s fade the bar, the line and the pill out over 180 ms. That fade is instant when the system asks for reduced motion. The canvas is laid out full-screen behind the bars (`extendBodyBehindAppBar`), so the picture neither moves nor resizes, and its zoom and rotation are kept. Back, or another tap, brings the controls back.

## Tests

- `image_viewer_test`: Expand hides the controls; a single tap hides the bar and controls, keeps the canvas rectangle and the rotation, and a second tap restores them; Fit to screen is now an icon button.
- `widget_test`: **the dock sits above a tall system navigation bar** (48 dp inset, no overflow, labels above the inset).
- `documents_test`: the dock keeps Home selected inside Documents opened from Home.
- `physical_ux_test`: **Recent rows show their file type until selecting**; Clear history found by tooltip.
- `video_test`: skip icons for 10, 30 and other values.

## Verification

- **Fedora test computer, 2026-12-03, at commit `686c7cd`** (Flutter 3.50.0 / Dart 3.14.0; every tracked `.dart` file under `lib/` and `test/` confirmed identical to the commit): `flutter analyze` — no issues; `flutter test` — **all 336 passed, 16 skipped**.
- **Visual:** scratch screenshots of the image viewer (normal and immersive), Home (light and dark), Browse, Recent, Documents (Library, Explore, Folders), Videos, Images and Audio. Each fix was checked in a new screenshot after the change.
- **Not run:** phone checks (no device connected) and Linux native build. To confirm on a phone: viewer tap-to-hide feel and the blurred backdrop's cost on a large photo, the dock on a phone with 3-button navigation, and Recent selection.
