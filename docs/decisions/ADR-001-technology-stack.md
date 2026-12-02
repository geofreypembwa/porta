# ADR-001 — Technology stack

**Status:** Accepted (Phase 1 baseline)  
**Recorded:** 20 November 2026 · Updated: 2 December 2026

## Context

PORTA needs one maintainable application codebase across Android, Linux, Windows, macOS, and iOS. Android is the first release platform, with early Linux testing to validate portability and modular native boundaries. Local file viewing requires offline rendering and native engines without external network dependencies.

## Decision

Use Dart and Flutter (`porta`) as a feature-first modular monolith, developed primarily on Fedora with VS Code, Android Studio for SDK/device tooling, and Git for version control. Retain all five runners (Android, Linux, Windows, macOS, iOS) using the application/bundle identifier `com.brisk.porta`. Defer the standalone Flutter web target while supporting local static HTML previews.

Core Phase 1 rendering and playback libraries are encapsulated behind feature adapters (`media_kit` + `media_kit_video` + `audio_service` + `audio_session` for media, `pdfrx` for PDF, vendored `office_viewer_engine_dart` + `office_viewer` for DOCX/PPTX, `html` for static HTML, and custom sparse isolate readers for XLSX/XLSM/CSV/TSV).

## Consequences

- Shared UI, routing, file-access policies, and offline stores work consistently across Android and Linux with high automated test coverage.
- Platform-specific integrations (Android SAF/MediaStore/FileProvider/PiP, desktop folder pickers, native media/PDF toolchains) remain isolated in focused adapters, allowing engines to be replaced or upgraded independently in Phase 2.
- Production release signing, complete third-party binary license notices, and 16 KiB ARM64 runtime verification remain release-gate prerequisites tracked in [Release readiness](../design/RELEASE-READINESS.md).
