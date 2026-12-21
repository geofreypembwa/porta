# Decisions

Project decisions, oldest first. Each record says what was decided and why. New decisions are added at the end.

## ADR-001 — Technology stack

**Status:** Accepted (Phase 1 baseline)  
**Recorded:** 20 November 2026 · Updated: 2 December 2026

### Context

PORTA needs one maintainable application codebase across Android, Linux, Windows, macOS, and iOS. Android is the first release platform, with early Linux testing to validate portability and modular native boundaries. Local file viewing requires offline rendering and native engines without external network dependencies.

### Decision

Use Dart and Flutter (`porta`) as a feature-first modular monolith, developed primarily on Fedora with VS Code, Android Studio for SDK/device tooling, and Git for version control. Retain all five runners (Android, Linux, Windows, macOS, iOS) using the application/bundle identifier `com.brisk.porta`. Defer the standalone Flutter web target while supporting local static HTML previews.

Core Phase 1 rendering and playback libraries are encapsulated behind feature adapters (`media_kit` + `media_kit_video` + `audio_service` + `audio_session` for media, `pdfrx` for PDF, vendored `office_viewer_engine_dart` + `office_viewer` for DOCX/PPTX, `html` for static HTML, and custom sparse isolate readers for XLSX/XLSM/CSV/TSV).

### Consequences

- Shared UI, routing, file-access policies, and offline stores work consistently across Android and Linux with high automated test coverage.
- Platform-specific integrations (Android SAF/MediaStore/FileProvider/PiP, desktop folder pickers, native media/PDF toolchains) remain isolated in focused adapters, allowing engines to be replaced or upgraded independently in Phase 2.
- Production release signing, complete third-party binary license notices, and 16 KiB ARM64 runtime verification remain release-gate prerequisites tracked in [Release readiness](design/RELEASE-READINESS.md).

## ADR-002 — Feature-first modular monolith

**Status:** Accepted for the project foundation  
**Recorded:** 20 November 2026

### Context

The initial viewer will need features with different dependencies and platform capabilities. Porta should preserve a common experience and keep the project easy to learn while allowing the app to grow into a workspace.

### Decision

Organize one deployable Flutter application by feature. A feature owns its UI and behavior. Use shared contracts where multiple features need the same behavior, and isolate file access and native renderer integrations behind adapters. Keep core viewing independent of a backend and user account.

A top-level layer-first structure would spread even a small viewer across many folders. Separate services or separately installed modules add deployment and coordination overhead. Feature-first organization gives each initial viewer a clear home while permitting internal layers when its size warrants them.

### Consequences and follow-up

Feature boundaries and platform capabilities must remain explicit. Introduce shared abstractions when a second concrete use justifies them. The exact folders, file descriptor contract, session lifetime, routing, and persistence choices are proposed in [Architecture](ARCHITECTURE.md) and will be refined against actual implementation. Renderer replacement and distinct platform adapters are supported by the design. Runtime plugins and a backend would require separate decisions.

## ADR-003 · Local file library

Status: accepted for the PORTA redesign. Release and migration checks remain open.

The first viewer needs a small amount of state that survives restart. It does not need a database index of user storage. A bounded, versioned JSON snapshot in the application support directory stores onboarding, appearance, references and optional history. `LocalLibrary` queues writes and replaces the snapshot after the temporary file is flushed. The UI retains the previous saved state and shows a status message when a write fails. The app does not read the original document to save a reference.

Use Flutter's `path_provider` 2.1.6 as a direct dependency. This is the same version already resolved in the repository. It supports Android, Linux, Windows, macOS and iOS and carries the BSD 3-Clause license. Existing Flutter listenables cover this state. SQLite or an external state-management framework would be justified if the product later needs a larger indexed library or concurrent writers. [Official package and license](https://pub.dev/packages/path_provider/versions/2.1.6).

A desktop library entry carries a file URI. Standard access uses the normal operating-system permissions. Android stores a content URI only after obtaining a persistable read grant from the system picker. The native bridge checks current grants when reopening and uses existing readers and leases. After a successful snapshot replacement, the final reference can be removed from Android read grants. Cleanup failures are reported and retried on a later update or startup. Startup reconciles orphaned grants when the snapshot can be read. An Open with selection is temporary. No broader storage grants are requested. Android backup and device transfer exclude the library snapshot. Access on sandboxed Apple targets and restore behavior on OEM Android builds still need native tests.

The gateway is a provisional vector reconstruction. Flutter paints the two paths using theme-derived foregrounds and Android renders equivalent vectors for launch. Inter and Plus Jakarta Sans are bundled with OFL texts from the official Google Fonts repository. They load from the installed bundle. [Inter source and license](https://github.com/google/fonts/tree/main/ofl/inter) · [Plus Jakarta Sans source and license](https://github.com/google/fonts/tree/main/ofl/plusjakartasans).

## ADR-004 · Changing song files: bin, rename, share, open with

Status: accepted. Implemented for Audio; the same rules would apply to other workspaces.

PORTA's rule is to preserve originals. The listener asked for deleting songs (to a bin or for good), renaming them, sharing them and opening them in another app. Two of those change files, so this record states how far the rule bends and what keeps it safe.

### Decisions

- **Only on request, only by path.** A file is changed only when the listener picks Rename or Delete and confirms. Songs PORTA reaches only through a content URI (a file from the system picker) are never renamed or deleted; their menus omit those rows. Share and Open with work for both kinds.
- **Delete goes to a bin first.** "Delete…" offers Move to bin (the default button) or Delete for good. Moving is a rename into a hidden `.porta-bin` folder at the top of the same storage volume (shared storage, memory card), or beside the song elsewhere. It is atomic, instant and keeps the bytes. The bin folder holds a `.nomedia` file and the stored files start with a dot, so music scans and other apps skip them, and the library also ignores anything inside `.porta-bin` when "Include hidden files" is on.
- **Delete for good asks twice** and cannot be undone. Moving to the bin shows an Undo.
- **The bin empties itself** after 30 days (`AudioStore.binKeepDays`) when the Audio screen opens or the Bin screen opens. Restore puts the song back in its folder; a taken name becomes `name (restored)`, never an overwrite.
- **PORTA keeps what it knows while a song is binned** (playlists, play counts, saved position, edits, lyric timing) so Restore is complete, and forgets it when the song is removed for good. A rename moves all of it to the new name. Favorites and Recent drop a binned song (they would otherwise show a missing file).
- **Edit track details is unchanged:** it stores titles and artists in PORTA and never rewrites the file's tags. Writing tags into MP3, MP4 and FLAC files is a separate, riskier feature and is not built. Rename changes the file name only; the message says so when a title tag exists.
- **The file index is told.** After a rename, bin or delete, the Android index forgets the old path immediately (`deviceIndexForget`) and, for a rename or a restore, a refresh finds the new one. Without this the old name stayed in lists until the next manual scan. A leftover entry for a file that is already gone is removed instead of reported as a failure.
- **Share and Open with** use the existing `FileProvider` (`<id>.shares`). Open with excludes PORTA from its own chooser. PORTA does not read the people or apps in the system chooser.

### What was not done

- No tag writing, no per-song rename of title, no trash on content-URI files, no cross-volume bin (a bin per volume avoids slow copies).
- A rename shows the new name at once in the open lists, but the library re-reads the index a moment later, so the song can flicker out of a list for a few seconds on a very large library.
