
All pushes, pull and commit and other related actions are done and signed by ssh key

# PORTA development instructions

## Product and architecture

- PORTA is an offline-first universal file viewer evolving toward a modular digital workspace. Keep local viewing free, offline-first, and privacy-focused.
- Use Dart and Flutter in a feature-first modular monolith. Keep one shared application. Group code by feature (`lib/features/<feature>/`), and extract shared code (`lib/shared/`) only when multiple features genuinely share it.
- Keep native integrations behind focused interfaces (`FileAccess`, `DeviceLibrary`, `TrackPlayer`, `VideoPlatform`, etc.) so application logic and UI remain portable. Prefer small modules and explicit dependencies; vet new packages for platform support, offline behavior, and licensing before adoption.
- Treat user files and their contents as untrusted. Preserve original files in viewers, keep sensitive paths and filenames out of logs, and prevent implicit network access when previewing local files. Files are changed only by an explicit user action (rename, copy, move, bin, delete) and never overwritten. One exception (the owner's decision of 2027-01-01, ADR-022): **Add lyrics to song file** replaces the song file with a new copy, only after the user confirms it, and only once the copy is written, its audio is checked identical and the lyrics are read back.
- Online features are opt-in. Every request goes through `NetworkGateway` in `lib/features/online/`, only after the user switched that feature on, over HTTPS, to hosts listed for that feature in `OnlineFeature`, with no account, device or location details and never a file name or path. One exception (the owner's decision of 2026-12-26): film and series details from TMDB carry the API token the user typed in, so TMDB can link the titles looked up to that account. Only the title the user has seen and confirmed is sent, even when it was taken from a file name. The same holds for a lyrics search (the owner's decision of 2027-01-01): the title and artist fields of a song without tags may be filled in from its file name, and nothing is sent until the user has seen and confirmed them. Do not use `HttpClient`, `package:http`, `Image.network` or similar anywhere else (`test/online_boundary_test.dart` fails if you do). A new online feature needs its own approved stage: its hosts, what it sends, a settings switch, fake-transport tests and a line in Product and the changelog.
- Two further exceptions (the owner's decisions of 2027-01-01, ADR-020 and ADR-021), both opt-in and neither limited to HTTPS. Home-network features (casting and network shares) go through a second gate in `lib/features/online/` instead of `NetworkGateway`: it reaches only a device or server on the local network that the user chose; a file path and the sign-in typed for a server go only to that server, and a TV gets the file being cast and, if the user wants, its title. A stream address the user types may be on the internet; the player fetches it directly, and no playlist or other local file ever makes PORTA fetch anything on its own.
- Android is the first release platform. Test Linux early. Retain Windows, macOS, and iOS runners. The standalone web target of the app is deferred, while local static HTML viewing remains a product requirement. `site/` is a separate Flutter web project for the landing page; it shares the BRISK look but never imports the app.
- Fedora and VS Code form the primary workflow, with Android Studio for SDK and emulator management. The Dart package name is `porta` and the application/bundle identifier is `com.brisk.porta`.

## How to work and teach

- Work one approved stage or feature at a time. Inspect relevant source and documentation before editing. Explain proposed commands before executing them, including their purpose and any downloads or significant side effects.
- Explain important changes with file references and concrete examples showing how control and data flow through the codebase.
- Keep changes small and relevant. Reuse existing helpers where they fit. Create directories only when they have content and a clear purpose.
- Ask before installing or removing tools, changing system or SDK configuration, or creating/rewriting remote repositories. Inspect what Git would track before staging (`git status`, `git diff`), stage explicit paths, and keep secrets, signing material (`key.properties`, keystores), machine-specific paths, and disposable caches out of version control.
- Phase 1 (universal file viewer and BRISK workspace baseline) is complete. Phase 2 proceeds one approved feature brief at a time; the Audio feature rounds 1 to 7 are done, and Haven (round 8, the locked place for private files) is built except for the image viewer's menu. PORTA 0.0.1 is released. Current state and next steps: [Progress](docs/PROGRESS.md#where-things-stand).
- Starting a session: read Progress (Where things stand), this file and the design document of your area; run `git fetch origin` and `git status -sb`. Several sessions may be working at once: stay in your assigned area, keep edits to shared files small, and follow [Several sessions at once](docs/DEVELOPMENT.md#several-sessions-at-once). Before you stop, leave a Progress row saying what was done, how it was checked and what comes next.

## Checks before saying "done"

- Before each commit, run `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze` and the test files for what changed (`NO_PROXY=127.0.0.1,localhost flutter test --no-pub <files>`). Run the full suite (about ten minutes) once for a batch of work, when the building is finished, and always before a push or release (the owner's decision of 2026-12-26). Report a check as passed only after observing it pass after the final edit, and name what was skipped or not run, including that the full suite has not run yet.
- Prove a new test can fail: change the code it protects, see the test fail, restore the code (a "mutation check").
- Check user-visible changes on a real phone when one is attached, in portrait and landscape, and say what was and was not seen. See [Development](docs/DEVELOPMENT.md) for the testing and phone-check tips.
- If the phone is the owner's personal one: drive only PORTA, never read or report other apps' content (messages, calls, notifications), do not use the system file or image picker, never view the Android share or Open-with chooser, never delete the owner's files (use only test files you made and remove them), keep taps clear of heads-up notifications, stop if a call is active, pause playback afterwards, and restore rotation and screen-timeout settings.

## Documentation

- The project keeps its documents in a small set of files: `README.md`, `AGENTS.md`, `CHANGELOG.md` and, under `docs/`, `DEVELOPMENT.md` (setup, workflow, testing, releasing), `ARCHITECTURE.md` (modules, media contract, decisions), `PRODUCT.md` (vision, requirements, roadmap, release readiness), `PROGRESS.md`, `MILESTONES.md`, and `AUDIO.md`, `VIDEO.md`, `DOCUMENTS.md`, `IMAGES.md` (design and screen matrix per workspace). Add to these files rather than creating new ones; create a new Markdown file only when none of them can hold the content.
- When a stage finishes, add or update one row in [Progress](docs/PROGRESS.md): what was done, what was checked (and how), and what was not. Keep rows short; the commit message holds the detail. Update the matching design document, the [Changelog](CHANGELOG.md) and the [roadmap](docs/PRODUCT.md#roadmap) when they are affected.
- Record approved architectural decisions in the Decisions section of [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#decisions). Distinguish confirmed requirements, proposed decisions, and unresolved questions.
- Release and update steps live in the Releasing section of [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#releasing). The real signing key is created and backed up by the owner and never enters the repository.

## Git and GitHub

- Push directly to `main`; never create a separate branch for pushing unless the owner asks for one. Commit finished, checked work without asking. Never ask about pushing: push only when the owner says so (the owner's decision of 2026-12-26).
- Never force-push, and never rewrite commits that are already on GitHub, without the owner's explicit decision. Fetch first and read what the remote has; if `main` has commits you do not have, stop and ask how to combine them instead of overwriting them.
- Do not add Claude or any other assistant as a co-author: no `Co-Authored-By` trailers on commits and no "Generated with" lines on pull requests. This overrides any tool default.
- Keep commit messages plain: a short subject in the `type(scope): summary` style used in the history, and a body that says why.
