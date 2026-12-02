# PORTA Video — screen implementation matrix

All Video surfaces use PORTA's BRISK light and dark theme tokens ([Phase 1 baseline](../milestones/phase-1-baseline.md)); the playback stage stays black. Screen-reader, large-text, and wider hardware codec checks are tracked in [Release readiness](RELEASE-READINESS.md).

**Status key:**

- **Implemented, tested:** connected to real behavior and covered by a named test.
- **Implemented:** connected to real behavior, no dedicated test.
- **Partial:** some behavior is missing, and the row says what.
- **Not implemented:** no screen or control exists.
- **Blocked:** waits on an agreed shared change.

Test files: `video_test.dart` (domain, store, controller, coordination) and `video_workspace_test.dart` (widgets).

| ID | Surface | Status | What it does | Empty, loading and error states | Tests |
| --- | --- | --- | --- | --- | --- |
| VID-01 | Player workspace | Implemented, tested | Header with Back, Videos, Search and More. Tabs: Videos, Playlists, Collections. Continue watching strip (hidden when empty), collection shortcuts, Play all, Shuffle, Sort, Filter, list/grid, Select. The bottom switch hides on scroll down and returns on scroll up. | No videos, loading, access needed, add folder, reading details, 20,000 limit | Session memory |
| VID-02 | Explore workspace | Implemented, tested | All video files, one row per storage volume that has videos, and Saved in PORTA. | No folders / loading | Session memory |
| VID-03 | Storage locations | Implemented | Only volumes that contain indexed videos, with SD card icons. | Missing volume returns to Explore | Folder tree |
| VID-04 | Folder contents | Implemented | Breadcrumbs, volume subtitle, counts, subfolders first (list or grid), files with original names, size, format and date. Search covers this folder and its subfolders, and can widen to all videos. | No videos directly here; no matches | — |
| VID-05 | Continue watching | Implemented, tested | Progress bar and percentage, time left, tap to resume, Start over and Remove from Continue watching in the menu. | Positions off / nothing in progress | Resume tests |
| VID-06 | Recently added | Implemented | Ordered by first discovery, which refreshes never reset. | No videos | Store tests |
| VID-07 | Recently watched | Implemented, tested | Newest first. Remove an entry, or clear with confirmation. | History off / nothing watched | View rule |
| VID-08 | Most watched | Implemented, tested | Top 100 by views, labelled "1 view" or "N views". | Appears after watching | View rule |
| VID-09 | Favorites | Implemented | PORTA's shared Favorites filtered to video. | None yet | — |
| VID-10 | Playlists | Implemented | New playlist, Import M3U (desktop), list with counts. | None yet | Store tests |
| VID-11 | Playlist details | Implemented | Play, Shuffle, Add to queue, search within, unavailable entries kept with Retry and Remove. | Empty; unavailable entry | — |
| VID-12 | Playlist editing | Partial | Rename, description, drag to reorder, remove, delete (videos stay), export M3U8 (desktop). Custom artwork is not implemented. | Failed saves reported | Store tests |
| VID-13 | Search | Implemented | Debounced whole-library search across title, filename, extension and folder, plus playlist names. Uses the shared list for sorting, filters and selection. Session search history. | No matches; incomplete-index note | — |
| VID-14 | Portrait player | Implemented | 16:9 picture with overlay controls. Below it: title, facts, Favorite, Playlist, Bookmarks, Information, More, and the queue. Wide windows place details beside the picture. | Opening spinner; error message over the picture | Floating player test |
| VID-15 | Fullscreen player | Implemented | Immersive on Android, native window fullscreen on desktop, rotation lock. Exiting restores system bars and orientation. | — | — |
| VID-16 | Controls | Implemented | Top: Back, title, picture-in-picture, More. Centre: previous, back, play/pause, forward, next. Bottom: timeline, lock, subtitles, audio, speed, picture size, fullscreen. They auto-hide while playing. | — | — |
| VID-17 | Screen lock | Implemented, tested | Hides controls and gestures. Tap shows Unlock. Back shows Unlock. | — | Lock test |
| VID-18 | System picture-in-picture | Implemented | Button, plus optional automatic entry. Keeps playing in the window; closing it while in the background pauses. | "Picture-in-picture is unavailable on this device." | — |
| VID-19 | In-app floating player | Implemented, tested | Live picture, title, Play/Pause and Close above PORTA's navigation and in Video pages. Tap to expand. It never creates a second decoder. | — | Floating player test |
| VID-20 | Queue | Implemented | Position, reorder, remove, shuffle and restore, save as playlist, clear upcoming, jump, repeat and autoplay. | Unavailable entries marked | Controller tests |
| VID-21 | Subtitle selection | Implemented | Off, embedded tracks with language (or "Unknown language") and codec, loaded file name. | — | Sidecar test |
| VID-22 | External subtitles | Partial | Load SRT or WebVTT (UTF-8, ≤ 1 MiB) and match files by name. ASS, SSA, SUB/IDX, TTML, MicroDVD and legacy encodings are not supported. | Invalid file messages | Matching tests |
| VID-23 | Subtitle appearance | Partial | Size, colour, background, outline, distance from the bottom, four presets. Subtitles move above visible controls. No font or alignment choice. | Note about styled and bitmap subtitles | — |
| VID-24 | Subtitle timing | Implemented, tested | ±0.1 s and ±0.5 s, "earlier" and "later" wording, reset, remembered per video. Explains that drift can't be fixed. | — | Delay test |
| VID-25 | Audio tracks | Implemented | Tracks with language, codec and channels; mute. Preferred language. | One-track note | — |
| VID-26 | Audio timing | Implemented, tested | Same controls as subtitle timing, applied through the engine's `audio-delay`. | — | Delay test |
| VID-27 | Speed | Implemented | 0.25×–3× slider and presets, Reset to normal, pitch kept. | — | — |
| VID-28 | Picture size | Implemented | Fit, Crop to fill, Stretch, aspect overrides, Reset zoom. | — | — |
| VID-29 | Picture adjustments | Partial | Brightness, contrast, saturation, gamma, hue, deinterlace, rotation, Reset. No mirroring or sharpness. Not applied by the diagnostic MediaCodec output. | — | — |
| VID-30 | Chapters | Implemented, tested | List with times, current chapter, tap to seek, markers on the timeline. Suggests bookmarks when there are none. | No chapters | Chapter test |
| VID-31 | Bookmarks | Implemented, tested | Add at the current position with a name, rename, note, delete, seek. | None yet | Store tests |
| VID-32 | A–B repeat | Implemented, tested | Set A, set B (must come after A), clear, markers on the timeline. | "Point B must come after point A." | A–B test |
| VID-33 | Sleep timer | Implemented | 5–60 minutes, custom, end of video, off. Pauses the video only. | Invalid custom value | Sleep test |
| VID-34 | Video information | Implemented | General, Video, Audio, Subtitles and Chapters groups with present values only. Copy, Add to playlist. | Explains when codecs appear | — |
| VID-35 | Diagnostics | Implemented | Engine-reported values, speed, copy summary without paths. | "Not reporting values right now." | — |
| VID-36 | Metadata and thumbnails | Partial | Display title kept in PORTA only, Refresh video details, clear and disable thumbnails. No custom thumbnail and no in-file writing. | — | — |
| VID-37 | Sort and filter | Implemented | 11 sorts plus default order, descending, persisted per list. Filters for Favorites, watched state, length, orientation and format. | No matches, with Clear filters | Sort test |
| VID-38 | Multiple selection | Implemented | Long-press, count, "Select all N" scope, cancel, Back cancels. Play, shuffle, play next, queue, playlist, Favorites, mark watched or unwatched. | — | — |
| VID-39 | File actions | Partial | Resume, Start over, Play next, Add to queue, playlist, Favorites, watched state, Continue watching removal, display title, information. Share, rename, copy, move and delete are not implemented. | — | — |
| VID-40 | Watch history | Implemented | Separate switches for history and positions; clear history, views and positions. | — | Store tests |
| VID-41 | Settings | Implemented | Playback, Player, Decoding, Subtitles and audio, Library, Privacy, About. Also reachable from PORTA Settings → Video. | Failed saves reported | — |
| VID-42 | Library management | Partial | Refresh, desktop folders, Library & storage link, refresh details, thumbnails. No excluded folders. | Status banner | — |
| VID-43 | Empty and error states | Implemented | The states listed in each row. Decoder failure falls back once to software. | — | Fallback tests |
| VID-44 | Tablet and desktop | Partial | Wide player layout, responsive grids, keyboard shortcuts, native fullscreen. No sidebar, drag and drop or context menus. | — | — |
