# PORTA Images and Gallery — design and capabilities

Images is the complete list of pictures on the device. Gallery (round G2, not built yet) will be the place for memories: camera photos and clips together, by date. The rule that separates them is [ADR-007](ARCHITECTURE.md#adr-007--libraries-and-experiences).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Gallery gets its own tile on Home. Images and Videos stay complete lists by file type. | Owner decision, 2026-12-24 | A library finds a file; an experience enjoys it. The same file may appear in both and is never copied. |
| Gallery starts with the camera's files (`DCIM`) and the person can add folders. | Owner decision, 2026-12-24 | Memes, screenshots and downloads would bury the memories. |
| Images and Gallery are built before the video sections (Clips, Movies, Music videos). The landscape player stays as it is. | Owner decision, 2026-12-24 | Images was the weakest area; the landscape layout and buttons are right. |
| Pictures open as a grid without names, newest first, under month headings. | Engineering recommendation | People recognise a picture, not `IMG_20240501.jpg`. The list view keeps names, size and date. |
| The date of a picture is the camera's date, then a date in its name, then when the file last changed. | Engineering recommendation | Copying or restoring a phone resets the last one for every photo. |
| Android makes thumbnails and reads HEIC; no new package. | Engineering recommendation | The system decoder reads every format the phone supports and scales while decoding. |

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

- **Grid and list:** tap opens, long press selects. The selection bar has Select all and Actions (Favorites, collection, Share, Copy, Move, Delete to the shared bin).
- **Sort:** Date, Name or Size; choosing the current one again turns it around.
- **Viewer:** swipe for the next picture, pinch or double-tap to zoom (100% to 800%), tap to hide the bars, drag down to close. The bar holds Share, Favorites, Rotate (view only), File information, More and Delete.
- **Keyboard:** ←/→ pictures, +/− zoom, 0 fit, R rotate, Esc close, Ctrl+K search.

## Formats and limits

| Format | Android | Linux and Windows | iOS and macOS |
| --- | --- | --- | --- |
| JPEG, PNG, GIF, WebP, BMP | Opens | Opens | Opens |
| HEIC, HEIF | Android 9 and later | A message says it cannot be shown | Expected, not verified |
| AVIF, TIFF, SVG | Listed, not opened | Listed, not opened | Listed, not opened |

Files up to 64 MB (24 MB when opened on Android), 120 million pixels for JPEG and 50 million for the others. Pictures are never changed.

## Next: Gallery (G2)

Photos and clips by day, an On this day strip, albums for added folders, clips that play in place, and a tile on Home. Not planned in that round: editing, face or object search, maps.
