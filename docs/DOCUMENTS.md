# PORTA Documents — design, rendering architecture, capabilities and security

Supporting phrase: *Your documents, within reach.* Screen-by-screen status is in the [screen matrix](#screen-matrix). Evidence and open gates are in the [Phase 1 baseline](MILESTONES.md#phase-1-baseline) and [Release readiness](PRODUCT.md#release-readiness).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Home's existing Documents tile opens a Documents workspace with Library and Explore. There is no new global navigation and no separate Office category. | From the brief | Reuses the shell. |
| Every new PORTA session opens Documents on Library. Workspace, tab and Explore folder are kept in memory only. | **Proposed** (Audio rule applied by analogy, not yet approved for Documents) | Predictable start; nothing private is written. |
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
- Details are in `third_party/office_viewer_engine_dart/PORTA_CHANGES.md` and the [Phase 1 baseline](MILESTONES.md#phase-1-baseline).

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
- **No network.** Documents makes no network request, and Online features never apply to a document preview.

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

## Screen matrix

Status words ([Phase 1 baseline](MILESTONES.md#phase-1-baseline)): **Implemented, tested** (connected to real behaviour and covered by a named automated test), **Implemented** (no dedicated test), **Partial** (the row says what is missing), **Not implemented** (nothing is shown). Device accessibility and layout-fidelity checks remain tracked in [Release readiness](PRODUCT.md#release-readiness).

| ID | Surface | Status | Implementation and wording | Tests |
| --- | --- | --- | --- | --- |
| DOC-01 | Library — All | Implemented, tested | `documents_workspace.dart`. App bar "Documents" with Search and More. Library/Explore switch. Chips: Continue reading, Recently opened, Recently added, Favorites. A floating row with "N documents", sort and Select. Rows show icon, name, "EXT · size · date", saved position or "Not supported yet", favourite star and menu. | `documents_test.dart` |
| DOC-02 | Type tabs | Implemented, tested | All, PDF, Word, Spreadsheets, Presentations, Text & code, Web, Other. | `documents_test.dart` |
| DOC-03 | Explore — storage | Implemented, tested | One entry per root with "N documents · path". Empty: "No document folders yet…". | `documents_test.dart` |
| DOC-04/05 | Explore — folders and contents | Implemented, tested | Breadcrumbs ("Storage › …"), subfolders with counts, then documents with a saved sort. Back goes to the parent folder. A missing folder (removed SD card) returns to storage. | `documents_test.dart` |
| DOC-06 | Continue reading | Implemented, tested | Documents with a meaningful saved position, newest first. Menu: Resume at…, Start over, Remove from Continue reading. | `documents_test.dart` |
| DOC-07 | Recently opened | Implemented | Recorded from every entry point. "Opened <date>". Clear (confirmed), Remove from Recently opened. | Store: `documents_test.dart` |
| DOC-08 | Recently added | Implemented | By first-seen date, which refreshes never reset. "Added <date>". | Store: `documents_test.dart` |
| DOC-09 | Favorites and collections | Partial | Favorites are PORTA's shared Favorites, filtered to documents. Collections are not shown in Documents. | — |
| DOC-10 | Document search | Implemented, tested | Name, type and folder; family filter chips; "Searches file names, types and folders — not the text inside documents." | `documents_test.dart` |
| DOC-11 | PDF reader | Partial | Existing reader, plus "Page N of M" (tap for Go to page), bookmark toggle, Contents. No double-page or reflow mode. | Not compiled on this host |
| DOC-12 | PDF thumbnails | Not implemented | — | — |
| DOC-13 | PDF outline | Implemented | Contents sheet with the document outline (indented) and PORTA bookmarks. "This PDF has no outline." | Not compiled on this host |
| DOC-14 | PDF search | Implemented (earlier milestone) | Unchanged. | Earlier PDF tests |
| DOC-15 | PDF display modes | Partial | Zoom, fit width, fit page. No reading modes. | — |
| DOC-16 | PDF password | Implemented (earlier milestone) | Unchanged. | Earlier PDF tests |
| DOC-17/18 | PDF annotations, forms | Not implemented | — | — |
| DOC-19/20 | Word viewer | Partial | Existing Office preview. New notices for omitted objects and fonts. Labelled "Preview with limitations". | `office_package_test.dart` |
| DOC-21 | Word outline | Not implemented | — | — |
| DOC-22 | Spreadsheet viewer | Implemented, tested | `spreadsheet_screen.dart`. Notice bar with Details, cell bar (address, value, "=formula · last saved result" or "No saved result", "Stored value", Copy), grid, sheet tabs. | `office_viewer_test.dart`, `documents_test.dart` |
| DOC-23 | Sheet tabs | Implemented, tested | Chips at the bottom, chart sheets marked, "N hidden sheets are not shown." | `office_viewer_test.dart` |
| DOC-24 | Cell details | Implemented, tested | As DOC-22; More → Copy stored value. | `office_viewer_test.dart` |
| DOC-25 | Find and Go to cell | Implemented, tested | "Find on this sheet", match count, previous/next, formulas toggle. Go to cell validates "B12". | `documents_test.dart`, `office_viewer_test.dart` |
| DOC-26 | Charts and objects | Partial | Not drawn. Notices: "Charts, images or shapes on this sheet are not drawn." | `documents_test.dart` |
| DOC-27 | Presentation viewer | Partial | Existing Office preview with new omission notices. | — |
| DOC-28/29/30 | Slide overview, slideshow, notes | Not implemented | — | — |
| DOC-31 | Text reader | Implemented, tested | Existing reader plus "Line N of M" (tap for Go to line), the encoding label, and saved line positions. | `document_viewer_test.dart` |
| DOC-32 | Source code | Implemented (earlier milestone) | Extra extensions: ini, conf, cfg, properties, jsonl, markdown. | — |
| DOC-33 | JSON and XML tree | Not implemented | Raw view only. | — |
| DOC-34 | CSV/TSV table | Implemented, tested | The spreadsheet grid. "Read as UTF-8, separated by commas. Values are shown exactly as written." | `documents_test.dart` |
| DOC-35 | HTML and Markdown | Partial | HTML static preview as before. Markdown as text only. | Earlier tests |
| DOC-36 | eBooks | Not implemented | Listed as not supported. | — |
| DOC-37 | Bookmarks | Partial | PDF pages only. Settings → Clear bookmarks. | Store: `documents_test.dart` |
| DOC-38 | Notes and highlights | Not implemented | — | — |
| DOC-39 | In-document search | Partial | PDF, text and spreadsheet each have their own. No shared pattern yet. | — |
| DOC-40/41 | Information and rendering status | Implemented | Document information: name, format, size, folder, storage, modified, found by PORTA, saved position, viewer, support tier, known limitations, Copy information. | — |
| DOC-42 | Sort and display | Partial | Saved sorts. No grid view or filters beyond tabs and search chips. | `documents_test.dart` |
| DOC-43 | Multiple selection | Partial | Long-press or the Select button. "N selected", Select all N / Deselect all, Add to Favorites, Cancel. Back cancels. | `documents_test.dart` |
| DOC-44 | Context actions | Partial | Open, or Resume / Start over; Favorites; Document information; Locate in storage; Remove from Continue reading / Recently opened. No file operations. | — |
| DOC-45 | Share, print, export | Not implemented | — | — |
| DOC-46 | Documents settings | Implemented | Reading, Library, Privacy and data, "What PORTA can show". | Store: `documents_test.dart` |
| DOC-47 | Cache management | Partial | Refresh library and the Library & storage link. No caches exist yet to manage. | — |
| DOC-48 | History and positions | Implemented, tested | See DOC-06/07 and Settings. | `documents_test.dart` |
| DOC-49 | Empty, loading and error states | Partial | Per-list empty messages with actions; viewer errors that say why (damaged, unsafe, too large, sheet missing). | `documents_test.dart` |
| DOC-50 | Tablet and desktop | Partial | Keyboard support in the grid. No side panels. | — |
| DOC-51/52 | OCR, comparison | Not implemented | — | — |
