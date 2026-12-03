# PORTA Documents — design, rendering architecture, capabilities and security

Supporting phrase: *Your documents, within reach.* Screen-by-screen status is in the [Documents screen matrix](DOCUMENTS-SCREEN-MATRIX.md). Evidence and open gates are in the [Phase 1 baseline](../milestones/phase-1-baseline.md) and [Release readiness](RELEASE-READINESS.md).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Home's existing Documents tile opens a Documents workspace with Library and Explore. There is no new global navigation and no separate Office category. | From the brief | Reuses the shell. |
| Every new PORTA session opens Documents on Library. Workspace, tab and Explore folder are kept in memory only. | **Proposed** (Audio rule applied by analogy, not yet approved for Documents) | Predictable start; nothing private is written. |
| Home always opens Documents on Library; Back at Explore's top level returns to Library, and only Back in Library leaves. The Folders tab groups folders by storage and opens them inside Library. The Library header hides with the scroll, top first. | **Proposed** (Audio behaviour applied by analogy, 2026-12-03; awaiting review) | One navigation model across workspaces. |
| Sort order is saved per list: `library:<family>`, `explore`, `search`, `collection:*`. | From the brief | Remembered after restart. |
| Documents reuses the Android device index (`kind = documents`), files known to PORTA, and desktop folders. | From the brief | No second scanner or Favorites store. |
| Recently opened and saved positions are separate from PORTA Recent, and each has its own switch and clear action. | From the brief; the separation is an engineering choice | Clear privacy choices. Clearing never touches files, Favorites or Recent. |
| Resume defaults to **Ask**. The other options are Resume automatically and Always start from the beginning. | Proposed in the brief, adopted | Opening never jumps without consent. |
| XLSX and XLSM use a new PORTA spreadsheet reader and grid instead of the Office engine. | Engineering decision | The engine needed a dense used rectangle (a cap of 50,000 cells), which made sparse workbooks fail. A sparse model fixes that and gives cell details, find and frozen panes. Cell styling is simpler than the engine's: no borders, no charts. |
| DOCX and PPTX stay on `office_viewer_engine_dart`, vendored into `third_party/` and fixed there. | Developer decision (from the options offered) | The layout bugs were in the engine. Vendoring keeps the MIT engine and its fonts, adds no new package, and allows tested fixes. A replacement engine was not evaluated. |
| Embedded objects, media and fonts in DOCX/PPTX are left out of the preview copy rather than refusing the document. Macro packages and ActiveX are still refused. | Engineering decision | Charts store their data in `/embeddings/`. Videos and fonts are inert for the preview. |
| A spreadsheet number that does not fit shows `###`. | Engineering decision (Excel behaviour) | A cut-off number would be wrong. |
| CSV values are never converted, so `007` and `=1+1` stay text. | From the brief | Numbers come out right, and formula-like text is never treated as a formula. |
| Invalid UTF-8 text is shown as Latin-1 and labelled, not refused. | Engineering decision | The brief asks never to silently drop text. The label states the assumption. |

## Data flow

```
Home ─ Documents tile ─► DocumentsWorkspaceScreen ─┬─ Library tabs / collections / search
                                                   └─ Explore (MediaFolder tree)
        DocumentLibrary ◄─ DeviceLibrary.page(kind: documents) · LocalLibrary.knownFiles · desktop folders
        DocumentStore  ◄─ sorts · Recently opened · positions · bookmarks · first-seen dates

tap a document ─► Home._openSaved(file) ─► reopenFile ─► routeFile ─► viewerFor ─► viewer
                      │                                    │
                      └─ DocumentStore.recordOpened        └─ PdfRoute / SpreadsheetRoute / OfficeRoute / TextRoute
viewer ─► ReadingTracker (debounced) ─► DocumentStore.savePosition ─► Continue reading
```

Example: tapping *Budget.xlsx* in Library calls Home's shared `_openSaved`. That reopens the file through the same checked pipeline used by Recent and the picker. `routeFile` sees a ZIP header with an `xlsx` hint and returns `SpreadsheetRoute`. `SpreadsheetScreen` reads the bytes (at most 64 MiB). `XlsxWorkbook.open` then reads the package structure on an isolate, and `readSheet` reads one sheet at a time. Selecting cell B12 on sheet 2 makes the tracker save `Sheet 2 of 3 · B12` after 1.5 seconds. On the next open, PORTA asks "Continue from Sheet 2 of 3 · B12?".

## Rendering architecture

- **One opening pipeline.** Every entry point goes through `routeFile` and `viewerFor`. Signatures come first and extensions are hints. ZIP and compound headers are checked before anything is parsed.
- **Viewers keep their own models.** PDF stays paginated (PDFium). Spreadsheets have sheets and cells (`Worksheet`, sparse `Map<int, SheetCell>`). Text has lines. No format is forced into a page model.
- **Reading state is shared.** `ReadingTracker` maps each viewer's location to a `ReadingPosition` (page, line, sheet or slide, with an optional detail such as a cell address).
- **Async safety.** Sheet loads carry a generation number, so a late result never replaces a newer sheet. Viewers read `DocumentScope` without registering as dependents (`getInheritedWidgetOfExactType`), avoiding the lifecycle class of bug behind Audio's `_dependents.isEmpty` assertion. Trackers flush on `dispose`.

## Capability matrix

Tiers: **Original layout** (what the file contains, laid out as the file says), **Preview with limitations**, **Text only**, **Not supported yet**. Verification is offline automated tests unless stated; nothing has been checked on a device in this milestone.

| Format | Tier | Viewer | Android | Linux | Notes |
| --- | --- | --- | --- | --- | --- |
| PDF | Original layout | PDFium (`pdfrx`) | Earlier milestones verified opening | Earlier milestones verified opening | New in M17: positions, Go to page, bookmarks, outline. Not compiled on this host. No annotations, forms or thumbnails. |
| DOCX | Preview with limitations | `office_viewer_engine_dart` 0.1.1 | Previous builds opened files | Not verified | Page breaks, fonts, comments, tracked changes and equations can differ or be missing. |
| XLSX, XLSM | Preview with limitations | PORTA spreadsheet grid | Not verified | Not verified | Values, number formats, fonts, fills, alignment, merges, frozen panes. No borders, charts, images, conditional formatting or recalculation. Macros are ignored. |
| PPTX | Preview with limitations | `office_viewer_engine_dart` 0.1.1 | Previous builds opened files | Not verified | Embedded media, chart data and fonts are now omitted with a notice instead of refusing the file. No notes, animation or slideshow. |
| CSV, TSV | Original layout | PORTA spreadsheet grid | Not verified | Not verified | Exact values; separator and encoding detected. |
| TXT, LOG, code, JSON, XML, YAML, INI | Original layout | PORTA text reader | TXT verified earlier | Not verified | Limited to 512 KiB. UTF-8, UTF-16 (with a byte-order mark), Latin-1 fallback. Go to line, positions. |
| Markdown | Text only | PORTA text reader | — | — | No formatted preview. |
| HTML | Preview with limitations | Static HTML preview | Verified earlier | Verified earlier | Scripts, network, forms and remote images are blocked. |
| DOC, XLS, PPT, PPS, ODT, ODS, ODP, RTF, DOCM, PPTM, XLSB, PPSX, DOTX | Not supported yet | — | — | — | Each says why and suggests a modern copy. |
| EPUB, MOBI, AZW, FB2, MHTML, XPS, DjVu, CHM | Not supported yet | — | — | — | No DRM removal, ever. |

## Office fidelity findings

No reference renders or authoring application were available, so **no comparison with Word or PowerPoint was made**. These findings come from reading the engine and measuring its output:

- **Alignment and spacing.** Direct paragraph properties were ignored. Fixed in the vendored engine.
- **Lost content and too few pages.** Paragraphs and tables were never split across pages. On a test document the original engine drew 27 of 70 table rows inside the page; the fixed one draws all 70.
- **Line height.** Single spacing was the font size itself, and layout measured with a different font than painting. Fixed: Word rules, with one builder for measuring and painting.
- **Slides.** Text frames ignored anchor, insets, autofit and spacing. Fixed.
- Details are in `third_party/office_viewer_engine_dart/PORTA_CHANGES.md` and the [Phase 1 baseline](../milestones/phase-1-baseline.md).

Earlier opening findings:

- **Workbook rejections** came from a dense-area limit and are removed for XLSX, which now uses a sparse model. A test shows the old check refusing a two-cell workbook that the new reader opens.
- **Presentation and document rejections** came from treating chart data (`/embeddings/`), video, audio and embedded fonts as unsafe. They are now omitted and reported. A test shows `complex.pptx` with all three added still opening.
- **Still to compare:** the original user files against reference exports. A page count from AbiWord or LibreOffice is not taken as the truth.

## Security and resource limits

- **XLSX packages.** At most 10,000 entries and 64 MiB per part. At most 384 MiB expanded, and a compression ratio of 250 per entry; these are checked from the ZIP directory before inflating. No absolute paths, `..`, backslashes, control characters, symlinks, encrypted entries or unusual compression. XML is parsed as events with a depth limit of 64, and any DOCTYPE is refused, so external entities never resolve. External relationship targets are ignored. At most 1,000,000 cells per sheet and 2,000,000 shared strings; beyond that the sheet is marked partial.
- **CSV.** At most 32 MiB and 1,000,000 values.
- **Text.** At most 512 KiB, as before.
- **Office (DOCX/PPTX).** The existing admission checks are unchanged, apart from the omissions above. Macro content types and ActiveX are refused. Formulas, macros, links and data connections are never evaluated or followed.
- **Storage.** The store holds names, references, positions and bookmarks, never document text or passwords. It uses two bounded JSON files written atomically in app-private storage.
- **No network.** Documents makes no network request.

## Tests

`test/documents_test.dart` (27 tests) covers:

- format tiers and sorting
- number formats and dates (1900 and 1904 systems)
- cell addresses
- the real XLSX fixture, shared strings, styles, sparse far cells, chart and drawing notices, frozen panes and hidden rows
- unsafe packages: DOCTYPE, traversal and a compression bomb
- partial sheets
- CSV quoting, encodings and routing
- the Office admission fixes and the macro refusal that is kept
- store persistence, privacy switches, damaged data, first-seen dates and tracker debouncing
- workspace widget tests: Library and Explore with session memory, sort persistence, adaptive hiding and Back cancelling selection, Continue reading and the search scope label
- a CSV opened in the grid with find and tap-to-select

The full suite is 249 passed, 15 skipped (opt-in native). It runs on the substitute toolchain only.
