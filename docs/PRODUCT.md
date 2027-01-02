# Product and roadmap

What PORTA is for, what a release claim has to meet, what comes next and what is still open before a release.

## Vision
PORTA’s product identity is “Everything you keep, within reach.” BRISK attribution appears in About. The initial app keeps the local viewer and the file library close together.

#### First product — Universal file viewer

Porta gives people a consistent way to open and read the files they already have. A student should be able to select a local file, see a readable preview for a supported format, and return to their files without sending the document to a server. When the format or a particular capability is unavailable, Porta should explain the limitation so the user can decide what to do next.

Local viewing is free and works offline without a required account. Online features (update checks, lyrics downloads, and film and series details from TMDB with the user’s own key; cover art and subtitle downloads later) are opt-in additions that never apply to previewing a local file. None of them sends account, device or location details, with one exception the owner approved: a TMDB search carries the user’s own API token, so TMDB can link the titles looked up to that account, and only a title the user has seen and confirmed is sent. The viewer will preserve originals, use the access the user grants, and minimize local history and diagnostics. Extensible modules let Porta add formats while keeping a shared user experience. The requirements below define the product checks.

Android is the first release platform, and Linux is the secondary testing platform. Windows, macOS, and iOS remain delivery targets. Support claims will be based on evidence for each format and platform.

#### Long-term direction — Digital workspace

Once the viewer is reliable, possible additions include conversion, extraction, annotation, editing, and workspace tabs. Each needs its own requirements, licensing review, and portability checks. Optional online tools would need explicit user action and a clear privacy model. Module boundaries allow these possibilities to be investigated incrementally.

#### Open product decisions

The release name and identifier, licensing, minimum supported OS versions, initial format list, and distribution channels are open. Office compatibility is an early feasibility question because layout fidelity and fully offline rendering can determine release scope. See the [roadmap](#roadmap).

## Requirements
#### Confirmed direction

| ID | Requirement | Evidence expected before a release claim |
| --- | --- | --- |
| R1 | Open supported local files in a read-only viewer. Preserve the original. | Open documented fixtures and verify file content is unchanged. |
| R2 | Core local viewing is free and works offline without a required account or cloud service. Online features are opt-in, off until the user turns them on, go through one gateway and are listed in the network activity screen. | Repeat supported open-and-view flows with networking disabled. With Online features off, a monitored run shows no outbound requests; with them on, requests go only to the listed hosts. `online_gateway_test.dart` and `online_boundary_test.dart` cover the rules. |
| R3 | Protect user privacy and handle untrusted files. Inspect only files the user selects or shares. | Exercise denied access, mismatched formats, corrupt files, and a large fixture. Confirm useful errors and logs free of sensitive filenames and contents. |
| R4 | Include a safe local HTML viewer in the product scope. The standalone Flutter web target is deferred. | Preview a supported local HTML fixture offline and verify remote resource loading and script execution are prevented by the approved renderer policy. |
| R5 | Release Android first, test on Linux early, and preserve Windows, macOS, and iOS as targets. | Keep the runners and record platform-specific build and format checks as each target is exercised. |
| R6 | Use a modular implementation with shared UI and explicit platform boundaries. | Review each feature’s dependencies and document platform gaps and fallbacks. |

#### Recommended release candidates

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

Exact format coverage, encrypted-file handling, permitted HTML behavior, performance budgets, accessibility targets, and minimum OS versions remain release decisions. Advanced conversion, editing, downloading and connected services belong to future product work. See the [roadmap](#roadmap).

## Roadmap

### Phase 1 — Universal Viewer & BRISK Workspace (Complete)

Phase 1 delivered the offline-first universal viewer, shared file-access/library layer, dedicated Images/Audio/Video/Documents workspaces, and the BRISK UI/navigation shell under `com.brisk.porta`. See [Phase 1 baseline](MILESTONES.md#phase-1-baseline) for full details and [Progress](PROGRESS.md) for current verification status.

| Stage | Scope | Status |
| --- | --- | --- |
| Foundation & safety core | Five runners, bounded `FileAccess`, signature `routeFile`, `LocalLibrary`, Android SAF + optional debug `DeviceIndex` | Complete |
| Media & document viewers | Images (+ EXIF/gallery), Audio (+ EQ/lyrics/media session), Video (+ PiP/subtitles/floating), Documents (+ `pdfrx`, sparse `SpreadsheetGrid`, vendored `DOCX`/`PPTX`, static HTML/text) | Complete |
| BRISK redesign & Phase 1 cleanup | BRISK palette & artwork, adaptive `PortaSidebar` / `PremiumDock`, `com.brisk.porta` migration, dead-code removal, unified `ScrollCollapseTracker` | Complete |

### Phase 2 — Release Hardening & New Capabilities

Each approved Phase 2 milestone receives its own focused report under [Milestones](MILESTONES.md) with prerequisites, commands, observed results, and limitations.

| Milestone | Scope | Exit Criteria |
| --- | --- | --- |
| Release hardening (Android beta) | Physical media codec/EQ/PiP + background video/ReplayGain/crossfade/M3U verification, 16 KiB ARM64 runtime check, release signing & notice inventory, accessibility/large-text/TalkBack pass, and Linux desktop parity | Zero open release blockers in [Release readiness](#release-readiness); signed release artifact passes offline verification on target devices. |
| Phase 2 Storage UX & Media Pack | Direct in-app Home Storage/Downloads/SD/USB browsing, Settings storage/folder permissions, shared Android Audio/Video notification & background video toggle, cross-platform M3U import/export, offline desktop video thumbnails, and Audio ReplayGain + crossfade ([Milestone record](MILESTONES.md#phase-2-storage-and-media)) | Clean `flutter analyze`, automated test coverage, APK build/launch verified; interactive media notification/ReplayGain/crossfade device pass tracked under release hardening. |
| Phase 2 Audio music videos, lyrics collection & queue UX | Music videos in Audio (include setting, Android folder heuristic, inline surface), `With Lyrics` collection with persisted user-added offline `.lrc` lyrics, and redesigned Queue header/badges/actions | Clean `flutter analyze`, automated test coverage, APK build/launch verified; interactive music-video, offline lyrics, and queue device pass tracked under release hardening. |
| Phase 2 Stage 3 Audio navigation, folders & glass dock | Theme-matched `BackdropFilter` translucent `PremiumDock` overlay; `NestedScrollView` scroll-away Audio hero vs. floating detail/category/filters/dock; Explore → Back → Library navigation; storage-grouped Audio `Folders` (`Internal storage`, conditional `SD card`) opening inside Library mode | Clean `flutter analyze`, full automated test coverage, and interactive phone verification in light/dark themes. |
| Phase 2 Audio overhaul | Unified Now Playing, landscape vinyl player, lyrics calibration, professional equalizer, file actions with a bin, search and library refinements ([Progress](PROGRESS.md)) | Done and seen on the physical test phone; automated tests pass. |
| Audio feature rounds 1 to 7 | Sleep timer wheels and Stop after this track, Jump to time and A-B repeat, volume boost to 200%, gapless and play together with other apps, listening recap, share track info, copy to / move to | Done. Verified per row in [Progress](PROGRESS.md). |
| Documents rounds D1 to D5 | PDF reading options, page thumbnails and progress slider, grid view, page tools that save new files (Extract, Rotate, Delete, Merge), highlights and notes kept beside the PDF, reader view for PDF and Word, slideshow and speaker notes ([Documents](DOCUMENTS.md)) | Built and tested and committed locally (not pushed). The library, previews and the file actions in the ⋮ menu (Rename, Copy, Delete) have been seen on a phone; the reading screens of D2 to D5 have not. A bin shared by every file type is built and committed locally (not pushed). Print, Convert to PDF and PDF tools (split, make smaller, pages as pictures, extract text) are built and tested but not yet seen on a phone. Refinements left are listed in [Documents](DOCUMENTS.md#refinements-left). |
| Images made solid (G1) | Real thumbnails, date taken, HEIC, a grid by month and a new viewer ([Images](IMAGES.md)) | Built and tested; waiting for the owner's review. |
| Gallery (G2) | Camera photos and clips together by day, with On this day and albums, on its own Home tile | Built, see [Images and Gallery](IMAGES.md#gallery). |
| Gallery redesign (G3 to G7) | Years and Months, Collections with own albums, Memories, a livelier viewer, and WhatsApp pictures if added ([design](IMAGES.md#redesign-approved-2026-12-26-built)) | G3 (Years, Months, Jump to date) G4 (Collections, own albums), G5 (Memories) and G6 (viewer strip, date and motion) built. G7 needs its own approval. |
| Image editor | Crop, turn, straighten, adjust, filters, drawing, text and blur, always saved as a new picture ([Images](IMAGES.md#editing)) | Built and tested. |
| Images browsing | Folder covers, quick filters, pinch sizes, a side handle, drag selection and Locate in storage ([Images](IMAGES.md#interactions)). Next: more formats | Built, tested and seen on a phone. |
| Images tools | Clean up (identical copies, largest), save a smaller or converted copy, slideshow, set as wallpaper ([Images](IMAGES.md#tools)) | Built and tested. |
| Video sections (V1 to V3) | Clips (swipe up, looping), Movies (poster wall, resume) and Music videos. Each needs its own approval | Clips built ([Video](VIDEO.md#clips)). Movies and Series built ([Video](VIDEO.md#movies-and-series)). Clips options and Music videos built; later stages planned ([Video roadmap](VIDEO.md#roadmap)). |
| Clean up for the whole app | Space used, identical copies, large files, downloads, bin, for every kind of file ([design](#clean-up-for-the-whole-app)) | Built and seen on a phone. |
| Continue where you left off | One way to carry on reading, listening and watching ([design](#continue-where-you-left-off-built)) | Built (R1 to R4); R1 to R4 seen on a phone, later changes to it not. |
| Consistency, second round | Search, lists and screens, playlists and collections, player panels ([design](#consistency-second-round-s1-built)) | S1 (lists and screens) built. S2 to S4 not built. |
| Haven (was Audio round 8, Safe folder) | A place behind its own PIN for private files of every type, left out of the gallery, search, Recent and every library, with Move to Haven and Move out ([ADR-008](ARCHITECTURE.md#adr-008--haven-a-locked-place-for-private-files)). Android first. | Built: the lock, files, and the option in every file menu but the image viewer's. Locked, not encrypted, and the app says so. Left: the image viewer's menu. Encryption would be its own approved stage. |
| Release | Signed APK on GitHub Releases built from a version tag ([Releasing](DEVELOPMENT.md#releasing)) | Real signing key created and backed up, secrets added, workflow run once on a tag, and an over-install test on a phone with real data. |
| Online foundation | Opt-in gateway, per-feature switches, a network activity list and the first-launch question, with the update check as the first user ([Architecture](ARCHITECTURE.md#online-access)) | Done in code and tests. From 0.0.2 the update check can download and install a newer release on Android ([ADR-016](ARCHITECTURE.md#adr-016--updates-install-from-inside-porta)); with the daily check on, the download runs in the background. Left: the install step of the update over 0.0.2 (find and download verified on a phone against the published 0.0.3; the actual install was dismissed because Android showed its Open-with chooser instead of the package installer), the background daily download (needs a later release), and an "open the release page" button (needs a safe way to open a link). |
| Download updates over Wi-Fi only | The daily check downloads only over an unmetered connection; no option to turn this off | Built for 0.0.6; not tried on a phone. |
| Online lyrics (built), covers and subtitles | Each is its own stage on the same gateway: lyrics from LRCLIB (done: search and pick for one song, and whole albums and playlists), covers from MusicBrainz and the Cover Art Archive, subtitles later (needs an API key). Each saves its result in PORTA's own storage so it works offline afterwards | Per feature: approved hosts and data sent, a switch, fake-transport tests, a phone check, and the Product and changelog lines. |
| Film and series details | TMDB, one film or series at a time, with the user’s own key; off until switched on by itself. Sends the title the user confirms and nothing else about their files. Kept for six months at most. | Done in code and fake-transport tests. Left: a check with a real key and on a phone. |
| Audio track extras (remainder) | Launcher shortcut for a song or playlist and Set as ringtone | Each needs a check on a phone that can be changed (home screen, ringtone); Set as ringtone also needs the "Modify system settings" permission. |
| The parallel Audio redesign | Another contributor's commits of 2026-12-03 | Closed: the owner rewrote the history and they are no longer on GitHub ([Progress](PROGRESS.md)). |
| Phase 2 feature modules | New user-facing tools and workspace features (scoped per approved brief; see candidates under Future modules below) | Clean `flutter analyze`, automated test coverage, and verified device/desktop smoke checks per module. |
| Additional desktop & Apple runners | Validate native builds, file-access adapters, and packaging on Windows, macOS, and iOS | Native build, file-open smoke check, and platform-specific compatibility matrix recorded per target. |

### Continue where you left off (built)

Why: a Home card for a video or document asks again instead of resuming; music keeps a position only for recordings of 10 minutes or more and loses the queue on restart; cards cannot be removed; Home stops at 12; each section looks different.

- A card tap goes straight to the saved spot, with **Start over**. Opening a file from a list still follows the Resume setting.
- Listening restores the last queue, song and second after a restart, paused.
- Home mixes all kinds. Videos and Documents show the same row for their own kind, on by default. Audio shows the restored mini player, plus a row for unfinished long recordings. Each row can be hidden.
- Every card has a **✕** (Remove from Continue); holding it offers Resume, Start over, Remove, Mark as watched (videos), Locate in storage, File information (owner's feedback, 2026-12-26). The rows are switched in **Settings → Continue where you left off**, all at once or by kind.
- **See all** lists everything with Listening, Watching and Reading filters. **Clear all** there asks first and clears only the filter shown.
- Remove and Clear all only forget the saved spot, never the file, and offer **Undo**.

Build order: **R1** card tap resumes; **R2** remember the music queue (setting "Remember the queue", cleared from Privacy too); **R3** one card with its menu, See all and Clear all in `lib/features/continue/`; **R4** the row in the sections.

### Consistency, second round (S1 built)

Follows the first round (menus, sorting, selecting, dates and messages). Audio is the model: it already has the shared top bar and search screen. Gallery keeps its own design and has a separate, [more interactive plan](IMAGES.md#redesign-approved-2026-12-26-built).

- **S1 Lists and screens:** "Show as grid" and "Show as list" everywhere, remembered (Audio and Video folder views too); one empty, loading and error design; pull down to refresh in every list that can rescan.
- **S2 Playlists and collections:** one create, rename and delete flow. Deleting a whole list asks first; removing one item is immediate, with Undo.
- **S3 Search and Images:** one search screen with recent searches in every section; Images gets the shared top bar.
- **S4 Player panels:** sleep timer, speed, A–B repeat and bookmarks become one design (Audio's), used by Video too. Video keeps "End of this video" and speeds up to 8×.

### Preview without opening

Holding a file shows it in a card over the list: documents, video, music and other files; Space does the same on a computer. Selecting moves to a button on the card. Pictures and Gallery keep hold to select. Looking never changes history, places, counts or the queue.

### Clean up for the whole app

One place that shows what takes up space, across every kind of file, and lets the person remove what they choose (owner's request, 2026-12-26). It grows from the Images clean-up ([Images](IMAGES.md#tools)), the Videos clean-up and Audio's duplicate finder, and uses the shared bin. It is offline and reads only what PORTA may already read.

**Name and entry.** "Clean up", not "optimise" or "boost": PORTA frees storage and does nothing else. It opens from **More → Storage → Clean up** (above Bin), from a row under Storage on Home, and beside Bin in the desktop sidebar. It gets no tile of its own on Home.

**The screen.** At the top, used and free space per storage, then one coloured bar of what takes it up: Images, Videos, Audio, Documents, other files, apps and system, and the free room. Each part is named with its size under the bar, and a kind opens its biggest files. Below, one card per finding with its file count and size, the biggest first. Identical copies claim no size until they have been compared, and cards with nothing in them wait under "Nothing to clear". A card opens a list to choose from.

| Card | What it lists | Comes from |
| --- | --- | --- |
| Identical copies | Byte-for-byte the same file, any kind | Images' comparison, moved to shared code |
| Large files | The biggest files, with filters by kind | Images' Largest |
| Downloads | Files in Download, oldest or biggest first, installers (APK) as their own filter | New |
| Screenshots and screen recordings | By age | Gallery's folder rules |
| Watched videos | Watched and not opened for 90 days | Videos' clean-up |
| Looks like a duplicate | Songs and videos that only *seem* the same; a guess, and said to be one | Audio and Videos |
| Empty or broken | Zero bytes, or a video with no length | Videos' clean-up, extended |
| Bin | What it holds, with Empty bin | The shared bin |

**Rules.**
- Nothing is chosen in advance and nothing is removed automatically or in the background. "Select extra copies" is a button the person presses.
- One copy of every identical set always stays, and each file is compared again just before it goes. The suggested one to keep is the one PORTA knows about (favorite, playlist or collection), then the camera's, then the oldest.
- Deleting uses the usual question, so the bin is the default. **A file in the bin still takes space**, so the result says so and offers "Empty bin to free X", which asks first.
- Haven files are never listed. Hidden files and app media follow the existing library settings.
- No clearing other apps' caches, no uninstalling, no memory "boost".

**Where it works.** Android 11 and newer with All files access sees all shared storage. Otherwise, and on a computer, it covers only the files PORTA's libraries hold, and says so.

**Stages**, each approved on its own:

- **C1:** the screen and its entries, space per storage and per kind, Large files, Bin. Needs two small native queries (free space; totals by kind from the existing index) and no new package or permission.
- **C2:** Identical copies for every kind. The comparison is shared with the Images and Gallery "Clean up", which keep their own screen for now.
- **C3:** Downloads, screenshots and recordings, empty files. Watched videos and look-alikes are cards that open the Videos clean-up and Audio's duplicates.
- **C4 (optional):** make a smaller copy of a large photo or PDF with the existing tools, then offer to bin the original.

**Next (owner, 2027-01-02), one at a time:**

1. Show what you would gain: sizes on the cards, the storage bar and "Empty bin to free X". **Built.**
2. Find more: the folders taking the most space; chat app media (only with All files access); phone and SD card shown separately; Move to SD card beside delete, which never overwrites and removes the original only after the copy is verified.
3. Later: similar photos, said to be a guess, and smaller copies of large videos. The video approach and any package are approved before anything is added.

### More and Settings: one map (built 2026-12-26)

The same groups, in the same order (Images, Videos, Audio, Documents), wherever the app lists them. Chosen with the recommended options while the owner was away; say so if any should differ.

| Where | Groups, in order |
| --- | --- |
| More (phone) and the desktop sidebar | Find · Library (Gallery and the four kinds) · Your files (Favorites, Collections, Haven) · Storage (Clean up, Bin) · Settings |
| Settings | Search in the top bar · General (Appearance, Continue, Library & storage) · Media (Audio, Videos, Images, Documents) · Privacy (Online features, History & data, Haven) · About (App updates, Supported formats, About PORTA). A line under a row shows what the user has set; App updates shows the version |
| A kind's settings page | Playing or Reading (with Gestures, Subtitles and Decoding for video) · Display · Library, only what belongs to that kind · History, with one link to clear it. Images has only Display and Library |
| Home | Hero (smaller once there is something to continue) · Search · Continue · Library · Recently opened · Your files (Favorites, Collections) · Storage (volumes, Downloads, Clean up, Bin) |

- Settings search (`settings_search_screen.dart`) lists pages and the rows people are likely to look for, not every row, and opens the page. `settings_search_test.dart` opens each result and looks for its row, so a renamed row fails the test.
- A dropdown with long options sits under its title, not beside it.
- Folders are one card everywhere (`lib/shared/folder_card.dart`): a picture from inside (Images, Videos, music with artwork) or the folder icon, name, count · size (size only when every file has one), the place only when two folders share a name, a pin when pinned, no arrow.
- Approved by the owner 2027-01: the layout above replaced the first one. Things changed often stay in the players; Settings holds the defaults. Nothing is listed for what is not built, so Privacy holds only Online features for anything that goes online. The Images section keeps that name, as everywhere in PORTA.
- Not done: search does not scroll to the row.

### Consistency and finding your way (2027-01)

Audit of every screen, from the code (owner's request, 2027-01-01). Ranked by how often someone meets it.

| # | Found | Fix |
| --- | --- | --- |
| 1 | In Gallery, Bin, Haven, Clean up and Choose folders sit under the last album in Collections. | Buttons at the top of Collections. |
| 2 | The same pictures clean-up is "Clean up" in Images and "Clean up pictures" in Gallery; Videos says "Clean up videos". | "Clean up pictures" in both. |
| 3 | Starting a selection has two icons, and Sort, View and Select change places between sections. | One icon; Sort, View, Select in that order. |
| 4 | Recent, Favorites and collections share one sort, so sorting Favorites reorders Recent; their selection bar scrolls away. | A sort per list; the bar stays. |
| 5 | Back leaves the screen while choosing files in Haven, a Gallery album cover or PDF pages. | Back ends the choosing first. |
| 6 | Search under More has its own sort and grid controls and forgets both; Audio search forgets its sort. | The shared controls, remembered. |
| 7 | One action, two icons or names (favorite, play next, add to queue, shuffle, pin, file information), "Images settings", and some British spelling. | One of each. |
| 8 | Many pushed screens show a bare line of text when empty. | The shared empty design. |
| 9 | Browse and Recent show a checkbox on every row; the sections use a Select button. | A Select button, checkboxes only while selecting. |

Built (2027-01-01), except: Recent and Favorites' selection bar still scrolls with the list, "File information" still has more than one shape, and the search under More cannot reverse a sort (the phone's index takes only the order's name). It can now select and preview.

Kept on purpose: holding a picture selects in Images and Gallery (holding other files previews), and Gallery has no sort because it is by date.

### Casting and other storage (plan, 2027-01-01)

Asked for by the owner. **Owner's answer (2027-01-01):** all four kinds of storage are wanted (USB, SD card, home network and cloud). Casting should reach many kinds of devices; which ones has not been looked into, so the plan aims for broad coverage. The owner also said "like VLC", so VLC is the [reference](#compared-with-vlc). The [decisions](#decisions-for-the-owner) below are open except where marked.

**A plan only: nothing here is approved or built, and no package is added.** Each feature that uses the network needs its own approved stage ([rules](../AGENTS.md#product-and-architecture)). Effort is relative: **S** no new network code, **M** one protocol with its screens and tests, **L** that plus native libraries, accounts or outside review.

**Since built (2027-01-02): casting video to DLNA TVs**, under **Home network** (ADR-020): video player → Cast to TV. The TV gets an address on the phone for that one file and, if the person chooses, its title. Audio, photos and subtitles are not cast; AirPlay and Chromecast are not built.

#### Casting to a TV

| Option | Android, Linux, Windows | Package and licence | Effort |
| --- | --- | --- | --- |
| **Screen mirroring** or a cable | Android: a button that opens the system's cast panel (not every phone has one). Windows: Win+K. Linux: a separate app such as GNOME Network Displays. | None. No network code in PORTA. | S |
| **DLNA/UPnP** (most smart TVs) | All three. | A small client of our own (SSDP and SOAP; `xml` is already a dependency), or [`dart_cast`](https://pub.dev/packages/dart_cast) (MIT, young: 0.8.1, 4 likes). | M |
| **Chromecast** | All three. | Google's Cast SDK is proprietary, needs Google Play services and is Android only, so not for a free app. The open way speaks the protocol directly, as VLC does; it is unofficial and can break. Own code or `dart_cast`. | M to L |
| **AirPlay** | No Apple sender library for these systems. | The protocol is reverse-engineered. `dart_cast` sends video by address only; its AirPlay 2 is unverified and never tried on an Apple TV. | L. Last. **Kept in the plan, not built (owner, 2027-01-02):** it waits for an Apple device to test with. A sender without pairing is expected to be refused by newer devices (unverified). |

**Which devices each reaches.** No one method reaches everything, so broad coverage means one "Cast to" list fed by several methods, each behind the same interface. This table is mostly from third-party pages, not maker specifications; check a real model before promising it.

| Device | Mirroring | DLNA | Chromecast | AirPlay |
| --- | --- | --- | --- | --- |
| Chromecast, Google TV, TVs with Google Cast | Depends on the phone; not Win+K | Usually only with an app | Yes | Some |
| Samsung and LG TVs | Yes | Many; check the model | Some newer models | From about 2018 |
| Roku | Many models | Not confirmed | No | Many models |
| Fire TV | Most | Not confirmed | No | TVs with Fire TV built in, not the sticks |
| Apple TV | No | No | No | Yes |

Fire TV also has Amazon's Matter Casting, not looked into here. Speakers that take DLNA or Chromecast come with the same work.

**What a TV plays.** PORTA converts nothing today; VLC does while casting (see below).

- **Chromecast** [documents](https://developers.google.com/cast/docs/media) MP4, WebM, MP2T, MP3, OGG and WAV. **No MKV, AVI or MOV.** H.264 on every model; HEVC, VP9 and AV1 only on some. Photos show at 720p at most. Subtitles must be WebVTT or TTML, so SRT needs converting and ASS loses its styling.
- **DLNA** differs from TV to TV. Ask the TV what it accepts and say plainly when it will not play a file.
- For anything else, offer mirroring.

**How the TV gets the file** (DLNA and Chromecast): it fetches it from a small web server inside PORTA, which therefore must:

- run only while casting, on the home network interface, never mobile data, on a random port;
- give out only the chosen file and its subtitle, at a long random address with no file name and no listing;
- answer only the chosen TV, only to read, and stop when casting ends;
- refuse Haven files.

The stream is **not encrypted** (a TV will not accept a certificate PORTA makes itself), so others on the same network could see it. Chromecast's own connection uses a certificate that cannot be checked the usual way.

**Android 17** [blocks the local network](https://developer.android.com/privacy-and-security/local-network-permission) for apps that target it, until the person grants `ACCESS_LOCAL_NETWORK` ("Nearby devices"). PORTA targets Android 16 today, so this starts when the target moves. Google's permission-free route for casting is part of the Cast SDK. A system device picker also lets an app connect to the one device chosen, but Google does not say whether that TV may then connect back.

#### Other storage

**Already there, each needing a check before we say so:**

- **SD card and USB drives, Android:** listed on Home and Browse and updated when inserted or removed. [Milestones](MILESTONES.md) still lists the USB plug and unplug check by hand as open.
- **Linux and Windows:** USB drives, shares mounted by the system (Linux file manager, Windows `\\server\share` and mapped drives) and cloud sync folders are ordinary folders.
- **Android:** the system picker lists any app that offers files, including some cloud and network-share apps. Opening one file should work; granting a whole folder depends on the app.

| Source | What building it takes | Package and licence | Effort |
| --- | --- | --- | --- |
| **WebDAV, Nextcloud** | HTTPS. Nextcloud's [login flow](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/LoginFlow) gives an app password; no registration. | Own client, or [`webdav_client`](https://pub.dev/packages/webdav_client) (BSD-3, no release in about two years). | M |
| **SMB** (routers, NAS, Windows shares) | Android needs it most; desktops mount shares themselves. | [`dart_smb2`](https://pub.dev/packages/dart_smb2) (BSD-3; uses libsmb2, LGPL-2.1, fetched at first build; SMB 2 and 3). | L |
| **SFTP** | Must check and remember the server's key: the package accepts any key unless told. | [`dartssh2`](https://pub.dev/packages/dartssh2) (MIT). | M |
| **FTP** | Plain FTP sends the password unprotected, so warn; VLC offers it. | [`ftpconnect`](https://pub.dev/packages/ftpconnect) (MIT, also FTPS). | S to M |
| **Google Drive** | A Google Cloud project, a privacy policy page and Google's review. With `drive.file` PORTA sees only files the person picks; browsing all of Drive needs a [restricted scope](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification): stricter review, and a yearly security assessment if the data passes through a server (PORTA has none). | REST over HTTPS. | L |
| **Dropbox** | App registration; sign-in with PKCE. Starts limited; after 50 linked users there are two weeks to [apply for production](https://www.dropbox.com/developers/reference/developer-guide). | REST over HTTPS. | M |
| **OneDrive** | Microsoft app registration. Personal accounts can consent; verifying the publisher needs a work or school account. | REST over HTTPS. | M |

Saved passwords and tokens go only into the system's protected storage (Android Keystore, the Linux keyring, Windows Credential Manager), never into settings or logs. Remote places start read-only, with no syncing.

#### Compared with VLC

VLC 3.0 is the released line; 4.0 is not released. Read from VLC's [release notes](https://www.videolan.org/vlc/releases/3.0.0.html) and its source ([3.0](https://github.com/videolan/vlc-3.0), [development](https://github.com/videolan/vlc)), not tried here. It is a reference for what to offer; its code is not copied (PORTA is MIT).

| VLC 3.0 | PORTA today | In the plan |
| --- | --- | --- |
| Casts to Chromecast only, and converts what the TV cannot play | No casting | Chromecast step 2; conversion later |
| Casting to DLNA TVs is only in the unreleased 4.0 code | No | Step 3; needed to reach most Samsung and LG sets |
| No AirPlay casting of its own | No | Step 4 |
| Browses SMB, FTP, SFTP and NFS shares | Only what the system mounts or a picker app offers | SMB step 2; SFTP and FTP step 3; NFS only if asked |
| Browses UPnP/DLNA media servers | No | **Added**, step 2 |
| Plays a network stream address (web, HLS, RTSP, FTP and more) | No | **Added**, step 1; approved |

What PORTA's engine can already do on Android, from its [build settings](https://github.com/media-kit/libmpv-android-video-build/blob/v1.1.7/buildscripts/flavors/default.sh) (not tried on a phone):

- **Streams:** HTTP, HTTPS, HLS, RTSP, RTMP, RTP, SRT and FTP addresses play with no new package. So does a file on a DLNA server, which is served over HTTP. On Linux it depends on the system's FFmpeg.
- **No SMB or SFTP.** PORTA would fetch the bytes itself and hand them to the player through a server on the phone that only the phone can reach.
- **No conversion.** It has no video or audio encoders and writes no containers. Converting as VLC does means Android's own encoders (for example [Media3 Transformer](https://developer.android.com/media/media3/transformer/supported-formats); whether it can feed a TV while converting is not established) or our own engine build, and FFmpeg on a computer. A large stage of its own, **left for later** by the owner; until then a TV plays only what it already understands.

A stream address can reach the internet. The owner approved it ([ADR-021](ARCHITECTURE.md#adr-021--typed-stream-addresses-yes-conversion-while-casting-not-yet)): the person types it, it works only while switched on, and a playlist file must never make PORTA fetch anything on its own.

NFS has one young package, [`flutter_nfs`](https://pub.dev/packages/flutter_nfs) (Android and macOS only; its licence needs checking, as libnfs is LGPL).

#### Rules these would change

| AGENTS.md today | What changes |
| --- | --- |
| HTTPS only, to hosts listed per feature | TVs and home servers are found or typed by the person, and DLNA, Chromecast media, SMB and SFTP are not HTTPS. Proposed: a second gate in `lib/features/online/` that allows only the device or server the person chose, off until switched on, listed in network activity. |
| Never a file name or path | Browsing a server sends paths to that server and nowhere else. A TV gets the file and, if wanted, its title. |
| No account details | Storage sign-in is an account, an exception like the TMDB token. |
| Only `lib/features/online/` opens connections | A package that opens its own would pass `online_boundary_test.dart` unseen, so each needs a wrapper there and a review. |
| PORTA only makes requests | Casting makes PORTA answer requests, for the first time. The Android manifest also says no unencrypted traffic; the exception must be written down. |

Opening local files stays offline and unchanged.

#### Recommended order

Casting and storage can run side by side, apart from the gate both need. Following VLC moves Chromecast ahead of DLNA casting and SMB ahead of WebDAV.

| Step | Casting | Network places and storage |
| --- | --- | --- |
| 1 | The button to the system's cast panel (S, no rule changes). | Try SD card and USB on hardware, and cloud apps in the system picker (no new network code). Open a network stream address (S, approved). |
| 2 | Chromecast, with the gate and the file server (direct play only). | Browse DLNA media servers (M), then SMB (L). |
| 3 | DLNA casting, sharing the discovery code. | SFTP and FTP; WebDAV and Nextcloud. |
| 4 | AirPlay, once there is a device to test with. It adds mainly Apple TV, and Roku without mirroring. | Direct Dropbox, OneDrive and Google Drive sign-in, if the picker and sync folders are not enough. |
| 5 | Later, not yet: conversion for what a TV cannot play (L). | NFS, only if asked for. |

Step 1 was built on 2027-01-01: **Cast screen** in the video player and **Open a stream address** on Browse ([ADR-021](ARCHITECTURE.md#adr-021--typed-stream-addresses-yes-conversion-while-casting-not-yet)); neither has been tried on a phone. From step 2, browsing DLNA media servers was built on 2027-01-02 (**Media servers** on Browse), not yet tried against a real server.

#### Decisions for the owner

1. ~~May PORTA talk to devices on the home network?~~ **Yes** (2027-01-01, [ADR-020](ARCHITECTURE.md#adr-020--porta-may-talk-to-devices-on-the-home-network)): opt-in, through a second gate.
2. Chromecast through the unofficial open protocol, or no Chromecast? Without it, Google TVs get only mirroring or DLNA through an app.
3. Is unencrypted streaming at home acceptable, with a warning?
4. Write our own DLNA and Chromecast code (recommended: less to trust), or add `dart_cast`?
5. Which share protocols, and read-only at first (recommended)?
6. Cloud: are the system picker and sync folders enough, or is direct sign-in wanted too? If so, for which services, and who holds the developer accounts?
7. Which TVs, sticks or network shares can be used for testing?
8. ~~May PORTA open a stream address the person types, including on the internet?~~ **Yes**, while switched on (2027-01-01, [ADR-021](ARCHITECTURE.md#adr-021--typed-stream-addresses-yes-conversion-while-casting-not-yet)).
9. ~~Conversion while casting?~~ **Not yet** (same decision).

Facts checked online 2027-01-01; check them again when a stage is approved.

### Themes and languages

Asked for by the owner (2027-01-01). Themes are built; languages are still a plan. Counts below are from the code on 2027-01-01 by text search, so rough.

#### Themes

Settings → Appearance has System, Light and Dark, a black background for the dark theme, and six accents: Ember (the default), Rose, Violet, Blue, Teal and Green. It is a fixed set, not a colour picker, so that `theme_test.dart` can check text contrast in every combination.

- The video player, thumbnails, picture viewer and editor, lyrics screen and Home's banner are drawn on dark, so they use the accent's dark shade.
- Now Playing keeps the colours of the cover, or its own named themes. Page tones, drawing and highlight colours and the launcher icon do not change.

#### Languages

- **Today:** English only, written into the code: at least about 1,800 pieces of text in 155 of 376 files, and 35 hand-made plurals. Messages built without a screen (errors), Android's notification and app names, and the Linux desktop entry count too.
- **Change:** Flutter's [localization](https://docs.flutter.dev/ui/internationalization) with one text file per language. `material_ui` and `cupertino_ui` bring their own translated labels and delegates, which are the ones to use, and already depend on `flutter_localizations` and `intl`. Dates and sizes are in one place (`shared/file_labels.dart`). Tests can stay in English.
- **Right-to-left** (Arabic, Hebrew and others): standard widgets turn around by themselves, but about 290 spots position things by left and right and need direction-aware forms, against 19 that already mention direction. Seek bars and playback buttons stay left to right. How a document's own text reads is a separate matter.
- **Fonts:** the bundled Inter and Plus Jakarta Sans do not cover every script; check how the system's fallback fonts fit.
- **Effort:** L, and M more for right-to-left. It touches most screens, so do it when little else is changing; from then on all new text goes into the language files.
- **To decide:** which languages first; right-to-left in the first round or later; who checks each translation (a person who reads the language should, before it ships); follow the phone's language, with a choice in Settings.

### Future modules (the digital workspace)

The next release work belongs to the universal viewer. Fix or formally scope Android video on physical hardware, write a supported-format and platform matrix, complete notices and signing, and verify native memory and 16 KiB compatibility. The BRISK workspace roadmap follows those gates.

| Future module | Required decisions and prerequisites | First measurable increment |
| --- | --- | --- |
| Local conversion | Choose a narrowly supported, redistributable offline engine. Design save-as and cancellation. | Convert a fixture locally and verify the input stays byte-identical. |
| Metadata editing | Agree on writable formats and permissions. Require explicit edits, previews and safe export. | Round-trip a representative file with the requested metadata change and no payload damage. |
| Downloading | Set an explicit user-requested network and save policy. Design cancellation, progress and a permission review. | Download a known test file to a user-selected location with visible progress and cancel behavior. |
| Private Space | Review the threat model, key storage and recovery, locking, migration and deletion. | Independently verify a prototype on physical devices before describing the feature as protected. |
| Network locations and cloud ([plan](#casting-and-other-storage-plan-2027-01-01)) | Define opt-in credentials and sync boundaries, conflict behavior, and offline fallback. | Validate one provider on test data after explicit authorization and privacy review. |
| Document editing | Select a supported format and engine. Assess fidelity, undo, and exports before modifying originals. | Open, edit and save a copy of a test document while preserving the source. |

## Release readiness

PORTA 0.0.1 is published on GitHub Releases, signed with the owner's key; 0.0.2 is being prepared. What waits for a phone, a Linux check or the owner is listed in [Where things stand](PROGRESS.md#where-things-stand).

### Release checklist

- [ ] **Physical video.** MP4 picture and sound, background audio and Clips have been seen on one Android 14 phone. Wider codecs and containers, a second GPU family and the renderer choice are still open (procedure below). The API 35 emulator's default renderer fails; MediaCodec works there.
- [ ] **Identity and signing.** `com.brisk.porta`, distributed as signed APKs through GitHub Releases. Release builds sign with the key named in `android/key.properties` (outside Git) and warn and use the debug key without it. Left: the owner's two backups of the key, and the over-install check. A store release would need its own plan. [Android app signing](https://developer.android.com/studio/publish/app-signing)
- [ ] **Packaged notices.** Produce an inventory by release artifact and ABI. Include exact binary origins, versions, hashes and upstream notices as well as Dart package licenses. Confirm corresponding-source and redistribution obligations for the actual native build configurations. Select the project license before distribution. **2026-12-26 (0.0.2):** office fonts, libmpv/FFmpeg and PDFium notices are on the licences page; per-ABI versions and hashes are still to be listed.
- [ ] **16 KiB compatibility.** The Milestone 13 debug APK passed ZIP alignment and all 12 included ELF entries’ load-segment alignment. It has a complete x86-64 emulator payload and partial ARM payloads. **2026-12-26:** the 0.0.2 arm64 release APK passed both alignment checks; no 16 KiB device yet. Verify the production AAB alignment request and resulting APK splits, then test the intended build on an ARM64 device reporting `adb shell getconf PAGE_SIZE` as `16384`. Use a true 16 KiB run without page-size compatibility mode masking issues. Exercise startup, PNG/BMP, PDF rasterization, audio, video and reopen. [Android 16 KiB guidance](https://developer.android.com/guide/practices/page-sizes)
- [ ] **Permissions and offline behavior.** Release builds declare All files access (ADR-005), and `test/manifest_test.dart` lists every permission. It requests `INTERNET` only for Online features, with cleartext traffic off, and nothing outside `lib/features/online/` uses the network. Inspect the merged production manifest. Repeat representative local file opens without an external route. Android picker, Recent grant cleanup and system Open with and Linux picker and Recent reopen have prior evidence.
- [ ] **Platform claims and reproducibility.** Keep Office labelled as a simplified preview and HTML as static content. Complete the Linux Back and manual accessibility checks before claiming complete desktop interaction coverage. Windows, macOS and iOS still need native builds and access checks. The verified Gradle Wrapper is present. Fresh-clone build reproducibility remains open.

### Physical Android video procedure

1. Use a physical ARM64 Android device on an intended supported OS. Record model, Android build, SoC/GPU, page size and the app artifact and renderer settings. If available, repeat on a second GPU family.
2. Use one profile build with the default renderer and a second otherwise matching build with `PORTA_ANDROID_MEDIACODEC=true`. Keep Impeller and the fixture constant. Select the same local H.264/AAC MP4 used for the controlled comparison. Use airplane mode and the Android system picker.
3. Capture two separated playback frames and check for visible motion and correct audio. Exercise pause/resume, seek, rotation, fullscreen, Home/return and Back. Record codec/container, whether real pixels changed, errors such as EGL or MediaCodec failures, and whether the view can reopen. Repeat for the codecs intended for release.
4. Treat a black picture or broken controls on the default path as a failed check. If only the alternate path passes, investigate and choose a shipping renderer before declaring the release gate closed.

### Notice evidence from the debug artifact

| Component | Evidence and follow-up |
| --- | --- |
| Inter and Plus Jakarta Sans | Both OFL texts are packaged as Flutter assets, and startup registers them with the license page. |
| Dart and Flutter packages | The compressed Flutter notices include identifiers for the Office, media and PDF wrapper packages. Record the resolved graph and licenses for the chosen release. Wrapper notices do not establish native dependency coverage. |
| Office fallback fonts | The APK contains 20 Office font assets. The engine's `THIRD_PARTY_LICENSES.md` identifies Liberation, Carlito and Caladea under OFL 1.1. The compressed Flutter notice bundle had no matching family names and the engine notice was not packaged as a separate asset. Include the applicable upstream font notices and check the final package. |
| Android playback | `media_kit_libs_android_video` 1.3.8 pins upstream Android libmpv build v1.1.7. Map exact artifacts and inspect mpv, FFmpeg and bundled codec dependency notices and build options. [Native build release](https://github.com/media-kit/libmpv-android-video-build/releases/tag/v1.1.7) |
| PDF and Linux native runtime | `pdfium_dart` 0.4.4 pins PDFium Chromium 8125. Include PDFium and bundled third-party notices beyond the Flutter wrapper. If Linux distribution ships libmpv or other native libraries, audit that distribution payload separately. [PDFium binaries upstream](https://github.com/bblanchon/pdfium-binaries) |

The [roadmap](#future-modules-the-digital-workspace) tracks advanced modules after the viewer release checks.

### Follow-up Gates from Phase 1 Development

- **Physical Android checks:** Confirm wider video codecs/containers, hardware equalizer filters (`equalizer`, `bass`, `pan`, `stereotools`), Android PiP transitions, and lock-screen/Bluetooth media buttons on release devices. Physical MP4 picture/sound, background audio, Back navigation, and basic PNG/JPEG/PDF/TXT/HTML/DOCX/XLSX/PPTX opens were smoke-checked on Android 14 (`A202SH`).
- **Shared storage & device index:** release builds declare `MANAGE_EXTERNAL_STORAGE` (All files access, Android 11 and newer; see ADR-005). The person turns it on in Android's settings page, and until then PORTA works with the system picker and authorized folders. Verify removable SD/USB volumes and provider revocation on physical hardware before expanding storage features.
- **Documents & vendored Office engine:** `office_viewer_engine_dart` is vendored in `third_party/office_viewer_engine_dart` (MIT; bundled fonts under OFL 1.1). Include engine and font notices in release packaging, benchmark larger XLSX/DOCX/PPTX documents, and validate pinch-zoom and reference layout fidelity on physical Android hardware.
- **Audio remediation & scroll-collapse checks:** Confirm hardware equalizer availability on target phones and complete interactive swipe/Back regression checks for the `PremiumDock` and workspace scroll-collapse behavior.
