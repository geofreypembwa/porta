# Development workflow

## Working on Phase 2 Features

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

For native targets:

```bash
flutter run -d linux
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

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
| Product scope or user guarantees | [Vision](VISION.md) and [Requirements](REQUIREMENTS.md). |
| Module boundaries or native contracts | [Architecture](ARCHITECTURE.md) and an ADR in `docs/decisions/`. |
| Milestone status or open release gates | [Progress](PROGRESS.md), [Roadmap](ROADMAP.md), and the active milestone doc in `docs/milestones/`. |
| Contributor setup or tool scripts | [Setup](SETUP.md) or this guide. |
| User- or contributor-visible changes | [Changelog](../CHANGELOG.md) and [README](../README.md). |
