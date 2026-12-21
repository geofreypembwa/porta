# Product

What PORTA is for, and the requirements a release claim has to meet.

# Vision
PORTA’s product identity is “Everything you keep, within reach.” BRISK attribution appears in About. The initial app keeps the local viewer and the file library close together.

### First product — Universal file viewer

Porta gives people a consistent way to open and read the files they already have. A student should be able to select a local file, see a readable preview for a supported format, and return to their files without sending the document to a server. When the format or a particular capability is unavailable, Porta should explain the limitation so the user can decide what to do next.

Local viewing will be free and work offline without a required account. The viewer will preserve originals, use the access the user grants, and minimize local history and diagnostics. Extensible modules let Porta add formats while keeping a shared user experience. The requirements below define the product checks.

Android is the first release platform, and Linux is the secondary testing platform. Windows, macOS, and iOS remain delivery targets. Support claims will be based on evidence for each format and platform.

### Long-term direction — Digital workspace

Once the viewer is reliable, possible additions include conversion, extraction, annotation, editing, and workspace tabs. Each needs its own requirements, licensing review, and portability checks. Optional online tools would need explicit user action and a clear privacy model. Module boundaries allow these possibilities to be investigated incrementally.

### Open product decisions

The release name and identifier, licensing, minimum supported OS versions, initial format list, and distribution channels are open. Office compatibility is an early feasibility question because layout fidelity and fully offline rendering can determine release scope. See the [roadmap](ROADMAP.md).

# Requirements
### Confirmed direction

| ID | Requirement | Evidence expected before a release claim |
| --- | --- | --- |
| R1 | Open supported local files in a read-only viewer. Preserve the original. | Open documented fixtures and verify file content is unchanged. |
| R2 | Core local viewing is free and works offline without a required account or cloud service. | Repeat supported open-and-view flows with networking disabled. Check for unintended outbound requests in a separate monitored run. |
| R3 | Protect user privacy and handle untrusted files. Inspect only files the user selects or shares. | Exercise denied access, mismatched formats, corrupt files, and a large fixture. Confirm useful errors and logs free of sensitive filenames and contents. |
| R4 | Include a safe local HTML viewer in the product scope. The standalone Flutter web target is deferred. | Preview a supported local HTML fixture offline and verify remote resource loading and script execution are prevented by the approved renderer policy. |
| R5 | Release Android first, test on Linux early, and preserve Windows, macOS, and iOS as targets. | Keep the runners and record platform-specific build and format checks as each target is exercised. |
| R6 | Use a modular implementation with shared UI and explicit platform boundaries. | Review each feature’s dependencies and document platform gaps and fallbacks. |

### Recommended release candidates

These are planning candidates from the implementation proposal. Support is verified at the level of format, relevant variants, platform, and viewer action.

| Category | Starting candidates | Evidence to collect |
| --- | --- | --- |
| Images | JPEG, PNG, GIF, WebP, BMP | Basic decoding, orientation, animation where offered, corrupt and large files. |
| Audio and video | MP3, WAV, AAC/M4A, FLAC, OGG, MP4, MKV, WebM, AVI, MOV | Decode, play, seek, and release resources. Record codec and container combinations separately. |
| PDF | PDF | Page navigation, zoom, and a controlled outcome for password-protected or damaged files. |
| Office | DOCX, XLSX, PPTX | Offline comparison to reference renders. Record fidelity, cold-open time, peak memory, package size, and platform limits before deciding scope. |
| Local HTML and text | HTML, TXT, CSV, JSON, XML | Readable preview, bounded parsing, and safe handling of scripts, paths, and external resources. |

| Library behavior | Required evidence |
| --- | --- |
| Open or reopen selected files without broad permission | On Android use the Storage Access Framework and current read grants. On desktop use an explicitly selected file or folder. Test a revoked or missing file and verify useful recovery. |
| Recents, favorites and named collections work offline | Confirm a restart retains saved references, receipt of a URI grant where supported, and removal of unreferenced grants after clearing history. |
| Safe search and onboarding | Search only files known to PORTA. Verify first-launch completion, theme persistence, keyboard use and mobile navigation. |

Exact format coverage, encrypted-file handling, permitted HTML behavior, performance budgets, accessibility targets, and minimum OS versions remain release decisions. Advanced conversion, editing, downloading and connected services belong to future product work. See the [roadmap](ROADMAP.md).
