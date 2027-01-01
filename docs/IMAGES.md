# PORTA Images and Gallery — design and capabilities

Images is the complete list of pictures on the device. Gallery is the place for memories: camera photos and clips together, by date. The rule that separates them is [ADR-007](ARCHITECTURE.md#adr-007--libraries-and-experiences).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Gallery gets its own tile on Home. Images and Videos stay complete lists by file type. | Owner decision, 2026-12-24 | A library finds a file; an experience enjoys it. The same file may appear in both and is never copied. |
| Gallery starts with the camera's files (`DCIM`) and the person can add folders. | Owner decision, 2026-12-24 | Memes, screenshots and downloads would bury the memories. |
| Images and Gallery are built before the video sections (Clips, Movies, Music videos). The landscape player stays as it is. | Owner decision, 2026-12-24 | Images was the weakest area; the landscape layout and buttons are right. |
| Pictures open as a grid without names, newest first, under month headings. | Engineering recommendation | People recognise a picture, not `IMG_20240501.jpg`. The list view keeps names, size and date. |
| The date of a picture is the camera's date, then a date in its name, then when the file last changed. | Engineering recommendation | Copying or restoring a phone resets the last one for every photo. |
| Android makes thumbnails and reads HEIC; no new package. | Engineering recommendation | The system decoder reads every format the phone supports and scales while decoding. |
| Finding and moving through pictures comes before new tools: folder covers, quick filters, pinch sizes, a month handle and drag selection. | Owner approval, 2026-12-25 | A big collection was hard to move through. |
| The grid is one widget for Images and Gallery (`lib/shared/picture_timeline.dart`). | Engineering recommendation | Pinch, the side handle and selecting behave the same in both. |
| The picture viewer gets an editor. An edit is always saved as a new file. | Owner request, 2026-12-24; saving as a copy is PORTA's rule | Files are never overwritten, so an edit can never cost someone the original. |
| The editor draws with Flutter and Android's JPEG writer; no new package. | Engineering recommendation | One function (`paintEdited`) draws both the screen and the saved file, so they match. |

## How it works

```
Home → Images ──► ImagesWorkspace ──► ImageLibrary ◄── DeviceLibrary (index, 500 a page)
                    │                     │   ◄── LocalLibrary, desktop folders
                    │                     └── ImagePlatform.datesTaken ──► ImageStore (dates by file version)
                    ├── ImageThumbnail ──► ThumbnailImage ──► ImagePlatform.thumbnail ──► ImageSupport.kt
                    └── ImageViewerScreen (pages) ──► ZoomableImage
```

- **Thumbnails:** `ImageSupport.kt` scales the short edge to 320 pixels and keeps the result in the app cache (150 MB, oldest out first, `ThumbnailCache.kt`, shared with Video). Elsewhere the picture is decoded in Dart. Six load at a time, the newest request first, and one that scrolled away before it started is dropped.
- **Dates:** read in the background, 50 files at a time, once per version of a file (its size and change time), and kept in `porta-images-dates-v1.json`. The list is reordered and the dates saved after every 1000 files and at the end.
- **During a device scan** the index holds only what it has reached (`DevicePage.partial`), so pictures listed before stay until the scan ends, unless the file has gone or its folder is left out.
- **New photos:** opening Images, or coming back to it from another app, starts a device scan when the last one is over a minute old (`DeviceLibrary.refreshIfOlder`); pulling the list down always does. A scan the person paused stays paused.
- **Viewer:** pages follow the finger. One page is ready on each side at a smaller size (1600 pixels); only the current one is loaded at up to 4096. While zoomed or pinched, movement belongs to the picture.

## Interactions

- **Grid and list:** tap opens, long press selects. The selection bar has Select all and Actions (Favorites, collection, Share, Copy, Move, Delete to the shared bin), and acts only on what is shown.
- **Dragging to select:** in the grid, touch and hold a picture and drag. Everything from there to the finger is selected, and dragging back gives it up again. Starting on a selected picture takes away instead. Near the top or bottom the list moves along. While selecting, the circle beside a month selects that month.
- **Picture size:** pinch, or the View menu (Large, Medium, Small, List), which also serves a mouse, a keyboard and a screen reader. The size is remembered.
- **Moving fast:** in a long grid a handle at the right edge jumps through it, and names the month, letter or size it has reached, following the order.
- **Quick filters:** Camera (`DCIM` without screenshots), Screenshots (by folder or name), GIFs and Over 10 MB, beside Favorites on All images. A filter that would show nothing is left out. Over 10 MB starts largest first.
- **Folders:** cards with the newest picture and the count. Camera, screenshots, WhatsApp and Downloads folders come first, then the rest by name; two folders with one name say which folder they are in. The same cards serve Gallery's albums.
- **Sort:** Date, Name or Size; choosing the current one again turns it around.
- **Viewer:** swipe for the next picture, pinch or double-tap to zoom (100% to 800%), tap to hide the bars, drag down to close. The bar holds Share, Favorites, Rotate (view only), Edit, File information, More (zoom, Add to a collection, Open with…, Copy to…, Move to…, Rename file, Locate in storage, Move to Haven) and Delete.
- **Keyboard:** ←/→ pictures, +/− zoom, 0 fit, R rotate, Esc close, Ctrl+K search.

## Tools

Code: `lib/features/images/tools/`.

- **Clean up pictures** (a chip on All images, and a button in Gallery's Collections): **Same pictures** lists files that are byte for byte identical, compared only among files of one size. Links to one file count once. The camera's copy, else the oldest, is suggested to keep. Nothing is chosen until the person chooses it, one copy of every set always stays, and each file is compared again just before it goes. **Largest** lists the 100 biggest pictures. Both delete through the usual question, so they go to the bin unless the person says otherwise. Edited or resized versions are not "the same" and are not listed.
- **Save a copy** (viewer menu): the size as shown or a longest side of 2048, 1280 or 640, as JPEG (Android) or PNG, beside the original. A JPEG keeps the camera's date, leaves out the place, and puts white behind transparent parts. It is also how a HEIC photo becomes JPEG.
- **Slideshow** (viewer menu): each picture for four seconds, round again after the last, bars hidden and screen kept on. A tap ends it.
- **Set as wallpaper** (viewer menu, Android): home screen, lock screen or both. It uses `SET_WALLPAPER`, which Android grants on install and which reads nothing.

## Editing

Code: `lib/features/images/edit/`. **Edit** is in the viewer's bar, for pictures PORTA reaches by path. It is absent for GIF, which would lose its movement, and for files opened through the system picker.

- **Crop:** drag a corner, a side or the middle; Free, Original, 1:1, 4:3, 3:4, 16:9 and 9:16; Rotate, Flip and Straighten (up to 45° each way, growing the picture so no corner is empty).
- **Adjust:** Brightness, Contrast, Colour and Warmth. **Filters:** Vivid, Warm, Cool, Fade, Sepia, Mono and Noir. Touch and hold the picture to see it without them.
- **Draw:** pen or highlighter in seven colours and any width. Lines belong to the picture, so they turn and crop with it. The **Blur** brush hides what it is drawn over, such as a face or a number plate: under the line the picture is averaged down to sixteen points across its shorter side, so the detail is gone from the saved copy rather than smeared. The line is four times the pen's width, and Width makes it wider.
- **Text:** tap the picture to add words (up to 200 characters), drag them to move them, tap them to change or remove them; size and seven colours. They keep their place when the picture is turned or mirrored and always read upright, with a soft shadow so they show on light and dark.
- **Undo and Redo** cover every step. Leaving with changes asks first.
- **Save copy** writes `name edited.jpg` beside the original (`(copy)`, `(copy 2)` when taken) and shows it as the next picture. On Android photos become JPEG at quality 95 with the camera's date, make and model. **The place is left out**, so a shared copy does not give it away. Elsewhere, and for PNG, WebP and BMP, the copy is a PNG, which holds no camera date.
- **Limit:** edits work on what the viewer shows, so a picture over 4096 pixels on its long side is saved at 4096, and the message says so.
- **Not in it:** fonts, turning words, stickers, removing objects.

## Formats and limits

| Format | Android | Linux and Windows | iOS and macOS |
| --- | --- | --- | --- |
| JPEG, PNG, GIF, WebP, BMP | Opens | Opens | Opens |
| HEIC, HEIF | Android 9 and later | A message says it cannot be shown | Expected, not verified |
| AVIF | Android 12 and later | A message says it cannot be shown | Expected, not verified |
| TIFF, SVG | Listed, not opened | Listed, not opened | Listed, not opened |

Files up to 64 MB (24 MB when opened on Android), 120 million pixels for JPEG and 50 million for the others. The original is never changed; an edit is a new file.

### Opening almost every picture (plan, 2027-01-01)

Owner request, 2027-01-01: "almost all file types, everything within your reach". Rules: offline, no file is changed, every file is untrusted and size limited, and a new package needs the owner's approval. What was checked on this PC's engine: it reads ICO, CUR and WBMP and plays animated GIF, WebP and APNG; it does not read TIFF, PSD, TGA, PNM, QOI, PCX or AVIF.

| Order | Format | What the person sees | Engine | Package | Effort |
| --- | --- | --- | --- | --- | --- |
| 1 | ICO, CUR, WBMP | The picture (the largest size in an icon) | Flutter | None | Small |
| 1 | Animated GIF, WebP, APNG | Plays. Edit is not offered, as it would keep one frame | Flutter | None | Small |
| 2 | TGA, PBM/PGM/PPM, QOI, PCX | The picture | PORTA's own readers | None | Small |
| 3 | PSD, PSB | The flattened picture saved in the file, else its small preview | PORTA's own reader | None | Medium |
| 3 | KRA, ORA, ICNS | The flattened picture or largest icon inside | PORTA's own reader, `archive` | None | Small |
| 4 | Camera RAW: DNG, CR2, CR3, NEF, ARW, ORF, RW2, RAF, PEF, SRW | The JPEG the camera stored inside, marked as a preview. PORTA does not develop RAW | PORTA's own reader | None | Medium |
| 5 | TIFF | The first page: uncompressed, PackBits, LZW or Deflate; 8 and 16 bit, palette and black and white. Fax and JPEG compression say they cannot be shown | PORTA's own reader | None | Medium |
| 6 | SVG, SVGZ | The drawing, zoomable. Nothing outside the file is loaded and no script runs | `flutter_svg` | **Needs approval** | Small |
| 6 | EXR, fax and JPEG TIFF | The picture | `image` | **Needs approval** | Small |
| Phone | HEIC, AVIF | Verify on a phone with test files. HEIC needs a sample this PC cannot make | Android | None | Small |
| Later | JPEG XL, JPEG 2000, HDR, DDS; AVIF and HEIC on Linux | Listed, not opened. Whether the libmpv PORTA already bundles can decode them is to be tried | To be decided | Maybe none | Unknown |

Packages to approve:

- **`flutter_svg`** (MIT, flutter.dev) with `vector_graphics`, `vector_graphics_codec`, `vector_graphics_compiler` and `path_parsing`. New downloads. Its compiler takes `<image>` only from `data:` addresses and ignores `<script>` (read in its parser's source). It depends on `http`, which PORTA's build already holds; PORTA would call only the string loader, and `online_boundary_test.dart` still guards the app's own code. Their licences are to be read when added.
- **`image`** (MIT), optional. Already in the build through `media_kit` and `pdfrx`, so nothing new is downloaded; it would become a direct dependency.

## Gallery

Code: `lib/features/gallery/`. Gallery has no scanner, index or copy of its own: it joins what Images and Videos already know (`GalleryServices.known`) and leaves out what is in the bin or in Haven (`Bin.isAway`).

- **What it shows:** `DCIM` on every volume, without screenshots and screen recordings, plus folders the person chooses. The camera can be switched off. A chosen folder brings the folders below it. On a computer, adding a folder also adds it to Images and Videos, because they do the looking.
- **Remembered:** the camera switch, the folders, the picture size, each album's cover and pin and the hidden memories (by date), in `porta-gallery-v1.json`, which is left out of Android backups. Favorites are the shared ones.
- **Photos:** day headings (month headings at the smallest size), no names. Pinch or the Picture size menu changes the size and keeps the place; the handle at the right jumps by month, and touching, holding and dragging selects, as in Images. **On this day** (faded while selecting) shows the same date in earlier years; 29 February is shown on the 28th when a year has no 29th.
- **Years, Months, All:** a switch floating over the Library tab, hidden while selecting. A year card opens its months, a month card opens All at its newest day. All keeps its place when you switch away and back. **Jump to date** shows the newest picture of that day or before it. Pictures without a date are only in All. The dates on screen are under the title.
- **Collections:** Pinned (Favorites, Camera, Clips and pinned albums), Albums, Folders (each added one; "Take out of Gallery" only forgets it). Buttons at the very top, reachable without scrolling, open Bin, Haven, Clean up pictures, Choose folders and Show hidden memories; Memories come next.
- **Albums** are PORTA's collections that hold a photo or clip, or nothing yet; they also show what lies outside Gallery's folders. **New album** picks pictures in All, then asks for a name. An album can be renamed, pinned, given a cover (tap a picture) and deleted, which asks first and touches no file. A collection holds 500 files. Clean up covers all pictures, as in Images.
- **Memories** come from dates: On this day (also above All), the same month last year (5 pictures or more), a busy day older than a week (8 or more, another each day) and last year (12 or more). At most 20, oldest first. A story shows a photo for 5 seconds and a clip for up to 15; a tap goes on, one in the left third goes back, holding or Pause stops it, and Hide remembers only the date.
- **Selecting:** long press, or Select; the circle beside a day selects that day. Actions are the ones Images and Browse use. Back ends the selection.
- **Viewer:** the Images viewer (`ImageViewerScreen.browse`), with `ClipPage` for clips through `otherPage`. A tapped clip plays at once and one swiped to waits for a tap. It uses PORTA's one video player, so music pauses, and it stops when the page changes or the viewer closes. "Open in player" goes to the full player.
- **Other apps' pictures** (`Android/media`, where WhatsApp keeps its) are in only while **Pictures from other apps** is on in Choose folders. Face or object search and maps are not planned.

### Redesign (approved 2026-12-26; built)

Takes the structure and behaviour of the iOS Photos app, in PORTA's own look. No people, places, search, AI or online feature. The [mockup](https://claude.ai/artifact/94HVcciJpqK5ZqWnZ8XZdQ) (owner's private page) shows the screens with drawn placeholder pictures.

| Screen | What it holds |
| --- | --- |
| Library: All | The even grid, edge to edge, with "Library" and the dates on screen over it, Jump to date, Select, and the size choice |
| Library: Months, Years | Large cards, mixed picture sizes in Months. A year opens its months, a month opens All there. A floating Years / Months / All switch |
| Collections (replaces Albums) | Memories, Pinned (Favorites, Camera, Clips, chosen albums), Albums, Folders, Utilities (Bin, Haven, Clean up, Choose folders) |
| Memory | Full screen, progress segments, tap for next or previous, hold to pause, clips play, Hide this memory |
| Album | Cover and dates, grid; New album from a selection, rename, change cover, pin, delete (asks first) |
| Viewer | Date and time at the top, filmstrip at the bottom; the picture grows from the grid and shrinks back, without motion when the system asks for reduced motion |

| Decision | Kind | Reason |
| --- | --- | --- |
| All stays an even grid; large mixed pictures are only in Months and Years. | Engineering recommendation | The grid is shared with Images, and pinch and drag selection depend on it. |
| Memories come from dates only, and only hidden ones are remembered, by date. | Owner approval, 2026-12-26 | Works offline and keeps no file names. |
| An album is one of PORTA's collections; no file is moved or copied. | Engineering recommendation | Rename, move and delete tracking already work. The limit of 100 files each rises to 500, and the store from 1 MB to 4 MB. |
| Pictures and videos under `Android/media` are shown only when the person adds it. While added, Images and Videos list them too. | Owner decision, 2026-12-26 | Chats would bury camera photos. It loosens a native safety boundary, so it is its own stage with its own approval. |

Stages, one at a time: **G3** Years, Months and Jump to date (built); **G4** Collections and albums (built); **G5** Memories (built); **G6** viewer motion, filmstrip and date (Images gets them too; built); **G7** `Android/media` (built).

### Why Gallery: relive, not manage

Images and Videos are complete lists of files, for finding, sorting, editing and cleaning up. **Gallery is where the same pictures are lived again:** photos and clips together, by when they happened, coming back to you without being looked for. What only Gallery does:

1. **Time:** one timeline for photos and clips, Years and Months, Jump to date.
2. **Memories that move:** stories that play by themselves, with slow motion over each photo, and that you can act on.
3. **Something to come back to:** a large featured memory when Gallery opens, different each day.
4. **Your own albums**, made from any of it, including from a memory.

Next stages, one at a time (decided on the recommended options while the owner was away, 2026-12-26):

| Stage | What it adds |
| --- | --- |
| **G8 Living memories** (built) | Each photo slowly moves closer and crosses into the next. Favorite from the story with a heart button (a double tap would delay every tap). **Keep as album**, named by its date. At the end, the next memory is offered. |
| **G9 Featured** (built) | A wide card over All that shows today's best memory, its picture changing every 5 seconds (still with reduced motion). Other years of the day are listed below it. |
| **G10 More to remember** (built) | A few days in a row (3 to 14 days with 12 pictures or more: a trip or a visit), a weekend (6 or more on a Saturday and Sunday by themselves), and last month's clips (3 or more). All from dates. |
| **G11 Access** (built) | Text twice as large overflows nowhere, portrait or landscape, and memory cards widen with it. Every control is named and at least 48 dp. |

All motion stops when the system asks for reduced motion. No file is changed, copied or sent; no new package or online feature.
