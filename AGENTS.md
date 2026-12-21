# PORTA development instructions

## Product and architecture

- PORTA is an offline-first universal file viewer evolving toward a modular digital workspace. Keep local viewing free, offline-first, and privacy-focused.
- Use Dart and Flutter in a feature-first modular monolith. Keep one shared application. Group code by feature (`lib/features/<feature>/`), and extract shared code (`lib/shared/`) only when multiple features genuinely share it.
- Keep native integrations behind focused interfaces (`FileAccess`, `DeviceLibrary`, `TrackPlayer`, `VideoPlatform`, etc.) so application logic and UI remain portable. Prefer small modules and explicit dependencies; vet new packages for platform support, offline behavior, and licensing before adoption.
- Treat user files and their contents as untrusted. Preserve original files in viewers, keep sensitive paths and filenames out of logs, and prevent implicit network access when previewing local files.
- Android is the first release platform. Test Linux early. Retain Windows, macOS, and iOS runners. The standalone web target is deferred, while local static HTML viewing remains a product requirement.
- Fedora and VS Code form the primary workflow, with Android Studio for SDK and emulator management. The Dart package name is `porta` and the application/bundle identifier is `com.brisk.porta`.

## How to work and teach

- Work one approved stage or feature at a time. Inspect relevant source and documentation before editing. Explain proposed commands before executing them, including their purpose and any downloads or significant side effects.
- Explain important changes with file references and concrete examples showing how control and data flow through the codebase.
- Keep changes small and relevant. Reuse existing helpers where they fit. Create directories only when they have content and a clear purpose.
- Ask before installing or removing tools, changing system or SDK configuration, or creating/rewriting remote repositories. Get approval before committing or pushing. Inspect what Git would track before staging (`git status`, `git diff`), and keep secrets, signing material, machine-specific paths, and disposable caches out of version control.
- Phase 1 (universal file viewer and BRISK workspace baseline) is complete; Phase 2 features proceed one approved milestone or feature brief at a time.

## Documentation and verification

- Keep [Progress](docs/PROGRESS.md), [Roadmap](docs/PRODUCT.md#roadmap), and relevant design/milestone records updated as work progresses. Distinguish confirmed requirements, proposed decisions, and unresolved questions.
- Record approved architectural decisions in the Decisions section of [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#decisions).
- Report a check as passed only after observing it pass after the final edit. Separate static analysis (`flutter analyze`), automated tests (`flutter test`), native builds, launches, and interactive device checks. Mark skipped or deferred checks explicitly.

## GitHub interaction

- Never create a separate branch for pushing; always push directly to `main`.
