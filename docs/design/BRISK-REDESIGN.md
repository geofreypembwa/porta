# BRISK redesign

## Checkout reviewed

The starting working tree was clean at `3935f04`, after the video resume and replay fixes. Recent commits also include Audio store rollback and track-detail work and the Documents workspace. The redesign builds on those workspaces and their existing viewers and stores.

The supplied `Porta_Brisk_Redesign (3).html` served as the visual reference. The four bundled WebP images are its gateway, photo, video, and audio artwork. The Flutter app stays offline and uses its own routes, native pickers, settings, libraries, and playback state. Prototype demo records and browser interactions remain in the reference.

## Flutter design

- The shared theme uses the reference charcoal, parchment, ember, moss and clay palette. Existing Inter and Plus Jakarta Sans assets supply interface and display type. Android's launch mark and background use matching colors.
- Home starts with the gateway artwork and native open-file action. Artwork cards open the existing Audio, Video and Documents workspaces or the Images collection. Recent, Favorites, collections and storage show actual PORTA state.
- Continue cards appear for a saved reading position, a saved video position or an active listening session. They use the existing reader, player and resume logic. The cards scroll horizontally on phones.
- Desktop has a grouped sidebar. Mobile keeps Home, Browse, Recent and More, with Settings also reachable from the Home header. Global search and the desktop keyboard shortcut use the existing search route.
- Settings uses grouped panels and links to the existing workspace settings. Welcome and the Audio, Video and Documents library headers use the supplied artwork. Existing viewer controls inherit the palette and typography. The playlist toolbar wraps on narrow screens.

## Scope

The redesign covers the shell and the shared presentation layers above. Existing specialized viewer layouts and decoder behavior remain in place. Physical-device playback and the existing release gates are tracked in [Release readiness](RELEASE-READINESS.md).

## Verification on 2 December 2026

- Dart formatting and Flutter static analysis passed. The full offline widget and unit suite passed 277 tests and skipped 15 opt-in native tests. The suite covered the updated shell and the existing viewer and workspace flows.
- Captured and inspected Flutter render previews at 390 × 844 in light mode and 1280 × 900 in dark mode with the bundled fonts and icons loaded. The preview's recent document is sample data created by the capture harness.
- The Linux profile build launched with networking disabled and registered the native media library. GTK reported a cursor-theme message and ATK reported an accessibility bridge assertion during launch. The app continued running until the ten-second smoke-test timeout. The build used temporary copies of the Fedora media libraries to replace an unavailable local build cache.
- The signed Android debug APK built successfully and passed the static APK ZIP alignment check. The test emulator reported insufficient internal storage during the in-place update. Its data was preserved. The same APK subsequently installed and ran on the physical phone below.
- Debug APK SHA-256 `8527dab4d8dd8ab5dea240fd05d5bff26947b48df613c1978abf91479196b43a`.

### Physical Android smoke test

- Sharp AQUOS R7 (A202SH), Android 14, API 34. Verified the APK checksum, updated the package with `adb install -r`, and cold-launched PORTA using `adb shell am start -W -n com.brisk.porta/.MainActivity` (following the Phase 1 identifier migration from `com.example.porta`).
- Used Android UI Automator and touch input to check Home, Browse, Recent, and More → Settings. In Appearance, Light and Dark both became selected and rendered the parchment and charcoal backgrounds respectively. Restored the original Follow system setting.
- Copied four repo fixtures into Downloads under `PORTA-BRISK-check`. The Downloads provider listed the files after a media scan. Selected them via Android's system picker. The PNG rendered and zoomed from 100% to 150%. The PDF displayed both fixture pages and reported page 1 of 2 at the top. The text viewer rendered the three sample lines.
- Opening the truncated PNG from Browse showed “The file does not match a supported image signature.” Backing out of the picker returned to Browse without opening another file. Returned to Home for developer review. The PORTA process log contained zero fatal exception, Flutter framework exception, or layout overflow markers during the smoke run.
- No source changes were needed after this phone test. First-run onboarding, physical-device media playback, and Android 16 KiB runtime behavior were outside this smoke test. The debug APK and its static alignment check do not close release gates.

## Library layout follow-up

- Home no longer keeps a last-file information card under the hero. Unsupported selections show a message with a Details action on Home. Recent and the viewer information buttons still provide file context.
- Images, Videos, Audio, and Documents share the same library toolbar, artwork placement, section and collection rows, and Explore navigation. The desktop sidebar and the mobile Home, Browse, Recent, and More bar stay available on workspace screens. Search works within each library and supports Ctrl+K.
- Folders tabs use each library’s available files. *(Superseded 2026-12-03, see [Library consistency](../milestones/phase-2-library-consistency.md): every Folders tab now lists the folders that hold media, grouped under Internal storage, SD card and Other locations, and a folder opens as a list inside Library instead of in Explore.)* Documents adds a resume card from the most recent saved reading position, and folder search uses the live tree to include descendants.
- Images combines the local saved library with pages from the Android index when available. It supports Favorites, format search, folder navigation, sorting, selection and list/grid views. Thumbnail reads use PORTA’s file access layer and stop at 2 MiB per encoded image or 16 megapixels. Decoded previews are limited to 320 pixels on their longest side. Large or unreadable images show an icon and still open through the normal viewer when supported.
- The HTML is the reference for the library layout. Empty states and counts come from actual files, grants, and saved positions. Dedicated viewers and Android system dialogs use their own controls.

### Verification at the follow-up commit

- Formatting and Flutter analysis passed. All three new library-layout tests passed, and a separate fixture check decoded a real PNG thumbnail. Checked Flutter render captures for all four phone layouts and the desktop Documents library.
- The full offline suite finished with 279 passing, 15 skipped and one failing test. The Audio rotation stress test could not locate the Back control after rotating. The failure remains open for the next pass.
- The final Linux debug build launched with networking disabled. The Android debug APK built and passed signature and static ZIP alignment checks. The phone was disconnected during this round, so the new layout was not installed or tested on it.

### Rotation follow-up

- The previous Audio stress log showed that the test tried to tap a track obscured by the surrounding controls, then looked for Back on the wrong screen. The test now scrolls the track into view and confirms that it starts before rotating. It checks that the workspace and player instances survive crossing the sidebar breakpoint in both directions, and that Back returns Home while playback continues.
- The workspace shell keeps the same widget structure across the sidebar breakpoint. The sidebar and bottom navigation appear conditionally around the mounted workspace, preserving its state.
- Dart formatting and Flutter analysis passed. The targeted Audio rotation test passed, and the full offline suite finished with 280 passing and 15 opt-in native tests skipped.
- The Linux debug build launched with networking disabled, registered the media library, and kept running until the ten-second smoke-test timeout. The existing GTK cursor-theme and ATK accessibility bridge messages were observed.
- The Android debug APK built and passed signature and static ZIP alignment checks. SHA-256 `d5eaba2acd4f89ab92879453fd34fbba681f5a5dcaa31e1c8e777c6d1e69ce39`. ADB showed no connected device, so installation and physical rotation remain unverified for this build.

### Phase 1 cleanup and `com.brisk.porta` verification

- Migrated the application/bundle ID to `com.brisk.porta`, extracted shared `ScrollCollapseTracker` and `dockVisibilityForScroll` helpers, isolated `_LibraryDockShell` per-route dock state, and added a Back-restoration widget test (`widget_test.dart`).
- Formatting (`164 files`), `flutter analyze --no-pub`, and the offline suite (**312 passed**, 15 opt-in native tests skipped, **0 warnings**) passed.
- Installed and verified `com.brisk.porta` on Sharp AQUOS R7 (`A202SH`, Android 14 API 34): cold launch into Welcome, onboarding to Home, Browse, Documents workspace, Back navigation, and clean `logcat` with zero framework or runtime exceptions. Linux native build was blocked on this host due to missing `mpv` development headers (`mpv.pc`).
