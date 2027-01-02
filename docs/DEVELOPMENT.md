# Development

Setting up the tools, running and checking PORTA, and keeping the documents up to date.

## Fedora and VS Code

Open the PORTA checkout in VS Code with the Dart and Flutter extensions. Flutter supplies the Dart SDK; Android Studio supports Android SDK and AVD management and provides the JDK.

- **Android:** Requires the Android SDK, accepted licenses, JDK 17+, and a physical device or emulator. The project pins Gradle 9.5.0 with Android Gradle Plugin 9.3.1 (`android/gradlew` is executable and wrapper verification hashes are tracked).
- **Linux desktop:** Requires Clang, CMake, Ninja, pkg-config, GTK development headers, and `libmpv` runtime/development libraries (`mpv-devel` on Fedora, which brings `mpv-libs`) for `media_kit` media playback.
- **Windows / macOS / iOS:** Native runners (`com.brisk.porta`) are retained and require their respective host toolchains (Visual Studio C++ tools on Windows, Xcode on macOS).

See [Flutter platform setup](https://docs.flutter.dev/platform-integration) for OS package prerequisites.

## Common Commands

| Command | Purpose |
| --- | --- |
| `flutter doctor -v` | Verify Flutter, Android SDK, Java, and Linux toolchains. |
| `flutter pub get` | Resolve dependencies against `pubspec.lock`. |
| `flutter devices` | List connected physical devices, emulators, and desktop targets. |
| `flutter emulators --launch Pixel_7_Pro_API_35` | Boot the local Android emulator when no phone is attached. |
| `flutter run -d <device-id>` | Build and run interactively on Android or Linux (`-d linux`). |
| `flutter build apk --debug` | Build `build/app/outputs/flutter-apk/app-debug.apk` (`com.brisk.porta`). |

## Running PORTA on a device

1. Select a connected Android phone, emulator, or `linux` desktop target.
2. Run `flutter run -d <target>` (or press **F5** in VS Code).
3. On first launch, tap **Get started** on the Welcome screen.
4. Use **Open a file** (or copy samples from [test/fixtures/](../test/fixtures) into **Downloads** on Android) to test viewers and reopen items from **Recent**.

> **Emulator video diagnostic:** On some Android emulators, the default video surface can stay black while audio advances. Passing `--dart-define=PORTA_ANDROID_MEDIACODEC=true` enables the diagnostic MediaCodec fallback for testing.

## The Linux launcher entry

The window takes its icon from the bundle. To list PORTA among the desktop's applications, copy from the bundle's `data` folder (and put the program's full path in `Exec`):

```sh
install -Dm644 data/com.brisk.porta.png ~/.local/share/icons/hicolor/256x256/apps/com.brisk.porta.png
install -Dm644 data/com.brisk.porta.svg ~/.local/share/icons/hicolor/scalable/apps/com.brisk.porta.svg
install -Dm644 data/com.brisk.porta.desktop ~/.local/share/applications/com.brisk.porta.desktop
update-desktop-database ~/.local/share/applications
```

The entry lists the file types PORTA opens, so it appears under **Open with**;
`porta <file>` opens a file from a terminal.

## Linux and Windows

Compared with Android on 2027-01-01. **Seen** means tried in the running Linux app in a private, invisible display; **code** means read in the source only. Nothing has been built or run on Windows.

| Feature | Linux | Windows (expected, from code) |
| --- | --- | --- |
| Libraries for images, videos, audio, documents | Works from folders you choose; no device-wide scan (seen) | Same. Hidden folders, Kids view folders and folder names in Videos understand `\` too (tests on Linux only) |
| Video and audio playback | Works (video seen); needs the system's `libmpv.so.2` | Works; `libmpv` is bundled by `media_kit` |
| Video thumbnails and covers | Works (seen; was blank until 2027-01-01) | Same code; not run |
| Hold or Space preview | Works for videos and documents (seen) | Same code; not run |
| PDF, text, CSV, JSON, HTML, image viewers | Works (seen for PDF, text, images) | Expected |
| HEIC, AVIF and other picture formats | Being added separately | Same |
| Open with, `porta <file>` | Works; one copy runs and later launches hand it the file (seen) | Argument handled; registering file types needs an installer or MSIX, and one-copy is not built |
| Right-click menus | Videos, songs, documents, Browse (documents seen); not yet Images and Gallery | Same |
| Large text | Sidebar, video grid and video sections adjust (seen at 200%) | Same |
| Rename, copy, move, bin, delete | The code allows it; only "Copy to" was seen in a menu | Not run |
| Drag a video onto the window | Never tried with a real mouse | Same |
| File chooser | Never driven | Same |
| Background playback | Keeps playing when minimised (code) | Same |
| Media keys and lock-screen controls | Works over MPRIS (driven over D-Bus; no real keyboard or desktop panel tried) | **Missing** (needs a package for system media controls) |
| In-app updates | Update check shows the version and a link to copy (code; not tried online) | Same |
| Share, print | **Missing** (Android only) | **Missing** |
| Make a PDF, compress a PDF, trim a video | **Missing** (Android only) | **Missing** |
| Preview picture while seeking | **Missing** (Android only) | **Missing** |
| Haven | Encrypted, with PIN and recovery code (seen with a stand-in keyring) | **Missing** |
| Picture-in-picture | Not planned; the floating mini player covers it | Same |
| Wallpaper, brightness and volume swipes, permissions | Android only by nature | Same |

Known problems seen or found on Linux:

- One `Atk-CRITICAL` line prints at start. PORTA's code makes no accessibility calls of its own; it comes from the toolkit layer.
- Gallery starts empty on a computer: there is no camera folder, only folders you add.
- With no sound device at all, a song shows as playing while nothing plays.

### Linux packaging and release

- **Format: a `tar.gz` first** (`PORTA-<version>-linux-x64.tar.gz`, about 23 MB) with `SHA256SUMS-linux.txt` and [a README](../linux/README.txt) on what it needs: GTK 3 and `libmpv` (`mpv-libs` on Fedora, `libmpv2` on Ubuntu). AppImage would have to carry `libmpv` and its many libraries, with their licences. Flatpak on Flathub comes later (updates and `libmpv` included) and needs file access opened up.
- **`release.yml`:** the `linux` job runs after the Android job, on the same tag, and only adds files to that release. It has not run yet. Build on `ubuntu-24.04`, not older: 22.04 links `libmpv.so.1`, which current distributions do not have. If it fails, the Android release is already published; re-run that job alone.
- **Updates:** check, then download yourself. A Flatpak would update through Flathub, with PORTA's own check hidden there.

### Windows (0.0.7 work in progress)

- **Build:** Flutter cannot build Windows programs on Linux. `.github/workflows/windows.yml` builds on a GitHub Actions `windows-latest` runner; try its output in the owner's Windows VM. Building inside the VM instead needs Flutter and Visual Studio Build Tools, several GB.
- **Packaging:** a portable ZIP first; then an installer (for file types and a Start menu entry) or MSIX for the Microsoft Store.
- **Signing:** unsigned downloads show a SmartScreen warning. Options, checked 2027-01-01 by web search and to be confirmed before relying on them: the [Microsoft Store](https://developer.microsoft.com/en-us/store/register) (registration reported free for individuals; Microsoft signs Store apps); [SignPath Foundation](https://signpath.org/terms) (free for open-source projects, by application, releases must be built by CI); [Azure Artifact Signing](https://azure.microsoft.com/en-us/pricing/details/artifact-signing/) (paid monthly; reported closed to individuals outside the US and Canada). A bought certificate is a yearly cost.
- **Updates:** check and link, as on Linux; the Store updates by itself.
- **Current work:** one-copy launch and handing later file opens to the running app are implemented in the working tree; Windows-only reserved names are rejected. The workflow now checks file operations as well as paths. None has run on Windows yet.
- **Our video library:** `.github/workflows/libmpv-windows.yml` can build libmpv from the pinned public recipe and package the matching source. It has not run; publishing its prerelease is an explicit workflow input. `windows.yml` can select that build only after it exists.
- **Next:** run the Windows build and tests, try the ZIP in the owner's VM, then complete playback, file-action, accessibility and installer checks. This work does not hold the Android 0.0.6 release.

### Trying the Windows build

`.github/workflows/windows.yml` builds `PORTA-<version>-windows-x64.zip` with Microsoft's C++ runtime inside, then runs the folder path and file-operation tests on Windows. It runs after a push that changes `windows/` or the workflow, and from the Actions tab ("Windows build"). The changed workflow has not run. **The ZIP is not uploaded** until the licence question below is settled, so a run only shows whether PORTA builds and packs.

**Needed:** a push or workflow dispatch; a 64-bit Windows 10 or 11 VM; the ZIP in it, which means either the upload step back (after the licence question) or a build inside the VM with Flutter and Visual Studio Build Tools (several GB).

**To try**, with made-up files only:

1. It starts from the unpacked folder; what SmartScreen says.
2. Add folders for videos, music, images and documents. Folder names; hide a folder; Kids view.
3. Video and audio play, with sound; thumbnails and covers.
4. Images, PDF, text, CSV, HTML, EPUB and Office files open.
5. Rename, copy, move, bin, restore and delete, also on a second drive or shared folder.
6. Drag a video onto the window; `porta.exe <file>`; "Open with".
7. The update check and its link; an online feature switched on, then off.
8. Resizing, display scaling at 150% and 200%, the keyboard alone.

**Open before anyone else gets the ZIP:** its bundled `libmpv` is not the Android one. `media_kit_libs_windows_video` 1.0.11 downloads `mpv-dev-x86_64-20230924-git-652a1dd.7z` from media-kit/libmpv-win32-video-build. Checked on 2027-01-02 by downloading it (with the owner’s yes) and reading `libmpv-2.dll` without running it:

- **An LGPL build by its own record.** The archive’s MD5 is the one the package pins; the DLL’s SHA-256 starts `d5f0694b`. Inside: mpv v0.36.0-403-g652a1dd907 with `-Dgpl=false`, FFmpeg n6.0 with `--disable-gpl --disable-nonfree --enable-version3`, and every `libav*` part reports LGPL 3 or later. No GPL-only library was found.
- **Its source is still not published.** The release tag holds only a version file, and neither recipe repository keeps the state that built it; [media-kit issue 1460](https://github.com/media-kit/media-kit/issues/1460) asks for it and has no maintainer answer. The LGPL needs that source offered. Either wait for it, or build `libmpv` from media-kit’s current public LGPL recipe and publish that source.
- The licences page names this build, and ANGLE with the files that come with it. It lists the libraries built into `libmpv` by name only, without each one’s own copyright notice (as for Android).

Until PORTA's own libmpv workflow has built and published its library and matching source, `windows.yml` uploads no ZIP.

## Working on a feature

1. Read [AGENTS.md](../AGENTS.md), [Progress](PROGRESS.md), and [Roadmap](PRODUCT.md#roadmap) to confirm scope and constraints.
2. Inspect the relevant feature module and its design document (`docs/AUDIO.md`, `VIDEO.md`, `DOCUMENTS.md` or `IMAGES.md`) before modifying code.
3. Keep changes small and focused; reuse shared helpers (`lib/shared/`, `lib/features/media/`, `lib/features/files/`) rather than duplicating UI or state logic.
4. Run formatting, static analysis, and automated tests after edits, and distinguish automated test results from native builds and device checks.
5. Check `git status` and `git diff` before staging or committing; keep secrets, signing material, and disposable caches out of Git.

## Words and languages

PORTA is in English only. The base for more languages is Flutter's localization; so far only the main Settings page (`settings_screen.dart`) and the theme names use it. Everything else is still written into the code, and stays that way until the owner asks for a language.

**Add a string:**

1. Add it to `lib/l10n/app_en.arb` with an `@key` entry that says where it is shown. For a value inside a sentence, use `{name}` and list it under `placeholders` (see `themeSummary`).
2. Run `flutter gen-l10n` (`flutter pub get`, build, run and test do it too) and commit the regenerated `app_localizations*.dart`.
3. Read it as `context.strings.yourKey` (`lib/shared/strings.dart`). Do not edit the generated files.

**Add a language:** copy `app_en.arb` to `app_<code>.arb` (`app_sw.arb` for Swahili), translate the values, keep the keys and placeholders, and run `flutter gen-l10n`. The app then offers it by the device's language; `material_ui` translates its own buttons and dialogs. Before shipping one, also decide: a language choice in Settings, the words still written into the code, Settings search (its labels are in `settings_search_screen.dart`) and fonts for the script. [Product](PRODUCT.md#themes-and-languages) has the larger plan.

## Several sessions at once

More than one assistant (or person) may work on PORTA at the same time, each in its own terminal. They share the files, git and these documents, but not their conversations, so everything a newcomer needs must be written down here and in [Progress](PROGRESS.md).

- **Start:** read [Progress](PROGRESS.md) (Where things stand, Next steps), [AGENTS.md](../AGENTS.md) and the design document for your area. Run `git fetch origin` and `git status -sb` and look at `git log --oneline -10` before editing.
- **One owner per area.** Give each session a separate part of the project and do not edit another session's files: for example `site/` (landing page), `lib/features/audio/`, `lib/features/online/`, `android/`, or `docs/`. Tell a new session its area and whether it may commit.
- **Shared files need care:** `docs/PROGRESS.md`, `CHANGELOG.md`, `pubspec.yaml` and `lib/app/app_info.dart` are touched by every stage. Keep your edit small (one row, one line), re-read the file just before editing, and do not reformat it.
- **Separate working copies are safer than one folder.** `git worktree add ../porta-<topic> -b work/<topic>` gives a session its own files; merge the branch into `main` locally when done and push only `main`. Do not push work branches.
- **One session commits, tests and pushes** at a time. The full suite takes about three minutes and loads the machine; a second one in parallel doubles that. Only one session drives the phone.
- **Never commit** `android/key.properties`, keystores, tokens or `.env` files, or `site/build`, `build/`, `.dart_tool/`. Stage explicit paths.
- **Hand over in writing:** when you stop, add or update a row in [Progress](PROGRESS.md) with what was done, how it was checked and what was not, and say what you were about to do next.

## Verification Commands

```bash
dart format --output=none --set-exit-if-changed lib test tool
flutter analyze
flutter test
```

> **Proxy note:** If `HTTP_PROXY` / `HTTPS_PROXY` is set without `NO_PROXY`, run tests with `NO_PROXY=127.0.0.1,localhost flutter test --no-pub` so `flutter_tester` loopback WebSockets are not sent through the proxy.

## Testing tips

- The full suite takes about three minutes. Run one file while you work, for example `NO_PROXY=127.0.0.1,localhost flutter test --no-pub test/audio_gapless_test.dart`, and the whole suite before a commit.
- Prove a new test can fail: change the code it protects (for example remove a guard), see the test fail, then restore the code.
- Widget tests with a spinning record (landscape Now Playing) never settle: use `pump(Duration)` instead of `pumpAndSettle`. Bottom sheets and popup menus need `pumpAndSettle`, because one short `pump` leaves the route mid-animation and taps hit the barrier.
- Real file work inside `testWidgets` must run in `tester.runAsync`.
- The default widget-test window is 800x600, which counts as landscape. A portrait test must set `tester.view.physicalSize` to 412x915 with `devicePixelRatio = 1` and reset it afterwards.
- Online code is tested with `FakeTransport` in `test/support/fake_online.dart`; no test touches the network. `test/online_boundary_test.dart` fails if network code appears outside `lib/features/online/`, and `test/manifest_test.dart` pins the release permission list.
- The landing page (`site/`) is its own project: run `flutter analyze` and `flutter test` inside `site/`. The app's analysis excludes `site/`.
- Toolchain at the time of writing: Flutter 3.50.0 (stable), Dart ^3.14, Gradle 9.5, Android Gradle Plugin 9.3.1. The owner's machine builds on JDK 25; CI uses Java 21 (Android lint needs 21 or newer).
- `FakePlayer` in `test/support/fake_audio.dart` stands in for the engine; its `properties` map records engine settings such as `af` and `ab-loop-a`.

## Checking on a phone

- The test phone reports 1260x2730 px but has its density overridden, so its real logical size is about 494x1070 dp (1070x494 in landscape), not the usual 412x915. Check `adb devices` first; no phone attached is normal, and then say so instead of claiming a device check.
- Build and install the debug APK (`flutter build apk --debug`, `adb install -r ...`), then use the feature on the device. Android edge-to-edge, notches, rotation and real audio focus only show up there.
- If the phone is personal, only drive PORTA, use files you created yourself, and never delete the owner's files. Pause playback and restore rotation and screen-timeout settings afterwards.

## Releasing

PORTA is shared as a signed APK on GitHub Releases. A release is made by
pushing a version tag; nothing ships from an ordinary push.

### One time: create the release key

Do this yourself and keep the key. **If it is lost or replaced, every user has
to uninstall PORTA (and lose its data) before they can install an update.**

```bash
keytool -genkey -v -keystore porta-release.jks -keyalg RSA -keysize 2048 \
  -validity 10000 -alias porta
```

1. Back up `porta-release.jks` and its passwords in two safe places (for
   example a password manager and an offline drive). Never commit them.
2. In GitHub, Settings, Secrets and variables, Actions, add:
   - `ANDROID_KEYSTORE_BASE64`: the output of `base64 -w 0 porta-release.jks`
   - `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` (`porta`), `ANDROID_KEY_PASSWORD`
3. To build a release on your own computer, create `android/key.properties`
   (git-ignored) with `storeFile=app/release.jks` (copy the key to
   `android/app/release.jks`, also git-ignored), `storePassword`, `keyAlias`
   and `keyPassword`. Without it, a release build is signed with the debug key
   and must never be shared.

### Versions

- The version is `MAJOR.MINOR.PATCH` in `pubspec.yaml` and, identically, `portaVersion` in `lib/app/app_info.dart` (a test fails if they differ). The tag is `v` plus that version.
- It is `0.x` while PORTA is being built. The owner decides when it is the first complete app and calls that `1.0.0`. Until then: `0.0.2`, `0.0.3` for fixes, `0.1.0` for larger steps.
- A published version is never reused. (`1.0.0` was withdrawn once, with the owner's decision, because almost nobody had installed it.)
- Android's build number comes from the GitHub run number of `release.yml`, so it only rises; the workflow also passes it to the app, so About shows the same number (a local build shows the one in `pubspec.yaml`). **Never delete or rename `.github/workflows/release.yml`:** a new workflow starts counting at 1 and Android refuses to install a lower build number over a higher one. Never change the signing key.
- The update check compares version names, so a higher version is what tells users an update exists.

### Every release

1. Write the release's notes in `CHANGELOG.md` under a heading for the new
   version, for example `## [1.1.0] — 2026-12-28` (rename `## [Unreleased]
   when it holds them).
2. Run `tool/release.sh 1.1.0`. It checks that the tree is clean and the
   changelog has that section, then sets `version:` in `pubspec.yaml` (with
   the next build number), `portaVersion` and the local build number in
   `lib/app/app_info.dart`. It runs format, analyze and the full test suite,
   commits, tags `v1.1.0` and pushes `main` and the tag. Only the name
   matters to the workflow; the release build number comes from the CI run.
   The workflow checks the tag against `pubspec.yaml`, checks the changelog,
   runs the checks, builds, confirms the APKs are not debug-signed, and
   creates the release with the notes from that changelog section.
3. **Update test:** install the previous release on a phone that has real
   data, then update to the new release without uninstalling, once from
   inside PORTA (Settings, Online features) from 0.0.3 on. Check that
   playlists, favorites, history and settings are still there.
4. Share the link `https://github.com/geofreypembwa/porta/releases/latest`.

To do the same steps by hand: change `version:` in `pubspec.yaml` and
`portaVersion` and the default build number in `lib/app/app_info.dart`,
commit, then SSH-sign the tag and push: `git tag -s v1.1.0 -m "PORTA 1.1.0" && git push origin main && git push origin v1.1.0`.

### Small updates

From 0.0.2, PORTA can download and install its own updates (Android, and only
when the person turns update checks on). When the daily check is on and finds
a newer release with a build for this phone, PORTA downloads it in the
background; it installs only when the person taps **Install** in Settings →
Online features. The release workflow attaches, for each of the three
releases before it and each phone type, a patch
`PORTA-<new>-<abi>-from-<old>.patch` that rebuilds the new APK from the
installed one, byte for byte. The phone checks the result against the SHA-256
GitHub lists for the full APK, and Android checks the signing key as for any
update. Without a fitting patch the whole APK is offered instead.

- Upgrade Flutter on purpose: change `flutter-version` in `release.yml`
  together with the computer you develop on. A new engine makes that release's
  patch several MB larger.
- Keep the APK file names; the app looks for them.
- To see a patch's size before releasing:
  `dart run tool/make_update_patch.dart old.apk new.apk out.patch`.

### If the release run fails

Read the failing step with `gh run view <id> --log-failed`. Nothing is published until the last step, so a failed run costs only time.

- A wrong secret: set it again, typing the password once and sending it with `printf %s "$PW" | gh secret set NAME -R geofreypembwa/porta` (no trailing newline), then `gh run rerun <id> --failed`. The tag does not move.
- A workflow or code fix: push the fix to `main`, then move the tag (only while no release exists): `git tag -d v1.1.0`, `git push origin :refs/tags/v1.1.0`, `git tag -s v1.1.0 -m "PORTA 1.1.0"`, `git push origin v1.1.0`.
- Lessons from 1.0.0: the job runs on Java 21 (Android lint crashes on 17); the app's `flutter analyze` must not scan `site/` (excluded in `analysis_options.yaml`); runners have several Android build-tools versions, so pick one `apksigner`.

### If a release is bad

Android cannot go back to an older build over a newer one. Delete the bad
release on GitHub so the `latest` link points at the previous one, fix the
problem, and ship a new, higher version. Keep old APKs.

### Changing saved data

New settings must default sensibly when an old file lacks them. If a change
cannot be read by older code, bump the file's version and write a converter.

## Landing page (`site/`)

A one-page website for PORTA, built with Flutter web as its own small project (`site/pubspec.yaml`), so the app's media, PDF and file plugins never enter a web build. The app itself still has no web target.

- Run: `cd site && flutter run -d chrome`. Check: `flutter analyze` and `flutter test` (inside `site/`).
- Build: `flutter build web --release --no-web-resources-cdn --pwa-strategy=none --base-href /porta/`. `--no-web-resources-cdn` keeps the page from loading anything from Google's servers.
- Look and feel: the same BRISK palette, Inter and Plus Jakarta Sans fonts, artwork and gateway mark as the app, copied into `site/` because Flutter cannot read assets outside a project. `site/test/landing_test.dart` fails if a palette colour differs from `lib/app/porta_theme.dart`. It also fails on overflow at phone widths, when reduced motion is ignored, and when `index.html` asks another site for anything.
- Motion is only a gentle fade and rise as a section comes into view; it is off when the visitor asks for reduced motion. There is no sound, video or autoplay.
- Publishing: `.github/workflows/site.yml` builds and deploys to GitHub Pages when `site/` changes on `main`. One-time setting in the repository: Settings, Pages, Source = GitHub Actions. The page links to `releases/latest`.

## Developer Scripts (`tool/`)

The repository retains four standalone developer utilities in [tool/](../tool):

| Script | Purpose |
| --- | --- |
| [make_performance_fixtures.py](../tool/make_performance_fixtures.py) | Generates deterministic small/medium/large PNG, TXT, and PDF benchmark fixtures. |
| [performance_baseline_test.dart](../tool/performance_baseline_test.dart) | Measures PNG decode, TXT load/scroll, PDF rasterization, and bounded-read timings (`--dart-define=PORTA_PERFORMANCE_FIXTURES=<dir>`). |
| [office_compatibility_probe_test.dart](../tool/office_compatibility_probe_test.dart) | Probes local Office admission and tile rendering against sample directories (`--dart-define=PORTA_OFFICE_SAMPLE_DIR=<dir>`). |
| [profile_app.dart](../tool/profile_app.dart) | Instrumented entrypoint (`flutter run -t tool/profile_app.dart --profile`) logging startup first-frame and frame-build timings. |

## Which Document to Update

| Change | Update |
| --- | --- |
| Product scope or user guarantees | [Product](PRODUCT.md). |
| Module boundaries or native contracts | [Architecture](ARCHITECTURE.md) and a record in [Decisions](ARCHITECTURE.md#decisions). |
| Milestone status or open release gates | [Progress](PROGRESS.md), [Roadmap](PRODUCT.md#roadmap), and the matching report in [Milestones](MILESTONES.md). |
| Contributor setup or tool scripts | This guide. |
| User- or contributor-visible changes | [Changelog](../CHANGELOG.md) and [README](../README.md). |
