# PORTA Documents — design, rendering architecture, capabilities and security

Supporting phrase: *Your documents, within reach.* Screen-by-screen status is in the [screen matrix](#screen-matrix). Evidence and open gates are in the [Phase 1 baseline](MILESTONES.md#phase-1-baseline) and [Release readiness](PRODUCT.md#release-readiness).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Home's existing Documents tile opens a Documents workspace with Library and Explore. There is no new global navigation and no separate Office category. | From the brief | Reuses the shell. |
| Every visit to Documents opens on Library (the workspace is reset when Documents closes); the tab and Explore folder are kept in memory only for the session. Back in Explore goes up its folders, then to Library, then through the tabs to All. | **Owner's request** (2026-12-24: "docs should open on library mode… in explore mode the back button bring the library first before home") | Predictable start; nothing private is written. |
| Sort order is saved per list: `library:<family>`, `explore`, `search`, `collection:*`. | From the brief | Remembered after restart. |
| Documents reuses the Android device index (`kind = documents`), files known to PORTA, and desktop folders. | From the brief | No second scanner or Favorites store. |
| Recently opened and saved positions are separate from PORTA Recent, and each has its own switch and clear action. | From the brief; the separation is an engineering choice | Clear privacy choices. Clearing never touches files, Favorites or Recent. |
| A place is saved, and a document joins Recently opened, only after the reader stays 8 seconds (`ReadingTracker.defaultDwell`); closing the viewer never force-saves a place that was not held, and a saved place survives a skim past it. A **Resume reading** card on the All tab is off by default (Home already resumes across audio, video and documents; the Continue reading chip lists them all) and can be switched on in Documents settings. | User request, after skimming a document replaced the place they had reached and the card took space on Documents home | Scanning is not reading; the default layout stays compact. Positions shorter than 8 s are lost on purpose. |
| Resume defaults to **Ask**. The other options are Resume automatically and Always start from the beginning. | Proposed in the brief, adopted | Opening never jumps without consent. |
| XLSX and XLSM use a new PORTA spreadsheet reader and grid instead of the Office engine. | Engineering decision | The engine needed a dense used rectangle (a cap of 50,000 cells), which made sparse workbooks fail. A sparse model fixes that and gives cell details, find and frozen panes. Cell styling is simpler than the engine's: no borders, no charts. |
| DOCX and PPTX stay on `office_viewer_engine_dart`, vendored into `third_party/` and fixed there. | Developer decision (from the options offered) | The layout bugs were in the engine. Vendoring keeps the MIT engine and its fonts, adds no new package, and allows tested fixes. A replacement engine was not evaluated. |
| Embedded objects, media and fonts in DOCX/PPTX are left out of the preview copy rather than refusing the document. Macro packages and ActiveX are still refused. | Engineering decision | Charts store their data in `/embeddings/`. Videos and fonts are inert for the preview. |
| A spreadsheet number that does not fit shows `###`. | Engineering decision (Excel behaviour) | A cut-off number would be wrong. |
| CSV values are never converted, so `007` and `=1+1` stay text. | From the brief | Numbers come out right, and formula-like text is never treated as a formula. |
| Invalid UTF-8 text is shown as Latin-1 and labelled, not refused. | Engineering decision | The brief asks never to silently drop text. The label states the assumption. |
| Reading comfort (page tone, scroll direction, text size for reader views) is one setting for all documents, kept in the Documents store. | Engineering decision, rounds D1–D3 | Same look everywhere; no per-file clutter. |
| Paging (Continuous or Page by page) is chosen in each viewer and kept **for each file type** — `pdf`, `word`, `slides` — in the Documents store, not for one file and not one shared value. PDF starts Continuous; Word and slides start Page by page. | Owner's request (2026-12-28) | One reading habit per kind of document, and no clutter per file. |
| PDF page tools (Extract, Rotate, Delete pages; Merge PDFs) only ever save a **new** PDF next to the original, with a free name (`name (page 2).pdf`, then `name (page 2) (copy).pdf`). They never write over a file, never remove a password, and refuse protected PDFs. Content-URI files are not offered. | Engineering decision, round D4 (follows the project rule that files change only by explicit action and are never overwritten) | Studied apps edit in place or behind a paywall; PORTA's rule is safer and still useful. |
| Highlights, underlines, strikethroughs and notes on a PDF are **PORTA notes**: kept in `porta-document-notes-v1.json` in app-private storage, keyed by the file's reference, and painted over the page. The PDF is not written. At most 500 marks per document and 200 documents; text is cut to 300 (excerpt) and 2,000 (note) characters. | Engineering decision, round D5 | Honest and reversible. Cost: the marks are not in the PDF when it is shared; a flattened copy is a refinement. |
| Reader view (PDF and Word) shows text only, reflowed to the width, with its own text size. A PDF page with no text says so (a scan). No OCR. | Engineering decision, round D3 | Small screens; no new engine. |
| A slideshow runs inside the presentation screen: full screen, tap zones (left previous, middle controls, right next), swipe, Back exits the show, not the document. Speaker notes are read from `ppt/notesSlides` and shown in a sheet. | Engineering decision, round D3 | The Office engine shows one part at a time, which is all a slideshow needs. No animations or transitions. |
| Lists and the grid show a picture of each document where one can be made: the first page of a local PDF (up to 32 MiB), Word or PowerPoint file (up to 8 MiB, same engine and admission checks as opening), the first cells of an Excel (up to 8 MiB), CSV or TSV file, or the first lines of a text, source or web file (only the start is read, so size does not matter). One picture at a time, one for a row that scrolled away is skipped, 80 kept in memory, never written to disk. Anything else, and any file that is protected, damaged, too large or not a plain file, keeps its type icon. A **Show previews** switch in Documents settings turns them off. | Engineering decision, rounds D2 and previews | Keeps memory and battery bounded; nothing new is stored or sent. The text, table and web pictures are drawn by PORTA from text it read; nothing in a file is run or followed. |
| Rename, Copy to, Move to, Delete, Share and Open with come from the same shared code Home uses (`files/file_actions.dart`, `FileOperations`), with hooks so Documents' own data follows a file. `FileActionHost` gained `onMoved` and `chooseFolder`; Documents wires them in `document_file_actions.dart`, and follows deleted files through the shared `Bin`. Open with names the document's MIME type, because the native side otherwise assumes audio. | **Proposed** (owner asked for these actions; stage F1 of a plan: F2 shared bin (built), F3 print, F4 convert to PDF, F5 more PDF tools) | One implementation of the never-overwrite rules for every file type. |

*Rounds D1–D5 were designed and built in one session while the owner was away, under the instruction "go with the best options". The decisions above are engineering decisions awaiting the owner's review, not approved ones.*

## Data flow

```
Home ─ Documents tile ─► DocumentsWorkspaceScreen ─┬─ Library tabs / collections / search
                                                   └─ Explore (MediaFolder tree)
        DocumentLibrary ◄─ DeviceLibrary.page(kind: documents) · LocalLibrary.knownFiles · desktop folders
        DocumentStore  ◄─ sorts · Recently opened · positions · bookmarks · first-seen dates

tap a document ─► Home._openSaved(file) ─► reopenFile ─► routeFile ─► viewerFor ─► viewer
                      │                                    │
                      └─ DocumentStore.recordOpened        └─ PdfRoute / SpreadsheetRoute / OfficeRoute / TextRoute
viewer ─► ReadingTracker (8 s dwell) ─► DocumentStore.savePosition ─► Continue reading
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
| PDF | Original layout | PDFium (`pdfrx`) | Earlier milestones verified opening; D1 checked on a phone | Earlier milestones verified opening | Positions, Go to page, bookmarks, outline, page tone and direction, page thumbnails, progress slider, reader view, PORTA marks and notes, new-file page tools. No forms, no signing, no password removal, no OCR. |
| DOCX | Preview with limitations | `office_viewer_engine_dart` 0.1.1 | Previous builds opened files | Not verified | Page breaks, fonts, comments, tracked changes and equations can differ or be missing. Reader view shows the paragraphs as reflowed text (headings, list marks, no tables layout, no images). |
| XLSX, XLSM | Preview with limitations | PORTA spreadsheet grid | Not verified | Not verified | Values, number formats, fonts, fills, alignment, merges, frozen panes. No borders, charts, images, conditional formatting or recalculation. Macros are ignored. |
| PPTX | Preview with limitations | `office_viewer_engine_dart` 0.1.1 | Previous builds opened files | Not verified | Embedded media, chart data and fonts are omitted with a notice instead of refusing the file. Slideshow and speaker notes; no animation or transitions. |
| CSV, TSV | Original layout | PORTA spreadsheet grid | Not verified | Not verified | Exact values; separator and encoding detected. |
| TXT, LOG, code, JSON, XML, YAML, INI | Original layout | PORTA text reader | TXT verified earlier | Not verified | Limited to 512 KiB. UTF-8, UTF-16 (with a byte-order mark), Latin-1 fallback. Go to line, positions. |
| Markdown | Preview with limitations | PORTA Markdown view | Not verified | Not verified | Headings, lists, quotes, code, tables, emphasis. HTML stays as text; links and pictures are named, never fetched. Source view. 4 MiB. |
| ZIP, TAR, GZ, BZ2, XZ | Preview with limitations | PORTA archive list | Not verified | Not verified | Entries listed and opened one at a time in PORTA's temporary folder, removed on leaving. At most 20,000 entries, 256 MiB an entry, 512 MiB unpacked for compressed files. Names only shown; links, passwords and other packing methods are not opened. |
| 7z, CB7, RAR, CBR | Preview with limitations | PORTA archive list | Not verified | Not verified | As above. What is not read is listed but not opened (see [With copied code](#with-copied-code-7z-and-rar)); a solid block or run may unpack to 256 MiB; stopped after a minute. |
| VCF, ICS | Preview with limitations | PORTA cards | Not verified | Not verified | Card pictures and reminders left out; repeats named; named time zones shown as written. |
| HTML | Preview with limitations | Static HTML preview | Verified earlier | Verified earlier | Scripts, network, forms and remote images are blocked. |
| DOC (Word 6–2003) | Text only | PORTA text reader | Not verified | Not verified | Own reader of the compound file format. Words, table cells and field results; no layout, pictures, headers, footers, notes or comments. Up to 64 MiB and 4 million characters. |
| XLS (Excel 95–2003) | Preview with limitations | PORTA spreadsheet grid | Not verified | Not verified | Values with their number formats, merged cells, column widths; no formulas, colours, borders or charts. Up to 200,000 cells a sheet. |
| PPT, PPS (PowerPoint 97–2003) | Text only | PORTA text reader | Not verified | Not verified | The words of each slide, in order; no layout, pictures or notes. |
| ODT, ODP, RTF | Text only | PORTA text reader | Not verified | Not verified | The words, table cells and slide by slide; no layout or pictures. Up to 64 MiB and 4 million characters. |
| ODS | Preview with limitations | PORTA spreadsheet grid | Not verified | Not verified | Saved values and merged cells; no colours, sizes or charts. Up to 200,000 cells. |
| DOCM, DOTX, PPTM, PPSX (and DOTM, PPSM, POTX, POTM, OTT, OTP, OTS) | Text only | PORTA text reader or grid | Not verified | Not verified | Only XML text parts are read; macros are never opened. |
| XLSB | Not supported yet | — | — | — | Each says why and suggests a modern copy. |
| EPUB, FB2, MOBI, AZW, AZW3 | Preview with limitations | PORTA book reader | Not verified | Not verified | Chapters, contents and saved place; no pictures, fonts or page layout. DRM-locked books are refused; nothing is unlocked. MOBI packed with HUFF/CDIC is not read yet. Up to 128 MiB and 8 million characters. |
| MHTML | Text only | PORTA reading view | Not verified | Not verified | The words of the saved page; no layout or pictures, scripts never run. |
| XPS, OXPS | Text only | PORTA reading view | Not verified | Not verified | The words of each page; no layout or pictures. |
| DjVu, CHM | Not supported yet | — | — | — | Says why. |

## Every file opens: the formats plan

The owner's request (2027-01-01): almost every file type, "everything within your reach". **Full** means PORTA shows the file as it is meant to be seen. **Simple view** means its words, cells or entries without the original layout, and the screen says so. Nothing is converted online, nothing in a file is run, and originals are never changed. Effort: S under a day, M a few days, L longer. Media containers are in [Audio](AUDIO.md#more-containers-plan) and [Video](VIDEO.md#more-containers-plan).

### Built without a new package, in this order

| Step | Formats | What the person sees | Engine and licence | Effort |
| --- | --- | --- | --- | --- |
| F1 | Anything no viewer claims | A file screen: what it looks like from its first bytes, details, **Text** when it reads as text, **Hex** otherwise (the first 256 KiB), Open with and Share | Own code | S |
| F2 | More audio and video containers | Full (the player) | libmpv, already bundled | S |
| F3 | Rendered Markdown; vCard, iCalendar; subtitles and lyrics; more code and text types | Markdown formatted (full for headings, lists, code, tables, quotes, links shown not followed); contacts and events as cards; the rest as text | Own code | M |
| F4 | ZIP, TAR, GZ, BZ2, XZ (also JAR, APK, CBZ as ZIP) | The list of entries and folders; tap one to view it in PORTA | `archive` 4.7.1 (MIT), already used | M |
| F5 | DOC, XLS, PPT, PPS | Simple view: text, sheets in the grid, slide text | Own reader of the compound file format | L |
| F6 | RTF, ODT, ODS, ODP; DOCM, PPTM, PPSX, DOTX | Simple view: headings, lists and tables; ODS in the grid; only text parts are read from macro files | `archive`, `xml` (MIT) | M |
| F7 | EPUB, FB2, MOBI, AZW3 without DRM | Full reading for text books: chapters, contents, saved place. Fixed layout and fonts are simplified | `archive`, `xml`, `html` (MIT, BSD-3), own reader | L |
| F8 | MHTML, XPS | Static web preview; XPS as text | Own code with `archive`, `xml` | S |

Limits as elsewhere in this document: sizes are checked before reading, expanded size and compression ratio before inflating, entry names never become paths, and an archive entry is written only to PORTA's private cache, removed on leaving.

### With copied code: 7z and RAR

The owner chose this over libarchive (native code) and over leaving the formats out ([ADR-017](ARCHITECTURE.md#adr-017--almost-every-file-opens)). The reading parts of the `koni_archive` packages (MIT) are in `third_party/koni_reading`, with limits listed in its `PORTA_CHANGES.md`.

| Format | What opens | What does not | State |
| --- | --- | --- | --- |
| 7z, CB7 | LZMA, LZMA2, copy and deflate, with the delta and x86 filters, solid or not | Passwords; BCJ2, PPMd, BZip2; a solid block over 256 MiB | Built; not tried on a phone |
| RAR, CBR | RAR4 and RAR5, stored or compressed, solid or not, with the standard filters | Passwords; split volumes; RAR4 PPMd and unusual filters; RAR 2.0 and older; the RAR 7 method; a file or solid run over 256 MiB | Built; not tried on a phone |

RARLAB's UnRAR source is **not** used: its terms restrict what may be done with it, so it is not a free licence in the sense PORTA needs.

### Left as details only

Password-protected or DRM files (no DRM removal, ever), DjVu (the usual engine is GPL), CHM (LGPL native engine), fonts, databases and programs. F1 still shows each of them.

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
- **Page tools (D4).** At most 2,000 pages and 20 source files per new PDF. Sources are opened read-only; the result is built in memory and written by `FileOperations.saveNewNextTo`, which reserves a free name next to the original, verifies the written length and removes a partial file on failure. Protected PDFs are refused with an explanation.
- **Arrange pages (D6).** The same builder and limits, plus at most 100 pictures. Each picture is decoded only when its page is made, reduced to 2,000 pixels on its longest edge, put on white and written anew as JPEG, so its place, date and camera are not in the PDF. Its page has the picture's shape, as large as fits on A4.
- **Reading screen (D7).** `ReaderShell` lays the top and bottom bars over the document: one tap toggles, scrolling on hides, scrolling back shows, and they leave after five seconds, but not while loading, searching or selecting, behind a menu, or with a screen reader. It also keeps the screen on (`KeepAwake`, `wakelock_plus`). Spreadsheets keep their bars in place: sheet tabs, Find and Go to cell at the bottom. The PDF bar is one thin slider and one row; `ReaderShell.rest` keeps a progress line at the bottom when the bars are hidden. A saved file is announced with Open (`sayOpenable`).
- **Notes (D5).** The notes file is read with a 4 MiB limit. Each mark is validated when loaded (known kind, page 1–100000, finite rectangles, bounded text), and a damaged file starts empty.
- **Reader text and speaker notes (D3).** Only a few XML parts are read, each at most 16 MiB, from the package already admitted by the checks above; at most 20,000 paragraphs and 2 MiB of text for Word and 20,000 characters per slide's notes. Nothing is fetched or run. Reading runs in a background isolate.
- **No network.** Documents makes no network request, and Online features never apply to a document preview.

## Tests

`test/documents_test.dart` (36 tests) covers:

- format tiers and sorting
- number formats and dates (1900 and 1904 systems)
- cell addresses
- the real XLSX fixture, shared strings, styles, sparse far cells, chart and drawing notices, frozen panes and hidden rows
- unsafe packages: DOCTYPE, traversal and a compression bomb
- partial sheets
- CSV quoting, encodings and routing
- the Office admission fixes and the macro refusal that is kept
- store persistence (including page tone, direction, grid choice and reader text size, with damaged and out-of-range values), privacy switches, damaged data, first-seen dates and tracker debouncing
- workspace widget tests: Library and Explore (Documents always reopens on Library), sort persistence, header floating like Audio, pull to refresh and Back cancelling selection, Continue reading, the search scope label, grid view (remembered, can go back) and merging selected PDFs after a confirmation
- thumbnails: which files get one, one render at a time, quiet failures, eviction
- a CSV opened in the grid with find and tap-to-select

Rounds D1–D5 added:

- `test/pdf_viewer_test.dart` (15 tests): reading options (tone through the viewer's colour filter, horizontal layout), progress slider, pages grid and jump, Extract, Delete and Rotate saving new files while the original stays byte-for-byte the same, Contents with marks and notes (add, list, remove; no reference means no marks), and the reader view (starts at the current page, earlier pages, text size, opened from Reading options).
- `test/pdf_page_tools_test.dart` (8): page order, rotation, merging different files, sources unchanged, refusing empty, missing and protected input, naming, and `saveNewNextTo` never overwriting.
- `test/pdf_arrange_test.dart` (14): picture pages (shape, order, turning, white background, no source passed on, limit, damaged files), and Arrange pages: drag, Move to, Rotate, Remove, Undo, pages from another PDF, pictures, New PDF, discard question, protected PDF, landscape with large text, and both ways in.
- `test/pdf_marks_test.dart` (4) and `test/document_notes_test.dart` (5): one mark per page with one rectangle per line (none empty), painted pixels for each mark kind, persistence, removal, limits and damaged or hostile files.
- `test/office_text_test.dart` (9): Word paragraphs, headings, lists, tracked deletions and limits; speaker notes tied to the right slide, and only the notes text.
- `test/office_reader_test.dart` (2, real Office engine): the Word reader view and text size; the slideshow's tap zones, notes sheet, Back and system-bar restore.
- `test/reflow_text_test.dart` (3): joining lines, hyphenated words, line endings.

The full suite is 844 passed, 16 skipped (opt-in native) after round D5. The breakages made on purpose (change the code a test protects, see a test fail, restore it) are listed per round in [Progress](PROGRESS.md#phase-2-documents-rounds). Not every new test was broken on purpose; for example the Windows line-ending case in the reflow tests and the real Office fixture checks were not.

## Screen matrix

Status words ([Phase 1 baseline](MILESTONES.md#phase-1-baseline)): **Implemented, tested** (connected to real behaviour and covered by a named automated test), **Implemented** (no dedicated test), **Partial** (the row says what is missing), **Not implemented** (nothing is shown). Device accessibility and layout-fidelity checks remain tracked in [Release readiness](PRODUCT.md#release-readiness).

| ID | Surface | Status | Implementation and wording | Tests |
| --- | --- | --- | --- | --- |
| DOC-01 | Library — All | Implemented, tested | `documents_workspace.dart`. App bar "Documents" with Search and More. Library/Explore switch. Chips: Continue reading, Recently opened, Recently added, Favorites. A floating row with "N documents", sort and Select. Rows show a preview (or icon), name, "EXT · size · date", saved position or "Not supported yet", favourite star and menu. | `documents_test.dart` |
| DOC-02 | Type tabs | Implemented, tested | All, PDF, Word, Spreadsheets, Slides, Text & code, Web, Other, Folders. | `documents_test.dart` |
| DOC-02a | Folders tab | Implemented, tested | Matches Audio's Folders tab. Every folder that directly holds documents, grouped by storage (Internal storage, then SD card, then connected drives) with a storage icon and "N folders", one card per folder with "N documents · path below the storage root", and a "Saved in PORTA" card for documents with no folder. A card opens a pager: a tab strip of all folders, swipe or tap to move between them, each with the sortable document list; "Show in Explore" opens that folder in Explore. The grouping is the same shared code Audio uses (`groupMediaFoldersByStorage` in `media/folder_tree.dart`). | `document_folders_test.dart`, `stage3_audio_dock_test.dart` |
| DOC-02b | Back button | Implemented, tested | On a type tab or Folders, Back returns to All, the home of Documents; on All it leaves Documents. In Explore, Back goes up a folder, then to Library, never straight out. | `documents_back_test.dart` |
| DOC-03 | Explore — storage | Implemented, tested | A "Storage" heading, then one entry per root with a storage icon (SD card or device) and "N documents · path". Empty: "No document folders yet…". | `documents_test.dart` |
| DOC-04/05 | Explore — folders and contents | Implemented, tested | Breadcrumbs ("Storage › …"), subfolders with counts, then documents with a saved sort. Back goes to the parent folder. A missing folder (removed SD card) returns to storage. | `documents_test.dart` |
| DOC-06 | Continue reading | Implemented, tested | Documents with a meaningful saved position, newest first (a place counts only if the reader stayed on it 8 seconds). A Continue reading row above the All list (on unless turned off) has the shared Continue card: tap to resume at once, ✕ to remove, hold for more, See all. | `documents_test.dart` |
| DOC-07 | Recently opened | Implemented, tested | Recorded by the viewer's reading tracker once the document has stayed open 8 seconds, so a glance does not add it. "Opened <date>". Clear (confirmed), Remove from Recently opened. | Store: `documents_test.dart` |
| DOC-08 | Recently added | Implemented | By first-seen date, which refreshes never reset. "Added <date>". | Store: `documents_test.dart` |
| DOC-09 | Favorites and collections | Partial | Favorites are PORTA's shared Favorites, filtered to documents. Collections are not shown in Documents. | — |
| DOC-10 | Document search | Implemented, tested | Name, type and folder; family filter chips; "Searches file names, types and folders — not the text inside documents." | `documents_test.dart` |
| DOC-11 | PDF reader | Implemented, tested | "Page N of M" (tap for Go to page), a progress slider (jumps on release), bookmark toggle, Contents, Reading options, Page thumbnails. No double-page mode. | `pdf_viewer_test.dart` |
| DOC-12 | PDF thumbnails | Implemented, tested | Page thumbnails button in the PDF page row opens a grid of every page rendered on demand, current page outlined, tap to jump. `pdf_reading_options.dart`. | `pdf_viewer_test.dart` |
| DOC-13 | PDF outline | Implemented | Contents sheet with the document outline (indented) and PORTA bookmarks. "This PDF has no outline." | Not compiled on this host |
| DOC-14 | PDF search | Implemented (earlier milestone) | Unchanged. | Earlier PDF tests |
| DOC-15 | PDF display modes | Partial | Zoom, fit width, fit page, plus Reading options: Paging (Continuous or Page by page, kept for PDFs), page tone (Original, Warm, Dim, Night, through PDFium's page colour filter so marks and highlights are not tinted), Vertical or Horizontal direction, and Reader view. Remembered. No double-page, keep-screen-on or volume-key paging yet. | `pdf_viewer_test.dart`, `documents_test.dart` |
| DOC-15a | Shared paging (PDF, Word, slides) | Implemented, tested | Word and slides have a **View** button with Reading options → Paging (Continuous or Page by page), kept for each file type; slideshows and spreadsheets always stay one part at a time. Continuous Word and slides use the vendored `office_viewer` (`third_party/office_viewer`). Not checked on a phone; full suite not run yet. | `office_reader_test.dart`, `pdf_viewer_test.dart`, `documents_test.dart` |
| DOC-15b | One reading screen for PDF, Word and slides | Implemented, tested | One Reading options sheet (`showReaderOptions` in `viewers/reading_options.dart`) for all three: **Paging**, **Fit** (PDF: Fit width / Fit page; slides: Fit slide / Fit width), **Page tone** (kept for each file type; PDF, Word and slides each their own; Word and slides filter the drawn pages like PDF), **Scroll direction** and **Reader view** (PDF and Word; slides have none). One bottom bar (`ReaderBottomBar` in `viewers/reader_bottom_bar.dart`): previous/next arrows, a slider, "Page X of Y", then Pages/Slides, View, Bookmark and the viewer's own buttons (Word Reader; slides Present and Notes). Word and slides have a search button that finds text in the drawn pages and jumps to the page or slide with the match (no in-page highlight). Slideshows stay unfiltered. Not checked on a phone; full suite not run yet. | `office_reader_test.dart`, `pdf_viewer_test.dart`, `documents_test.dart` |
| DOC-16 | PDF password | Implemented (earlier milestone) | Unchanged. | Earlier PDF tests |
| DOC-17 | PDF annotations | Partial | Select text: a bar offers Highlight, Underline, Strikethrough and Note. Contents → Highlights and notes lists them by page (tap to jump, remove, Copy all notes) and adds a note to the current page. Kept by PORTA; the PDF is not changed. Only for PDFs that allow text selection and have a stored reference. Tested: creating marks from text ranges, painting, storage, the list and removal. **Not tested or seen:** the real text-selection gesture that opens the bar. | `pdf_marks_test.dart`, `document_notes_test.dart`, `pdf_viewer_test.dart` |
| DOC-18 | PDF forms | Not implemented | — | — |
| DOC-19/20 | Word viewer | Implemented, tested | Office preview with notices for omitted objects and fonts, labelled "Preview with limitations". **Reader view** button: paragraphs as reflowed text with headings and list marks and smaller or larger text; "Original layout" returns. | `office_package_test.dart`, `office_reader_test.dart`, `office_text_test.dart` |
| DOC-21 | Word outline | Implemented, tested; seen on a phone | Reader view → Contents lists the headings and jumps to one. | `reader_search_test.dart` |
| DOC-22 | Spreadsheet viewer | Implemented, tested | `spreadsheet_screen.dart`. Notice bar with Details, cell bar (address, value, "=formula · last saved result" or "No saved result", "Stored value", Copy), grid, sheet tabs. | `office_viewer_test.dart`, `documents_test.dart` |
| DOC-23 | Sheet tabs | Implemented, tested | Chips at the bottom, chart sheets marked, "N hidden sheets are not shown." | `office_viewer_test.dart` |
| DOC-24 | Cell details | Implemented, tested | As DOC-22; More → Copy stored value. | `office_viewer_test.dart` |
| DOC-25 | Find and Go to cell | Implemented, tested | "Find on this sheet", match count, previous/next, formulas toggle. Go to cell validates "B12". | `documents_test.dart`, `office_viewer_test.dart` |
| DOC-26 | Charts and objects | Partial | Not drawn. Notices: "Charts, images or shapes on this sheet are not drawn." | `documents_test.dart` |
| DOC-27 | Presentation viewer | Implemented | Office preview with omission notices; Present and Speaker notes buttons. | `office_reader_test.dart` |
| DOC-28 | Slide overview | Not implemented | The Go to slide list exists; no thumbnails. | — |
| DOC-29 | Slideshow | Implemented, tested | Present: full screen; tap left, middle or right for previous, controls or next; swipe; Back leaves the show. Controls: Exit, "Slide N of M", Speaker notes. No animation or transitions. Seen only in a widget test, not on a phone. | `office_reader_test.dart` |
| DOC-30 | Speaker notes | Implemented, tested | Read in the background; a button appears on slides that have notes; a scrollable, selectable sheet at the reader text size. | `office_text_test.dart`, `office_reader_test.dart` |
| DOC-31 | Text reader | Implemented, tested | Existing reader plus "Line N of M" (tap for Go to line), the encoding label, and saved line positions. | `document_viewer_test.dart` |
| DOC-32 | Source code | Implemented (earlier milestone) | Extra extensions: ini, conf, cfg, properties, jsonl, markdown. | — |
| DOC-33 | JSON and XML tree | Not implemented | Raw view only. | — |
| DOC-34 | CSV/TSV table | Implemented, tested | The spreadsheet grid. "Read as UTF-8, separated by commas. Values are shown exactly as written." | `documents_test.dart` |
| DOC-35 | HTML and Markdown | Partial | HTML static preview as before. Markdown as text only. | Earlier tests |
| DOC-36 | eBooks | Implemented, tested | EPUB, FB2, MOBI and AZW3 without DRM, in the book reader. Not seen on a phone. | `book_test.dart` |
| DOC-37 | Bookmarks | Partial | PDF pages, and Office pages and slides. Settings → History & data → Clear document bookmarks. | Store: `documents_test.dart` |
| DOC-38 | Notes and highlights | Partial | PDF only (DOC-17). Not for Word, slides or text. | See DOC-17 |
| DOC-39 | In-document search | Partial | PDF, text and spreadsheet each have their own. No shared pattern yet. | — |
| DOC-40/41 | Information and rendering status | Implemented | File information: name, format, size, folder, storage, modified, found by PORTA, saved position, viewer, support tier, known limitations, Copy information. | — |
| DOC-42a | Names and details | Implemented, tested | A document's name is one line (ellipsis), heavier and at full strength; the type, size and date line under it is smaller, regular weight and faded. Same in list rows and grid cells. | `document_previews_test.dart` |
| DOC-42 | Sort and display | Implemented, tested | Sort sheet (six sorts, ascending or descending) saved per list. A list / grid switch (remembered) shows cards. List rows and cards both show a picture of the first page, cells or lines where one can be made (PDF, Word, PowerPoint, Excel, CSV and TSV, text, source and web files), and a type icon otherwise; the **Show previews** setting turns pictures off. The type tabs are plain names and are the only type navigation, as in Audio; the count appears in the list's "N documents" line once a tab is open, so there are no type tiles and no numbers in the tab names. No filters beyond tabs and search chips. | `documents_test.dart`, `document_previews_test.dart` |
| DOC-43 | Multiple selection | Implemented, tested | Long-press or the Select button. "N selected", Select all / Select none, Actions with **Merge PDFs** (two or more local PDFs; a confirmation names the order; the result is `name (merged).pdf` next to the first), Cancel. Back cancels. | `documents_test.dart` |
| DOC-44 | Context actions | Partial | Open, or Resume / Start over; Favorites; Add to a collection; Share and Open with… (Android); Copy to…, Move to…, Rename file and Delete… (local files only; Delete moves to the shared bin with an Undo, or removes for good after a second question); Document information; Locate in storage; Remove from Continue reading / Recently opened. The selection bar has the same actions under ⋮. What PORTA keeps about a document (reading place, bookmarks, Recently opened, marks and notes, the date first seen) follows a renamed or moved file, is kept but not listed while the file is in the bin, and is dropped when the file is removed for good. | — |
| DOC-45 | Share, print, export | Implemented, tested; seen on a phone in portrait (see [Progress](PROGRESS.md)) | Share and Open with… send the file itself to another app (Android). New files from the page tools and merge are the other export. **Print** (also in the PDF viewer's ⋮ menu, with PDF tools) opens Android's print dialog for PDFs, pictures, text, Word, sheets, slides and tables (the last four are laid out as a PDF in memory first). **Convert to PDF** saves a new PDF beside the file; the menu says what is kept. **PDF tools…**: Split, Make smaller, pages as pictures, Extract text, each saved as new files. Android only. [ADR-009](ARCHITECTURE.md#adr-009--print-and-pdf-output-use-androids-own-classes). | `file_printing_test`, `convert_test`, `pdf_file_tools_test`, `document_file_actions_test` |
| DOC-46 | Documents settings | Implemented | Reading, Display, Library, History (with one link to the clearing page), "What PORTA can show". | Store: `documents_test.dart` |
| DOC-47 | Cache management | Partial | Refresh library (the menu, settings and a pull-down rescan the device when PORTA may read it; Documents also looks for new files on opening and on coming back when the last scan is over a minute old) and the Library & storage link. No caches exist yet to manage. | — |
| DOC-48 | History and positions | Implemented, tested | See DOC-06/07 and Settings. | `documents_test.dart` |
| DOC-49 | Empty, loading and error states | Partial | Per-list empty messages with actions; viewer errors that say why (damaged, unsafe, too large, sheet missing). | `documents_test.dart` |
| DOC-53 | PDF reader view | Implemented, tested | Reading options → Reader view: each page's text reflowed to the width (hyphenated words rejoined), selectable, at the reader text size. Starts at the current page with a "Show earlier pages" row. A page with no text says it may be a scan. | `pdf_viewer_test.dart`, `reflow_text_test.dart` |
| DOC-54 | PDF page tools | Implemented, tested | Page thumbnails → Select: Extract, Rotate and Delete save a new PDF next to the original and say "Saved as …". Delete is disabled when every page is chosen. Select is offered only for local files. Protected PDFs are refused with a message in the tool module (tested); a read-only folder fails with an error message. | `pdf_viewer_test.dart`, `pdf_page_tools_test.dart` |
| DOC-55 | Arrange pages, New PDF | Implemented, tested; seen on a phone (see [Progress](PROGRESS.md)) | PDF tools → **Arrange pages…**, or Documents ⋮ → **New PDF…** to start empty. A list of pages: drag the handle, or ⋮ for Rotate right, Move to… and Remove. Undo. **Add from a PDF** (all pages or `1-3, 5`), **Add pictures** (Android; in the order tapped). Save asks for a name and writes a new file beside the original, or beside the first page's file. Leaving with changes asks first. | `pdf_arrange_test.dart` |
| DOC-50 | Tablet and desktop | Partial | Keyboard support in the grid. No side panels. | — |
| DOC-51/52 | OCR, comparison | Not implemented | — | — |

## Round study: how other document apps do it (2026-12-23)

Observed on the test phone, offline, with test files I generated (no personal documents were opened). Apps: WPS Office, All Document Reader (and a sibling build), three "All PDF Reader" builds, Microsoft Excel, OfficeSuite, CamScanner, Phoenix's Documents page, Files by Google and a "universal file opener". Two readers never got past an ad-loading splash with no network, one opens on a paywall, and the rest show ads or upsells. Nothing here is copied; only the ideas are.

| Pattern | Seen in | PORTA today | Decision |
| --- | --- | --- | --- |
| Home grid of types with file counts (All, PDF, Word, Excel, PPT, TXT, Directories with storage used) | All Document Reader, WPS, Phoenix chips, Files | Type tabs without counts | **Round D2** (built) |
| Sort sheet: Name, Date, Size, Recents plus Ascending/Descending; list or grid switch; thumbnail toggle | PDF Reader #3, Universal opener | The sort sheet already existed (six sorts, ascending or descending, saved per list); no grid | **Round D2**: grid and thumbnails (built) |
| Reading options: page tone (white, eye-protect, yellow, brown, gray, night), night/invert, scroll direction, keep screen on, lock rotation, turn pages with volume keys | WPS, PDF Reader #3, All Document Reader | Fit and zoom only | **Round D1** (tone, direction); keep screen on and volume keys later |
| Page thumbnails grid and a reading-progress slider | WPS (Manage Pages), PDF Reader #3 | Go to page by number | **Round D1** (thumbnails); slider with D2 |
| Reflow / "Mobile view" / Reader mode for small screens | WPS, OfficeSuite, PDF Reader #3 | None | Round D3 (text reflow for PDF and Word) |
| Page tools that make a new file: extract, rotate, merge, split, add, delete, reorder, images to PDF | WPS, All Document Reader, PDF Reader #3, Universal opener | None | Round D4, **only as "Save as a new file"**, never over the original |
| Annotations: highlight, underline, strikethrough, ink, text note, shapes, stamps, sign | WPS, PDF Reader #3, Universal opener | None | Round D5, kept as PORTA notes beside the file first, then exported as a copy |
| Open documents as tabs and a Recently Closed list | WPS | Single viewer | Later |
| Slideshow in landscape with tap zones (previous, toolbar, next); slide scroll in portrait | WPS | Slides without a slideshow | Round D3 |
| Spreadsheet: bottom formula bar with fx and expand, sheet tabs and a sheet list, Overview/Details/Hidden data | Excel, All Document Reader | Cell bar at the top, sheet chips | Small polish in D3 |
| Listen (read aloud) | WPS, PDF Reader #3 | None | Later; needs an offline speech engine decision |
| Convert, AI summarise, translate, cloud, sign-in, ads, subscriptions | all of them | Not part of PORTA | **Never** in local viewing; any online feature needs its own approved stage |

What the study says about the product, not only the features:

- **Offline is a real advantage.** Two of the three PDF readers hang on their splash screen without a network, WPS shows network errors, and an open from outside often goes through an extra "Open with" step. PORTA opens straight into the viewer.
- **The three things people reach for first** are a clean home that sorts by type, a reading-comfort sheet (dark and sepia pages, direction, keep awake) and a page overview. PORTA has none of them yet.
- **Page tools are everywhere but destructive in some apps.** PORTA's rule applies: a tool writes a new file with a new name and asks first.

### Round D1 brief: PDF reading comfort (proposed, implemented in the same round)

Scope: the PDF viewer only. No new package, no file writes, no network.

1. **Reading options sheet** (new app bar button): *Page tone* (Original, Warm, Dim, Night) and *Scroll direction* (Vertical, Horizontal). Both are remembered across documents in the Documents store (`readerTone`, `readerHorizontal`). The tone is a colour filter over the rendered pages; the PDF and its text and search highlights are unchanged.
2. **Pages grid** (new button in the page row): thumbnails of every page rendered by PDFium on demand, the current page marked, tap to jump.
3. Existing controls and tooltips stay as they are.

Not in D1: keep screen on (needs a platform piece, so it gets its own interface), volume-key paging, reflow, page slider.

## Rounds D2 to D5: what was built

Each round followed the same rules as D1: no new package, no network, and no change to an original file.

- **D2, library.** Type tiles with counts on All, later removed because they repeated the tabs and each list's own count (`documents_workspace.dart`). A list / grid switch with `DocumentGridTile` cards and a thumbnail service (`document_thumbnails.dart`: local PDFs up to 32 MiB, one render at a time, 48 kept, failures quiet, nothing written to disk). A progress slider in the PDF viewer.
- **Previews.** Pictures extended from local PDFs to Word, PowerPoint, Excel, CSV, text and web files, shown in list rows as well as the grid (`document_thumbnails.dart`, `document_preview_cards.dart`), with a Show previews setting (`previews` in the Documents store). Pictures nobody waits for any more are skipped.
- **D3, reading.** Reader view for PDF (`pdf_reader_screen.dart`) and Word (`office_screen.dart`, text from `office_text.dart`), sharing one text size (`readerScale`) and the `reflowText` helper (`reader_text.dart`). A slideshow in `office_screen.dart` and speaker notes from `office_text.dart`. Reading runs in a background isolate through top-level functions: a closure made inside a `State` method also holds the `State`, which cannot be sent to an isolate.
- **D4, page tools.** `pdf_page_tools.dart` builds a new PDF from chosen pages (`PdfDocument.createNew`, then `assemble`; setting `pages` on an opened document does not change the output). The pages grid has Select with Extract, Rotate and Delete; the list selection has Merge PDFs.
- **D5, marks.** `document_notes.dart` (store), `pdf_marks.dart` (turning selected ranges into line rectangles and painting them), and `pdf_screen.dart` (selection bar, Contents list).

Checked: automated tests and, for D1 only, a phone (see [Progress](PROGRESS.md#phase-2-documents-rounds)). **Not checked:** D2 to D5 on a phone or an emulator (the phone was unplugged and the emulator crashed on start), the real text-selection gesture feeding the marks, landscape layouts, TalkBack, a protected PDF on screen, and previews on a phone or on a large library.

## How Documents compares with Audio's Library and Explore

Audio is the pattern for a library workspace. Where Documents differs on purpose or is still behind:

| Area | Audio | Documents |
| --- | --- | --- |
| Library tabs | Tracks, Albums, Artists, Playlists, Genres, Folders. | All, one tab per type, Folders. Different content, same header, tab strip and collection chips. |
| Folders tab | Storage sections, one card per folder, pager across folders. | **Matches** (see DOC-02a). |
| Explore home | "All audio files", a Storage heading, a volume icon per root, Saved in PORTA. | Storage heading and volume icons now match. **Not matched:** an "All documents" entry and a Saved in PORTA entry in Explore (Saved in PORTA is in the Folders tab). |
| Explore folder | Breadcrumbs, search field inside the folder with an "All audio" chip to widen it, subfolders as list or grid, "N folders · N files". | Breadcrumbs, a "Search this folder" button that opens the search screen, subfolders as a list with counts. **Not matched:** in-place search field, grid choice for subfolders. |
| Header | The banner is the start of the list and returns only at its top; the top is three parts: the banner with the title, the tabs with the two chip rows, and the count with the sort, view and select buttons (or the selection bar). The three move separately: the banner is the start of the list; the tabs and chips return first on scrolling up, as far as the finger moves; the count and buttons come out from under them next (and leave after them on the way down), so a selection can start mid-list; pull a list down at the top to refresh the library. | **Same as Audio** since 2026-12-24 (owner's request: Documents was changed first and Audio was given the same header). Both use `FloatingHeaderScrollView` in `lib/shared/library_floating_header.dart`: a non-floating `NestedScrollView` header (the banner) with the tabs and chips as an overlay that follows the scroll distance; each list hands its count and button row (or its selection bar) up through `LibraryControls` and leaves room for the overlay. Pull to refresh runs the same reload as Refresh library. The Explore workspace has no header to slide. |

## Refinements left

The section now covers reading, finding, organising and making new files from PDFs, Word, spreadsheets, slides and text. What is left is refinement and checking:

- **Check on a phone** (first): the grid and thumbnails, the selection bar and a real text selection to a saved mark, Extract / Rotate / Delete / Merge on real files, the reader view, a slideshow in landscape, Warm and Dim tones, a protected PDF, TalkBack and large text.
- **Needs a decision or a vetted piece first:** turning pages with the volume keys (native key handling); read aloud (an offline speech engine).
- **Page tools:** a flattened copy that contains the marks; adding pictures to a PDF outside Android (it needs a JPEG writer).
- **Marks:** marks for Word, slides and text; marks follow the file's path, not its content.
- **Slides and sheets:** a slide overview with thumbnails, transitions, a bottom formula bar in the spreadsheet.
- **Large text files:** a dragged selection keeps only what is near the screen ([ADR-015](ARCHITECTURE.md#decisions)).
- **Reading:** better reflow for multi-column PDFs, document tabs.
- **File actions, left:** editing a PDF's title and author as a saved copy (PORTA's PDF engine cannot write them; a hand-made writer risks corrupt files, so it waits for an engine that can); converting web pages (HTML) and the old `.doc`, `.xls` and `.ppt` formats to PDF; keeping pictures, tables and fonts when converting Word; printing from inside the PDF and picture viewers; more than one file at a time.

## Preview

Holding a document opens the preview card ([ADR-014](ARCHITECTURE.md#decisions)). PDF, Word and PowerPoint show real pages or slides and the line turns them; a workbook's line moves between sheets (the first 200 rows and 20 columns of each); CSV, text and web pages show their start. PDF over 32 MB and Office files over 8 MB show their details only, as do files that are not on this device.

Video and music previews are described in [ADR-014](ARCHITECTURE.md#decisions).
