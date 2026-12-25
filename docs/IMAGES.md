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

## Editing

Code: `lib/features/images/edit/`. **Edit** is in the viewer's bar, for pictures PORTA reaches by path. It is absent for GIF, which would lose its movement, and for files opened through the system picker.

- **Crop:** drag a corner, a side or the middle; Free, Original, 1:1, 4:3, 3:4, 16:9 and 9:16; Rotate, Flip and Straighten (up to 45° each way, growing the picture so no corner is empty).
- **Adjust:** Brightness, Contrast, Colour and Warmth. **Filters:** Vivid, Warm, Cool, Fade, Sepia, Mono and Noir. Touch and hold the picture to see it without them.
- **Draw:** pen or highlighter in seven colours and any width. Lines belong to the picture, so they turn and crop with it.
- **Undo and Redo** cover every step. Leaving with changes asks first.
- **Save copy** writes `name edited.jpg` beside the original (`(copy)`, `(copy 2)` when taken) and shows it as the next picture. On Android photos become JPEG at quality 95 with the camera's date, make and model. **The place is left out**, so a shared copy does not give it away. Elsewhere, and for PNG, WebP and BMP, the copy is a PNG, which holds no camera date.
- **Limit:** edits work on what the viewer shows, so a picture over 4096 pixels on its long side is saved at 4096, and the message says so.
- **Not in it:** text, stickers, blur, removing objects.

## Formats and limits

| Format | Android | Linux and Windows | iOS and macOS |
| --- | --- | --- | --- |
| JPEG, PNG, GIF, WebP, BMP | Opens | Opens | Opens |
| HEIC, HEIF | Android 9 and later | A message says it cannot be shown | Expected, not verified |
| AVIF, TIFF, SVG | Listed, not opened | Listed, not opened | Listed, not opened |

Files up to 64 MB (24 MB when opened on Android), 120 million pixels for JPEG and 50 million for the others. The original is never changed; an edit is a new file.

## Gallery

Code: `lib/features/gallery/`. Gallery has no scanner, index or copy of its own: it joins what Images and Videos already know (`GalleryServices.known`) and leaves out what is in the bin or in Haven (`Bin.isAway`).

- **What it shows:** `DCIM` on every volume, without screenshots and screen recordings, plus folders the person chooses. The camera can be switched off. A chosen folder brings the folders below it. On a computer, adding a folder also adds it to Images and Videos, because they do the looking.
- **Remembered:** the camera switch, the folders and the picture size, in `porta-gallery-v1.json`, which is left out of Android backups. Favorites are the shared ones.
- **Photos:** day headings (month headings at the smallest size), no names. Pinch or the Picture size menu changes the size and keeps the place; the handle at the right jumps by month, and touching, holding and dragging selects, as in Images. **On this day** (faded while selecting) shows the same date in earlier years; 29 February is shown on the 28th when a year has no 29th.
- **Albums:** Camera, Favorites, Clips and each chosen folder. "Take out of Gallery" only forgets the folder.
- **Selecting:** long press, or Select; the circle beside a day selects that day. Actions are the ones Images and Browse use. Back ends the selection.
- **Viewer:** the Images viewer (`ImageViewerScreen.browse`), with `ClipPage` for clips through `otherPage`. A tapped clip plays at once and one swiped to waits for a tap. It uses PORTA's one video player, so music pauses, and it stops when the page changes or the viewer closes. "Open in player" goes to the full player.
- **Not in it:** pictures under `Android/media` (WhatsApp keeps its there), because PORTA's device index leaves that folder out. Offering it is an open question for the owner. Face or object search and maps are not planned.
