# Phase 2 Milestone 2 — Audio Experience UI Upgrade

**Status:** Code for Stages A–D written and documented (Stage E); **not analyzed, not tested, not built, not launched** (see Verification).
**Scope:** Audio tab, persistent mini-player, Now Playing, Queue and bottom navigation working as one experience, without changing the playback engine, library data or the dark warm-amber identity.

---

## Confirmed requirements (from the user's brief, 2026-12-03)

- Dock (Home, Browse, Recent, More) anchored at the root; mini-player as a persistent layer directly above it; no jumping, overlapping or resizing when switching tabs or opening Audio.
- Audio tab: sequential scroll-linked hiding (title/count banner → category tabs → chips and secondary controls → dock → mini-player), reversed on scroll up.
- Mini-player expands into Now Playing with a shared-element transition; drag down (≈25% of screen height or a strong flick) or the chevron collapses it.
- Now Playing: top bar (chevron, title, Queue, overflow), artwork, title, artist, favorite, progress with elapsed/total, and Shuffle · Previous · Play/Pause · Next · Repeat. The secondary control grid is removed.
- Overflow: Equalizer, Playback speed (shows the current speed), Sleep timer, Bookmarks, Lyrics, Track information, each wired to the existing feature.
- Queue as a slide-up sheet: pinned current track with play/pause, Up Next list, drag handles, current-track highlight, drag-down to dismiss.
- One `AudioController`; playback continues across tabs and sheets.

## Proposed decisions (approved with the stage plan)

- Overflow also keeps **Add to playlist** and **Stop and close player**, so no existing function disappears.
- Skip back/forward buttons stay only for long-form tracks (10 minutes or more); music shows exactly the five transport controls.
- The wide-screen (≥ 1100 px) Now Playing pane stays.
- The video mini-player stays in the same bottom layer, above the audio mini-player.
- Queue sheet: drag handles reorder; the sheet header and grab handle dismiss.
- Two earlier records in [AUDIO-DESIGN.md](../design/AUDIO-DESIGN.md) are reversed by the brief: the header/tabs/mini-player "never move" rule (updated in Stages A and B) and "swipe-down to collapse Now Playing is not enabled" (updated in Stage C).
- Engineering decision (Stage C): Flutter forbids a `Hero` inside another `Hero`, and the mini-player already sits inside the bottom layer's `Hero`. The "shared-element" expansion is therefore a container transform: Now Playing is laid out once at full size and revealed from the tapped mini-player's rectangle, so artwork, title and controls rise from the mini-player into place. Individual elements do not fly separately.
- Engineering decision (Stage B): the list's own Play all / Sort / Filter row stays a floating sliver; it leaves with the list's first scrolled pixels, at the same time as the bottom layer starts to slide.

## Stages

| Stage | Content | State |
| --- | --- | --- |
| Baseline | `flutter pub get`, `flutter analyze`, `flutter test` on the fresh clone | **Blocked** — see Verification |
| A | Shared bottom chrome layer (video mini-player, audio mini-player, dock) with scroll-linked hiding | Code written, unverified |
| B | Audio tab sequential scroll-linked hiding | Code written, unverified |
| C | Now Playing redesign, overflow menu, shared-element expand, drag-to-collapse | Code written, unverified |
| D | Queue slide-up sheet | Code written, unverified |
| E | Verification, design docs and screen matrix | Docs updated; verification blocked |

---

## Stage A — Shared bottom chrome

### Problem found

- Home, Browse, Recent and More drew the mini-players and dock in Home's `Scaffold.bottomNavigationBar` ([home_screen.dart](../../lib/features/home/home_screen.dart)).
- Library workspaces were separate routes inside `_LibraryDockShell`, which drew a second dock, while Audio and Video drew their own mini-player in their own scaffolds. Two independently built copies, animated with the page transition.
- The dock hid by animating its height between 94 and 0 (`AnimatedSize`), a binary show/hide that re-laid out the page on each animation frame instead of following the finger.

### What changed

- **[bottom_chrome.dart](../../lib/shared/bottom_chrome.dart)** (new):
  - `BottomChromeController` holds one `hidden` value from 0 (shown) to 1 (hidden). During a user drag or the fling that follows, `hidden += scrollDelta / 120`; when scrolling stops it settles on the nearer end in 180 ms. Reaching the top of a list shows it. Programmatic scrolls, overscroll and lists that scroll less than 96 px never start hiding. Reduced motion switches between the two ends without intermediate positions.
  - `BottomChromeScope` owns that controller above every route (`MaterialApp.builder` in [porta_app.dart](../../lib/app/porta_app.dart)).
  - `BottomChromeSlide` moves the layer down with `FractionalTranslation` and gives its height back with `Align(heightFactor)` inside a `ClipRect`; its tree has the same shape at every value, so the mini-players (including the video surface) are never remounted. Above half-hidden it ignores taps; fully hidden it is excluded from semantics.
  - `BottomChromeHost` marks a workspace whose shell already shows the layer.
- **[porta_bottom_chrome.dart](../../lib/features/home/porta_bottom_chrome.dart)** (new): `PortaBottomChrome` = video mini-player, audio mini-player, dock. On phones it carries one `Hero` tag, so opening or closing a workspace flies the layer between identical positions and it stays still instead of moving with the page.
- **[premium_dock.dart](../../lib/features/home/premium_dock.dart):** the dock is now only the bar at a fixed 94 px; `visible`, its `AnimatedSize`/`AnimatedOpacity` and `dockVisibilityForScroll` were removed.
- **[home_screen.dart](../../lib/features/home/home_screen.dart):** Home and `_LibraryDockShell` build `PortaBottomChrome`. Home tab keeps the chrome in place; Browse, Recent, More and every phone workspace (Audio, Videos, Images, Documents) pass their scrolls to the controller. Switching tabs, Back between tabs, opening a workspace and leaving one show the chrome.
- **[audio_workspace.dart](../../lib/features/audio/presentation/audio_workspace.dart), [video_workspace.dart](../../lib/features/video/presentation/video_workspace.dart):** leave out their own mini-player when `BottomChromeHost.hosted`.

### Behaviour changes to confirm on device

- On phones, Videos, Images and Documents now show the audio and video mini-players above the dock (previously Videos showed only the video mini-player, Images and Documents none). This follows the brief's "persistent layer" rule.
- In Audio, the mini-player now slides away with the dock while scrolling (brief section 2). The header/tab hiding is still the earlier binary rule until Stage B.
- Desktop (≥ 840 px) is unchanged: no dock, no hiding, workspaces keep their own mini-players.

### Example: control and data flow

Scrolling the Browse tab down 60 px: the `NotificationListener` in `HomeScreen.build` calls `_handleDockScroll` → `BottomChromeController.handleScroll` adds 60 / 120 = 0.5 to `hidden` → `BottomChromeSlide` (listening to the controller) translates the layer by half its height and shrinks its slot by half → `Scaffold` gives that height to the page. On release, `UserScrollNotification(idle)` settles `hidden` to 1 (≥ 0.5) over 180 ms.

### Tests

- [widget_test.dart](../../test/widget_test.dart): the two dock tests now read the controller through `chromeHidden(tester)` instead of `PremiumDock.visible`; a new test drags part way, checks an intermediate value while the finger is down, and checks it settles at 0 or 1.

---

## Stage B — Audio sequential scroll hiding

- **[collapsing_header.dart](../../lib/shared/collapsing_header.dart)** (new):
  - `CollapsingHeaderController` stores how many pixels of the header are hidden (0 to its measured height) and settles a part-hidden header on the nearer end in 180 ms.
  - `CollapsingHeader` lays its child out once at natural height and shows only its lower part, so the top disappears first. A custom render box: relayout and clip per frame, no rebuild.
  - `CollapsingHeaderPhysics` wraps the platform physics for every vertical list below the header (installed with `ScrollConfiguration`). In `applyPhysicsToUserOffset` a drag down the list is spent on the header first and the rest goes to the list; a drag up is spent on the bottom chrome (`BottomChromeController.revealBy`), then the header, then the list. Horizontal scrolling and overscroll pass through.
- **[audio_workspace.dart](../../lib/features/audio/presentation/audio_workspace.dart):** Player wraps the banner, tabs, chips and status line in `CollapsingHeader` and the `TabBarView` in the physics. Switching Player/Explore or an external Explore jump shows the header again. Explore keeps the earlier binary collapse.

**Example flow:** at the top of Tracks, the finger moves up 50 px → `TrackListView`'s scroll position asks the physics → `header._consume(-50)` hides 50 px and returns 0 → the list does not move and no scroll notification is sent, so the bottom chrome stays → `_RenderCollapsingHeader` relayouts 50 px shorter, and the list's viewport grows by the same 50 px, so the rows stay under the finger. When the header is fully hidden, the next pixels scroll the list, its notifications reach `_LibraryDockShell`, and the chrome slides away.

## Stage C — Now Playing

- **[now_playing_screen.dart](../../lib/features/audio/presentation/now_playing_screen.dart):**
  - `NowPlayingRoute` replaces the slide-and-fade `PageRouteBuilder`. `openNowPlaying(context, from: rect)` grows the page out of the mini-player's global rectangle (the mini-player passes `globalRectOf(context)`), with a 16 → 0 corner radius and the page fading in over the first 45%.
  - `_CollapseDrag`: a vertical drag anywhere drives the route's own animation controller one-to-one (`navigator.didStartUserGesture`). Release collapses when the page moved more than 25% of the screen height or the flick exceeds 700 px/s down; otherwise it springs back in 220 ms. If the content can scroll, it keeps the drag until it is at its top, and the overscroll then moves the page.
  - The tool grid (`_extras`, `_Tool`) is removed. The More menu lists Equalizer (On/Off), Playback speed (current), Sleep timer (state), Bookmarks, Lyrics, Track information, then Add to playlist and Stop and close player. Each opens the existing sheet or screen. "File information" is now "Track information".
  - A sleep timer that is running, or a speed other than 1.0×, shows as a chip under the controls, so that state stays visible without the grid.
  - The wide-screen pane gets a Queue and More row, since it has no app bar; its Stop does not pop the Audio workspace.
- **[mini_player.dart](../../lib/features/audio/presentation/mini_player.dart):** passes its rectangle to `openNowPlaying`.

## Stage D — Queue sheet

- **[queue_screen.dart](../../lib/features/audio/presentation/queue_screen.dart):** `openQueue` shows a modal bottom sheet (88% height, grab handle, drag to dismiss) with `QueueSheet` in place of the old full-screen `QueueScreen`. A pinned header shows the playing track with its own play/pause; "Up next" shows Track N of M, Shuffle and the queue menu (Save as playlist, Clear upcoming, Clear queue). Rows keep tap-to-jump, swipe or ✕ to remove and handle-drag reorder; the playing row is bold with a playing/paused icon over its artwork. Dragging the header or handle closes the sheet; the list keeps its own scroll and the handles reorder.

## Tests added or changed (Stages B–D, not run)

- [collapsing_header_test.dart](../../test/collapsing_header_test.dart) (new): the header hides top first while the list stays at offset 0, the list scrolls once the header is gone, and a drag down reveals the header before the list moves.
- [audio_workspace_test.dart](../../test/audio_workspace_test.dart): five controls and no grid; the More menu's seven entries and "1.0×"; a short drag springs back and a 40% drag collapses with playback continuing; the Queue sheet shows Up next, Track 1 of 2, two handles, pinned play/pause, and closes when dragged down. The sleep-timer test now goes through More.
- [audio_stress_test.dart](../../test/audio_stress_test.dart): Lyrics and Sleep timer through More, "Track information", and the Queue sheet closed by tapping above it instead of Back.

---

## Verification

| Check | Result |
| --- | --- |
| `flutter pub get` | **Failed** on this Windows machine: the project requires Dart `^3.14.0` / Flutter `>=3.50.0` (`pubspec.yaml`, `pubspec.lock`, from commit `4231695`); installed is Flutter 3.47.9 / Dart 3.13.7. Upgrade was declined for now. |
| Static analysis | **Passed with a workaround** (2026-12-03): `flutter analyze --no-pub lib test` reported no issues in a scratch copy outside the repository, with `sdk: ^3.13.0`, `pdfrx` removed and `PdfScreen` stubbed so Flutter 3.47.9 can resolve packages. PDF code was not analyzed. |
| Automated tests | **Partial, scratch copy only.** Before this change set: +317 ~16 -3 (full suite, PDF tests removed). The three failures were fixed (Hero shuttle overflow in the bottom chrome, a stress test tapping tabs while the header was hidden, and a Windows path in the M3U test). After the Library/Explore and Now Playing theme changes, the seven affected files (`audio_workspace`, `audio_stress`, `phase2_features`, `brisk_libraries`, `audio_remediation`, `widget`, `collapsing_header`) **passed** (55 tests; the new colour test passed on a re-run after its hang was fixed). The full suite was not re-run. Running tests on Windows also needs the Visual Studio C++ tools (the `pdfium_dart` native-assets hook). |
| Build / launch / interactive | **Not run.** |

### Remaining work

- Run `flutter pub get`, `dart format lib test`, `flutter analyze --no-pub` and `flutter test --no-pub` on a machine with Flutter ≥ 3.50 and record results here.
- On a phone (brief section 9):
  - Switch repeatedly between Home, Browse, Recent, More and the workspaces; the bottom layer must not move during route transitions and must slide with the scroll. The video mini-player keeps its picture while the layer slides and while a workspace opens.
  - Audio: header hides banner → tabs → chips, then the list scrolls and the layer slides; scrolling up reverses. Try each Player tab, short lists, and large text.
  - Now Playing: tap the mini-player (growth from the bar), chevron, Back, short drag (springs back), 25% drag and flick (collapse), drag starting on the artwork and on the seek bar, with Android gesture navigation on.
  - Every More entry; sleep and speed chips; long titles; TalkBack labels.
  - Queue: open, scroll, reorder by handle, swipe and ✕ remove, header drag to close, Clear queue.
  - Existing playback, background playback, notification controls and library features unchanged.

## Follow-up (2026-12-03)

- Audio opens on Library from Home; Back in Explore goes up a folder, then to Library, and only Back in Library leaves Audio. A hidden Explore no longer catches Back.
- Now Playing takes its colours from the artwork, or a random cool colour without one (`now_playing_theme.dart`).
- Needs on the test machine: full `flutter analyze`, `flutter test`, and a device check of artwork colours and contrast.
- Now Playing redesigned after the flagship prototype (`now_playing_backdrop.dart`, bottom row with Equalizer, lyric line and Queue). Scrolling now hides only the dock; mini-players stay at the bottom.
- Library Folders grouped by storage (Internal storage, SD card, Other locations); folders open inside Library instead of Explore.
- Verification for these three changes (2026-12-03, scratch copy, PDF stubbed): `flutter analyze --no-pub lib test` clean; `audio_workspace`, `audio_stress`, `audio_domain`, `widget`, `brisk_libraries`, `audio_remediation`, `collapsing_header` and `phase2_features` tests pass. Full suite, build and phone checks not run.
- **Full verification on the Fedora test computer (2026-12-03, commit `1b8b247`, Flutter 3.50.0 / Dart 3.14.0, fresh clone):** `flutter analyze` — no issues (PDF code included); `flutter test` — **all 331 passed, 16 skipped**. Linux build, launch and phone checks not run yet.
