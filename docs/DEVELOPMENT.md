# Development

Setting up the tools, running and checking PORTA, and keeping the documents up to date.

# Part 1 — Setup
## Fedora and VS Code

Open the PORTA checkout in VS Code with the Dart and Flutter extensions. Flutter supplies the Dart SDK; Android Studio supports Android SDK and AVD management and provides the JDK.

- **Android:** Requires the Android SDK, accepted licenses, JDK 17+, and a physical device or emulator. The project pins Gradle 9.5.0 with Android Gradle Plugin 9.3.1 (`android/gradlew` is executable and wrapper verification hashes are tracked).
- **Linux desktop:** Requires Clang, CMake, Ninja, pkg-config, GTK development headers, and `libmpv` runtime/development libraries (`mpv-libs-devel` on Fedora) for `media_kit` media playback.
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
4. Use **Open a file** (or copy samples from [test/fixtures/](../test/fixtures/) into **Downloads** on Android) to test viewers and reopen items from **Recent**.

> **Emulator video diagnostic:** On some Android emulators, the default video surface can stay black while audio advances. Passing `--dart-define=PORTA_ANDROID_MEDIACODEC=true` enables the diagnostic MediaCodec fallback for testing.

# Part 2 — Workflow
## Working on a feature

1. Read [AGENTS.md](../AGENTS.md), [Progress](PROGRESS.md), and [Roadmap](ROADMAP.md) to confirm scope and constraints.
2. Inspect the relevant feature module and its design doc (`docs/design/`) before modifying code.
3. Keep changes small and focused; reuse shared helpers (`lib/shared/`, `lib/features/media/`, `lib/features/files/`) rather than duplicating UI or state logic.
4. Run formatting, static analysis, and automated tests after edits, and distinguish automated test results from native builds and device checks.
5. Check `git status` and `git diff` before staging or committing; keep secrets, signing material, and disposable caches out of Git.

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
- `FakePlayer` in `test/support/fake_audio.dart` stands in for the engine; its `properties` map records engine settings such as `af` and `ab-loop-a`.

## Checking on a phone

- Build and install the debug APK (`flutter build apk --debug`, `adb install -r ...`), then use the feature on the device. Android edge-to-edge, notches, rotation and real audio focus only show up there.
- If the phone is personal, only drive PORTA, use files you created yourself, and never delete the owner's files. Pause playback and restore rotation and screen-timeout settings afterwards.

## Releasing

See [Releasing](RELEASING.md): signing key, GitHub secrets, tags, the over-install test and rollback.

## Developer Scripts (`tool/`)

The repository retains four standalone developer utilities in [tool/](../tool/):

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
| Module boundaries or native contracts | [Architecture](ARCHITECTURE.md) and a record in [Decisions](DECISIONS.md). |
| Milestone status or open release gates | [Progress](PROGRESS.md), [Roadmap](ROADMAP.md), and the active milestone report in `docs/milestones/`. |
| Contributor setup or tool scripts | This guide. |
| User- or contributor-visible changes | [Changelog](../CHANGELOG.md) and [README](../README.md). |
