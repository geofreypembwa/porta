# PORTA Documents — screen implementation matrix

Status words ([Phase 1 baseline](../milestones/phase-1-baseline.md)): **Implemented, tested** (connected to real behaviour and covered by a named automated test), **Implemented** (no dedicated test), **Partial** (the row says what is missing), **Not implemented** (nothing is shown). Device accessibility and layout-fidelity checks remain tracked in [Release readiness](RELEASE-READINESS.md).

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
