# Changelog

All notable user- and contributor-facing capabilities in PORTA are summarized here.

## [Unreleased]

### Video
- The note about switching to software decoding goes away after a few seconds. It stayed over the rotate and speed buttons.
- A video that needs software decoding now plays when it is opened from another app or from Haven. It said the video was no longer available.
- Opening a finished video again plays it, instead of showing a black picture.
- A screen reader now reads the small video bar as one button that opens the player. It named the whole screen before.

### Gallery and Images
- The memory offered after another now comes only from the folders Gallery shows.
- With the camera switched off and nothing else to show, Gallery says so.
- An empty Favorites filter in Images says there are no favorites yet.
- Images has a filter for every picture format you have, such as TGA, PNM or QOI.
- An SVG drawing is no longer given a size in pixels it does not have.
- A clip in a memory stops when the memory is paused or over. It could go on with sound behind the end card.
- In the picture editor, choosing the filter or crop shape you already have no longer loses what you could redo, and a tap beside the picture no longer counts as a change.
- The picture editor fits the screen with large text.
- Clean up pictures lists under Largest only the files it can delete.

### Android fixes
- A voice note or MIDI file no longer plays over a call.
- Printing a file PORTA has lost access to fails the print job instead of closing PORTA.

### Updates
- A downloaded update is kept until you install it, instead of being downloaded again the next time PORTA opens.
- If Android cleared the download, PORTA says so and fetches it again.
- The daily update check now says that it also downloads a newer release, possibly over mobile data.

### Music and other apps
- A sound opened from another app or from Haven plays again on repeat and on retry, instead of being reported as no longer available.
- Music comes back by itself after another app’s short sound, such as a status video or a short clip. It stays stopped after 10 minutes, after you pause, or when headphones were pulled out. **Continue after other sounds** in Audio settings turns this off.
- Playing again after another app had taken the sound now takes it back properly, so the two no longer play over each other.

### Lyrics
- Audio search finds songs by a line of their lyrics: lyrics added in PORTA, .lrc files beside the songs and lyrics in the files. Nothing is sent anywhere.
- **Save lyrics file** writes the lyrics as a .lrc file beside the song, with the timing you set. A lyrics file that is already there is left as it is.
- **Add lyrics to song file** (MP3 and FLAC) writes the lyrics into the song itself, after asking. PORTA makes a new copy, checks that the sound is identical, every other detail is kept and the lyrics read back, and only then replaces the original.
- A timing correction written into a file is no longer applied a second time when PORTA reads it.
- **Sing along:** the Lyrics screen opens to a full screen over the blurred cover, with the line being sung large and the ones around it. Tap a line to jump to it. The controls fade while the song plays and the screen stays on.
- **Sync these lyrics:** play the song and tap as each line begins, with undo and back 5 seconds, then check and correct the times and save them in PORTA.
- **Share a line** makes a picture card of one line with the song's title and cover, shows it, and shares it (Android).
- **Timed lyrics inside MP3s** (the ID3 `SYLT` frame) now follow the song. Adding lyrics to a song file removes an old one, so other players do not keep showing the old words.

### Online lyrics
- **Find lyrics online** now shows the results: look at them, change the title or artist, and pick one. Nothing is saved until you do.
- Timed lyrics are preferred, and notes such as "(Official Video)", "feat." or "Remastered" are left out of the search.
- Albums and playlists have **Find lyrics for all songs**: PORTA shows what it will look up, asks one song at a time, can be stopped, skips songs that have lyrics, and leaves doubtful matches for you to check.

### Finding your way
- Choosing Select (or anything else) from a file’s preview in search no longer brings the keyboard back over the list.
- **Settings has a new layout:** a search at the top, then General, Media, Files, Connections, Privacy and About. Audio, Videos, Images and Documents settings all read in the same order: playing or reading, Display, Library, History, with one link to clear what is remembered. Recent files is switched on and off under Privacy, History & data, and the Bin is under Files.
- Gallery's Bin, Haven, Clean up pictures and Choose folders are buttons at the top of Collections, not rows under the last album.
- The pictures clean-up is called "Clean up pictures" in both Images and Gallery.
- Recent, Favorites and collections each keep their own sort. Sorting one no longer reorders the others (earlier choices for these lists start fresh).
- Back ends choosing first in Haven, in a Gallery album's Change cover and in a PDF's Pages.
- The same action looks the same everywhere: one select icon, a star for favorites, one icon each for Play next and Add to queue, "Shuffle all", "Pin to top", "Image settings" and "Document settings", and American spelling.
- Empty screens that showed a bare line now use the same design as the sections.
- Recent, Favorites and collections have a Select button, and their rows show the file type until you are choosing.
- Audio search remembers how you sorted it.
- Browse has a Select button and shows checkboxes only while you are choosing; its folder search now matches several words in any order.
- The search under More remembers its sort and grid, and calls the sorts Date modified and Size like everywhere else.
- Images puts Sort, View and Select in the same order as the other sections.
- Recent, Favorites and collections do too: Select now comes after the list or grid button.
- The search under More can select several files, and holding a result previews it, as other lists do. Browse's grid has the More options button.

### Every file opens
- Many more pictures open: SVG, TIFF, icons (ICO, CUR, ICNS), TGA, PPM and its relatives, QOI, PCX, EXR, Photoshop (PSD, PSB), Krita and OpenRaster, and camera RAW files, which show the preview the camera stored. Before, they were listed as damaged or not opened. Moving WebP and PNG pictures no longer offer Edit, which would have kept one frame. Gallery shows a RAW file and its photo once.
- A file PORTA has no viewer for now opens on its own screen instead of a message: what it looks like, its size, and its start as text (with search) or as bytes. Open with and Share are there on Android.
- More sound and video opens in the players: AAC, M4B, WMA, AIFF, Monkey's Audio, WavPack, Matroska audio, 3GP, M4V, WMV, FLV, transport streams (TS, MTS, M2TS), MPEG and Ogg video. Before, they showed only their details.
- Markdown opens formatted, contact (.vcf) and calendar (.ics) files open as cards, each with **View source**. Subtitles, lyrics, playlists and more kinds of code open as text.
- ZIP, TAR, GZ, BZ2 and XZ files open as a list of folders and files; tap one to view it. The archive is only read.
- 7z and RAR archives (also CB7 and CBR) open the same way. Ones protected by a password, and some rarer ways of packing, are not opened.
- Old Office files open in a simple view: DOC and PPT as their words, XLS in the spreadsheet grid.
- OpenDocument (ODT, ODS, ODP), RTF and macro-enabled or template Word and PowerPoint files open in a simple view. Macros are never read.
- eBooks open in a reader with chapters, contents and your place: EPUB, FB2, MOBI and AZW3. Books locked with DRM are not opened.
- Saved web pages (MHTML) and XPS documents open as their words.
- AMR voice notes, 3GA and MIDI files play on Android, and are listed in Audio.
- Books keep the text size you choose, and each part ends with a button to the next.
- With large text on a narrow phone, the bar over Videos, Documents, Images and Audio no longer runs off the screen.

### Linux
- Videos show thumbnails and covers on Linux. They were always blank before.
- Holding a video (or pressing Space on it) opens its preview on Linux. It failed after a fresh start.
- A video preview on a computer now reads local files only, like the player: a file made to point at the internet is not followed.
- The keyboard's media keys, the desktop's player in the panel or lock screen, and tools such as `playerctl` control what PORTA plays.
- **Haven** works on Linux. Files are encrypted and open with a PIN or a recovery code; lose both and they are gone. It needs the desktop’s keyring (GNOME Keyring or KWallet).
- PORTA opens files from your file manager's **Open with** and from `porta <file>` in a terminal.
- Opening PORTA a second time shows the window already open. Two copies could overwrite each other's favorites, playlists and places.
- Without a sound server, playing a video or a song no longer closes PORTA after about half a minute.
- A right-click opens the same menu as the ⋮ button on songs, documents and files in a folder.
- With large text, names in the sidebar and video sections stay whole, and videos in a grid have room for their details.

## [0.0.4] — 2026-12-28

### Changed
- Restored the previous (two-arches) launcher icon everywhere: Android, iOS, macOS, Windows, Linux, the in-app mark, the splash mark and the landing page. The gate-with-lit-file icon introduced in 0.0.2 is withdrawn.
- PDF, Word and slides viewers share a **Paging** choice: Continuous or Page by page. Open Reading options (View in Word and slides) to change it. The choice is kept for each file type: PDF, Word and slides each remember their own. Word and slides can now scroll continuously.
- PDF, Word and slides now share one **Reading options** sheet (Paging, Fit, Page tone, Scroll direction where it applies, Reader view for PDF and Word) and one bottom bar: arrows, a page slider, "Page X of Y", Pages, View and Bookmark. Page tone is now kept for each file type; Word and slides use it too. Word and slides have a search button that finds text in the pages and jumps to the match.

## [0.0.3] — 2026-12-27

### Updates
- With **Check once a day when PORTA opens** on, a newer release for your phone downloads in the background, so you only have to tap **Install** in Settings → Online features. Nothing installs without that tap.
- A download that stops on a dropped connection or a slow server is tried once more by itself.
- After you turn on “Allow from this source” in Android settings, coming back to PORTA opens Android's installer without another tap.

### Releases (contributor-facing)
- `tool/release.sh <version>` cuts a release: it checks the tree and the changelog, sets the version, runs the checks, commits, tags and pushes.
- Release notes come from the `CHANGELOG.md` section for the version, not a list of commits.

## [0.0.2] — 2026-12-27

### Updates inside PORTA
- When update checks are on and a newer release has a build for this phone, Settings → Online features offers **Download update** and **Install**. It fetches a small patch when the release has one for your version, otherwise the whole app, checks it against GitHub's SHA-256, and hands it to Android to install. Android asks before installing; playlists, favorites and settings stay.

### Online features start off
- Turning on **Allow online features** now sends nothing by itself: the update check, its daily run and lyrics each have their own switch, which starts off. If you had online features on before, what was running stays on.

### Also fixed
- **Larger text and screen readers:** navigation labels, the picture viewer, the PDF page sheet, Continue cards and Haven dialogs fit; checkboxes are named; Audio's buttons are full size.
- **Video:** clips open ahead the way you swipe, trimming cuts picture and sound at the same point, and a file with no sound or nothing in it is not treated as a song.
- **Audio** keeps song tags it should keep.
- **Home and Browse:** an unreachable file is not called gone, the desktop sidebar stays on every section, and two Browse rows that led nowhere are removed.
- **Words:** the app calls itself PORTA in its messages, dates read the same everywhere, and the welcome and empty screens say what happens next.

### From an outside review
- **Search** finds every word wherever it is ("clip 20s" finds clip20s.mp4), lists the name asked for first, and looks for new files when it opens.
- **Identical copies:** the original is kept over "name (1)", and a ringtone where the phone plays it.
- A long list of pictures no longer decodes what a fling flies past. Edited JPEGs are written with a valid orientation.
- **Haven** refuses the most common PINs, and on Android 14 keeps its screens from accessibility services that are not accessibility tools. Online switches read off while online features are off, and say where the TMDB key goes.

### From the outside review
- Opening one sound keeps the music queue: it plays as the next song.
- After a restart, queued songs keep their title, artist and length.
- The equalizer's output level counts the volume boost, and the limiter note is no longer cut off.
- A new name that cannot be used keeps the rename dialog and what you typed.
- The bottom navigation stays while a mini player shows, so the player no longer slides into its place.
- The song menu is grouped: playing, finding, this song, the file.
- A file deleted elsewhere can be taken off Recent from the message that says it cannot be opened; messages sit above the bottom navigation, and an unsupported file offers its details.
- Files listed while browsing a folder have the file menu, with Rename and File information.

### In short

**New**
- **Gallery**: camera photos and clips by day, with memories and your own albums.
- **A photo editor** and tools for pictures: crop, adjust, filters, drawing, words, blur, smaller copies, slideshow, wallpaper, HEIC and AVIF.
- **Videos** gained Clips, Movies and Series, Music videos, subtitle styling, trim, a watch recap and a Kids view.
- **Clean up** shows what fills your storage and helps you free it, without choosing anything for you.
- **Haven**, a locked place for private files, and **one bin** for every kind of file.
- **Documents**: a clearer reading screen, highlights and notes, reader view, slideshow, PDF tools, printing and conversion to PDF.
- **Continue where you left off**, and **hold a file to look inside** without opening it.

**Better**
- The same file menu, sorting, selecting, Back and settings layout everywhere; settings can be searched.
- A new icon, a quicker start and calmer lists.

**Safer**
- Deleting asks first and goes to the bin; clean-up screens cannot remove every copy of a file.
- Film and series details from the internet are optional and off until you switch them on.

The detail follows.

### Images move like the rest
- Thumbnails fade in as they arrive, the editor’s tools change without a jump, the favorite star answers a tap, and the filmstrip pictures are wider to tap. Less motion is respected.

### Release preparation
- Version 0.0.2. The licences page now carries the notices for the office fonts, libmpv with FFmpeg, and PDFium.
- The release and site workflows use the current GitHub actions.

### Quicker start
- PORTA reads its stored data side by side and tidies old file access after the first screen, not before it.

### A new icon
- A gate with a lit file in its doorway: on the Android launcher (with a themed version) and start screen, in the app, and on Linux, which now has a window icon and launcher files.

### Settings and More, one map
- **Search settings** from the button on Settings.
- Settings and every page under it are grouped and ordered alike; More and the sidebar gain a **Storage** group for Clean up and Bin.
- Home uses More's names and order, adds the bin under Storage, puts Continue higher, and its headings fit narrow screens with large text.

### Documents: reading fixes
- **Copy all text** in a text file's menu; in a large file it also takes the place of Select all, which could only reach what was on screen.
- In a dark theme, spreadsheets are dark too; cells the file filled keep their colours.
- Text and code files up to 4 MB open (HTML stays at 512 KB), and large files or very long lines open without the long wait.
- A UTF-16 text or table file is no longer taken for music.
- A text file reopens at its saved line.
- With a screen reader, the reading bars no longer cover the page, and the notice under the top bar no longer hides the first lines.

### Preview: hold a file to look inside
- **Holding a document** shows it in a card without opening it: PDF and Word pages, slides, a workbook's sheets, or the start of a text file. **Open**, **Select** and the file's menu are on the card. Looking changes no history or reading place.
- **Videos** show silent pictures along their length, and **songs** a cover and a play button: the music that was playing pauses and carries on afterwards, and the queue stays as it was. Recent, Favorites, folders and the Clean up lists use the same card.
- On a computer, **Space** looks inside the file under the pointer or with the focus; Space or Esc closes, the arrows move along the line and between files.

### Continue and the remembered queue: nothing lost
- Swiping PORTA away, or a memory card read late, no longer empties the remembered queue.
- Removing the queue card leaves music started since then alone, and Clear all says that it clears the queue.
- In Audio, one Back ends a selection without also scrolling the list.
- A file taken up again while Undo is offered keeps its place, and with “Remember where videos were left” off no watching cards are shown.

### Videos: a banner on Movies
- The first film you have not started is shown large at the top, with its cover, description and Play.

### Videos: film and series details (off until you switch it on)
- **Find details** on a film or series gets its cover and description from TMDB, with your own key (Settings → Online features). Only the title you confirm is sent.

### Clean up: nothing lost by accident
- Deleting a stale list entry for a file that is already in the bin keeps its playlists and positions.
- An "empty" file that has content by now is kept; the offer to delete an original says what its smaller copy lacks.

### Clean up, first part
- **Clean up** (More, under Storage on Home, and the sidebar) shows the room left on each storage, what each kind of file takes, the **largest files** of any kind, and the bin. Nothing is chosen for you.
- **Identical copies** of any kind of file: suggests which to keep, always leaves one, and compares again before deleting.
- **Downloads** (biggest, oldest, app installers), **screenshots and screen recordings** and **empty files**, and cards that open the videos clean-up and the look-alike songs.
- **Make a smaller copy** of a photo or PDF from those lists; when the copy is smaller, it offers to delete the original and asks first.

### Videos: the owner's notes
- **One show stays one** when its files spell it differently, and videos are named by their file names, not by a title tag inside the file.
- **Watched percentage** on every started video.
- **Player:** the extra tools slide out and stay until you tap beside them; the progress line is thinner; pull the video bar up to open the player.
- **Clips:** the next one is ready before you swipe to it.

### Videos: drag and drop
- On a computer, **drop video files** onto the Videos window to play them.

### Easier to see and hear
- Shuffle and repeat stand out over any artwork.
- The bottom navigation is nearly solid, so its labels read over any card.
- A screen reader now tells Gallery's pictures of one day apart, by time and, where needed, by name.
- Gallery says when the camera is left out, so missing pictures are explained.
- The phone's own storage is called **Phone storage**, not "0".

### Large text
- Haven's dialogs scroll, so their buttons stay reachable with large text.
- The image viewer's top bar and the PDF page actions fit large text.
- The Recent page's header and Audio's storage notice no longer overflow with text twice as large.

### Gallery: memories come alive
- Gallery fits **text twice as large**, and every control in it is named for a screen reader.
- New memories: **a few days** in a row, **a weekend**, and **last month's clips**.
- **Today's memory is at the top of Gallery**, wide, with its picture changing; a tap plays it.
- Photos in a memory **move slowly and fade into each other**, unless the phone asks for reduced motion.
- **Favorite** from the story, **keep a memory as an album**, and go straight on to the next one.

### Gallery: pictures from other apps
- Choose folders can include pictures and videos that apps such as **WhatsApp** keep in `Android/media`. Off until you switch it on; Images and Videos list them too.

### Gallery: viewer strip and dates
- The picture viewer shows **when a picture was taken** and a **strip of small pictures** to jump along; Images has both too.
- In Gallery a picture grows out of the grid, and the title names the days on screen.

### Gallery: memories
- **Memories** play like a story: On this day, the same month last year, a busy day and a look back. They come from dates alone; hiding one is remembered.
- **Clean up pictures** is under Gallery's Collections too.

### Gallery: your own albums
- The **Collections** tab (was Albums) has Pinned, **Albums** you make from chosen pictures (rename, cover, pin, delete), Folders and Utilities. Albums are PORTA's collections; no file is moved or copied.
- A collection now holds up to **500 files** (was 100).

### Gallery: years, months and dates
- The Library tab (was Photos) switches between **Years**, **Months** and **All**, and **Jump to date** goes straight to a day.

### Loading and refreshing are calmer
- Lists no longer jump down when a look for files starts and ends: a thin line has its own room, and words appear only while a list is empty.
- **Audio** and **Documents** keep their files listed while the device is being scanned, as Videos and Images already did.

### Sorting and filtering work and match
- Filters in **Audio** are remembered; before, they were lost on leaving the list. The order of file lists and **Haven** is remembered too.
- A large folder is read whole before it is sorted or filtered, not only its first 400 entries.
- **Images** by size keeps pictures of unknown size last, and offers only formats you have.
- Audio and Videos share one filter button and sheet; **Movies** can be sorted.

### Back and movement behave alike
- **Back** takes the same steps everywhere: close a selection or search, go to the top of the list, show the first tab, go Home, go to Home's top, then leave.
- Audio opens and goes back with the same animation as the other sections.

### Lists behave alike
- One **Show as grid / Show as list** button everywhere, now remembered, including Audio, Video and Documents folder views.
- Empty lists and errors look the same, and pulling a folder down in Browse reads it again.

### Continue where you left off
- A **Continue** card on Home now goes straight to where you stopped, without asking again, for videos, documents and long recordings. **Start over** is offered for a few seconds. Opening the same file from a list still follows your Resume setting.
- **Your music comes back:** the queue, song and second are there again, paused, when PORTA reopens, with a card on Home. Haven and one-off files are never remembered. Turn it off with **Remember the queue** in Audio settings, or clear it in Privacy.
- **One Continue card everywhere:** **✕** removes it from Continue, and holding it (or right-clicking) offers Resume, Start over, Remove, Mark as watched, Locate and File information. **See all** lists everything by kind, with **Clear all**. Removing only forgets your place, never the file, and can be undone. Videos, Documents (now on by default) and Audio show their own row, and each kind can appear on Home, in its section, both or neither (**Settings → Continue where you left off**).

### Images: AVIF
- **AVIF** pictures open on Android 12 and later; elsewhere PORTA says why it cannot show one.

### Images: words and blur
- The editor adds **text**, moved and resized by hand, and a **blur** brush that hides faces or numbers. As always, saved as a new picture.

### Images: useful tools
- **Clean up** finds identical copies of pictures and the largest ones. One copy always stays, and deleting goes to the bin.
- **Save a copy** of a picture, smaller or as JPEG or PNG. The original is never changed.
- **Slideshow** and **Set as wallpaper** (Android; adds the ordinary wallpaper permission) in the picture viewer.

### Images: finding your way around
- **Drag to select:** touch and hold a picture, then drag across others, in Images and Gallery.
- Images now has **pinch to change the picture size** and a **side handle** for moving through a long list, as Gallery does.
- **Folders** are cards with a picture, with Camera, screenshots, WhatsApp and Downloads first.
- One-tap filters for **Camera, Screenshots, GIFs** and pictures **over 10 MB**.
- The picture viewer's menu has **Locate in storage**.

### Haven: a locked place for private files (Android)
- **Move to Haven**, in the file menus and selection menus of Browse, Recent, Audio, Videos and Documents, moves files of any type out of their folder, the gallery and PORTA's lists. They open only behind Haven's own **PIN**, or a fingerprint if you allow it.
- Each file is copied and compared before the original is deleted. **Move out** puts it back and never overwrites a file.
- Songs and videos played from Haven leave no history, and the notification says only "Private playback". Haven locks when you leave PORTA, or a little later if you choose, and screenshots are blocked.
- Files are **locked, not encrypted**, and **uninstalling PORTA deletes what is in Haven**. A recovery code, or the phone's screen lock and a 24-hour wait, helps if you forget the PIN. Settings > Privacy & data says so too.

### One bin for every file
- Deleting a **document, picture, video or any other file** now offers **Move to bin** (with **Undo**) or **Delete for good**, as songs already did. Files wait 30 days in one shared **Bin**, found under **More** on a phone and in the sidebar on a wide screen. It lists every type together, grouped by the day they were deleted with the days left for each, can show one type at a time, and restores or removes files one by one or all at once.
- A binned file keeps what PORTA knows about it (playlists, reading places, bookmarks, notes, watch positions) for Restore, and is left out of Continue and history lists meanwhile. Favorites and collections drop it, and Restore does not put it back in them.
- **Videos** gained **Delete…** in their menu and in the selection menu.
- Songs already in Audio's own bin move to the shared one by themselves.
- Files on a memory card that is not inserted stay in the bin past 30 days instead of being lost track of.
- PORTA's bin folder no longer shows up when browsing storage or with "Include hidden files" on.

### Fixed: renaming or moving a file no longer loses what PORTA knows about it
- A song, video or document **renamed or moved from Browse or Recent** lost its playlists, saved position, bookmarks and notes. They now follow the file, whichever screen it is changed from, as they already did inside Audio and Documents.
- A song or video that is **playing or queued** carries on when its file is renamed or moved.

### One style everywhere
- **Dates** read `24 Dec 2026` and **sizes** `19 KB` on every screen. Before, there were seven ways to write a date and four for a size.
- A new **message** at the bottom replaces the old one on every screen, instead of waiting for it to go.

### The same file menu everywhere
- Every file menu now uses the **same words, icons and order**: Favorites, Share, Open with…, Copy to…, Move to…, Rename file, Locate in storage, File information, Move to Haven, Delete…. An action that cannot work for a file is left out instead of greyed.
- **Videos** gained Share, Open with…, Copy to…, Move to…, Rename file and Locate in storage. The **picture viewer** gained Copy, Move, Rename and Add to a collection. **Browse and Recent** gained Open with…. **Selected songs** can be copied and moved, and **selected videos** shared, copied and moved.
- **Copy to… and Move to…** use one folder list with the full path below each name. On a computer, "Another folder…" opens the system's own chooser.
- **Rename file** brings the extension back when it is left off. Songs, videos and pictures always keep theirs.

### Videos on a computer, and sound
- **Equalizer** for videos: Audio's presets and ten bands, and a switch to even out loud and quiet passages.
- **Right-click** a video for its menu; in a wide computer window the Videos sections stand in a **sidebar**.

### Video tools
- **Trim** (Android): keep part of a video as a new MP4, without re-encoding.
- **Clean up:** space used, likely duplicates, watched and not opened for 90 days, empty files; what you pick goes to the bin.
- **Watch recap:** time watched in the last week, month and year, counted on the device.
- **Kids view:** only the videos and folders you choose, to play and nothing else; leaving needs the Haven PIN.

### Finding and organising videos
- **Folders:** covers, pin to the top, play all, add to a playlist, move its videos, hide from Videos.
- **Watch later** in one tap; **smart lists** that fill themselves from rules; playlist covers and playlists shown in Collections.
- **Posters:** choose your own picture, or the one on screen.
- **Search:** best matches first with the words marked, and lines **inside subtitle files** that play from there.
- **Filters** are remembered and gain HD, your stars and tags.

### Subtitles
- **ASS and SSA** files now open, shown as plain text; subtitle files in **UTF-16 or Latin-1** are read too.
- **Font, bold and background strength**, and styles you can **save by name**.
- **Move and resize by touch:** drag a sample up or down and pinch it.
- **A second subtitle** beside the first, for two languages at once.

### Player comforts
- An upright phone shows **fewer buttons** at first; the arrow has the rest.
- **Gestures:** swipe sensitivity, swapped volume and brightness sides, and a double-tap that can change video instead of skipping seconds.
- **When you leave PORTA** is one choice: pop-up, audio only or pause.
- A **floating video window** (a setting) that you drag and pinch, in place of the bottom bar.
- **Skip intro** (off by default): mark a season's intro once in the player's More panel, or use a chapter named Intro.

### Clips options and Music videos
- Fixed: a clip could fail with “The playback engine could not start” when the screen was still.
- Clips are now swiped **sideways**; up and down is a setting.
- A clip can **move on to the next one** when it ends instead of repeating, and Clips remember their own **mute and speed**.
- With clips in several folders, **All folders** can be narrowed to one of them.
- A **Music** tab in Videos lists music videos: videos kept beside songs (on a computer, in your music folders), with **Show in Music videos** and **Not a music video** to correct it.

### Movies and Series in Videos
- A **Movies** tab: videos of 40 minutes or more that you did not film, as a wall of posters made from the film itself, with the ones you are part-way through on top. A tap carries on where you stopped.
- A **Series** tab: episodes named like `Show S01E02` or `1x02`, or kept in `Show/Season 1`, grouped by show and season, with a button for the next one.
- Tapping a movie opens its **page**: poster, length, Play or Resume, and **Edit details** for your own title, year, stars, note and tags. Tags filter the Movies tab; a series can be given stars, a note and tags too. The video file is never changed.
- In the full player, a **5-second countdown** shows what plays next, with Cancel and Play now. It can be switched off in Video settings.
- A **poster** picture and a `.nfo` description kept beside a film are used when present.
- **Show in Movies**, **Not a movie** and **Not part of a series** in a video's menu correct mistakes.

### Videos keeps up with your files
- **New videos appear** when you come back to PORTA, not only when you open Videos. **Pull down** any Videos tab, or Explore, to look for them, and **Refresh library** in Video settings now searches the device.
- Videos **no longer disappear from the list while PORTA is scanning**, and a video you opened once and deleted since is no longer listed.

### One way to sort and select
- Every list has the same **Sort** sheet, with the same names and plain directions such as "Newest first". Choose the current order again to turn it around. **Browse**, **Haven** and **Albums** can now be reversed, and **Recent, Favorites and collections** sort by name, size or file type. Saved choices are kept.
- **Selecting files** shows the same bar everywhere: count, Select all or none, and **Actions**. In Documents, Favorites and Merge PDFs are now under Actions. Haven gained Select all.

### Gallery: camera photos and clips by day
- **Gallery** has its own tile at the top of Home, and is in More and the sidebar. It shows the photos and short videos from your **camera**, newest first, under day headings. Screenshots stay out. Images and Videos remain the complete lists.
- **Choose folders** adds any other folder that holds photos or videos, or switches the camera off. Files stay where they are.
- **On this day** shows what you took on the same date in earlier years.
- **Pinch** to change the picture size, and drag the **handle** at the side to jump to a month.
- **Clips play in place** between the photos and stop when you move on. "Open in player" opens the full player.
- **Albums** holds Camera, Favorites, Clips and each folder you added. While selecting, one tap selects a whole day.
- Images no longer lists pictures that were opened once and have been deleted since.

### Images: an editor that keeps the original
- **Edit**, in the picture viewer, can **crop** (free or a fixed shape), **rotate, flip and straighten**, change **brightness, contrast, colour and warmth**, apply seven **filters**, and **draw** with a pen or highlighter, with undo and redo.
- **Save copy** always makes a new picture beside the original and shows it. The original is never changed. The copy keeps the date the photo was taken (Android) and leaves out where.

### Videos: Clips
- A **Clips** tab in Videos gathers short upright videos. Tap one to play it full screen, **swipe up for the next**; each repeats until you move on. Tap to pause, hold to play faster, and use the thin line to seek.
- Got one wrong? **Not a clip** and **Show in Clips**, in the video menus, are remembered. **Camera videos** can be switched on in the tab.
- Clips stay out of Continue watching and history, in Gallery too, unless you open them in the player.
- Videos now notices **new, moved and deleted files** by itself and with Refresh library, as Documents and Audio do.

### Images: thumbnails, dates and a new viewer
- **Large photos have thumbnails.** Pictures over 2 MB showed a plain icon before. On Android thumbnails are now kept, so they come back at once.
- Images opens as a **grid, newest first, by month**. The date is when the camera took the picture, so photos copied from an old phone sort where they belong. Sort by Date, Name or Size, in either direction. "Load more" is gone: every picture is there.
- **Selecting** works in the grid too (press and hold), with Share, Favorites, collections, Copy, Move and Delete.
- A new **viewer**: the next picture follows your finger, a tap hides the bars, dragging down closes it, and Share, Favorites and Delete are one tap away.
- **HEIC photos** open on Android 9 and later.
- **New, moved and deleted photos** are noticed by themselves when Images opens or you come back to it, and when you pull the list down.

### Documents and Audio: new files show up
- **New, moved and deleted files** are looked for when Documents or Audio opens and when you come back to PORTA, if the last scan is more than a minute old, as Images already did.
- **Refresh library** (the Documents menu, and Documents and Audio settings) and **pulling the list down** now rescan the device when PORTA may read it. They used to re-read only PORTA's own list, so files added since the last scan did not appear. Without storage access they still re-read PORTA's list.

### Documents: PDF reading comfort
- A new **Reading options** button in the PDF viewer sets the **page tone** (Original, Warm, Dim or Night, which turns pages dark with light text) and the **scroll direction** (Vertical, or Horizontal one page at a time). Both are remembered for every PDF. They only change how pages are drawn; the file is not changed.
- A new **Page thumbnails** button opens a grid of every page; tap one to jump to it. The page you are on is outlined.
- A **progress slider** under the page number moves through a PDF; the page changes when you let go.

### Print, convert to PDF and PDF tools (Android)
- **Print** in the file menus (Documents, Browse, Recent, Images lists) for PDFs, pictures, text, Word, Excel, PowerPoint, CSV and TSV. Android's own print dialog opens, so the printer, paper and pages are chosen there. A PDF is sent as it is; Word, sheets, slides and tables are laid out as a PDF in memory first. Nothing is saved.
- **Convert to PDF** saves a new PDF beside Word, Excel, PowerPoint, CSV, TSV, text and picture files, named after the original, and never overwrites a file. The menu says what the PDF keeps: Word gives text, headings and lists (pictures, tables and fonts are left out), sheets give the cell values, slides give each slide's text on its own page, and pictures are fitted to a page.
- **PDF tools…** in a PDF's menu: **Split** by page ranges or every few pages, **Make smaller** (a copy made of pictures; it says so, and saves nothing if the copy would not be clearly smaller), **Save pages as pictures** (PNG) and **Extract text** (a text file; a scan with no text says so). Each saves new files and leaves the PDF alone.
- **Arrange pages…** in PDF tools: drag pages into a new order, turn or remove them, and add pages from another PDF or from pictures. **New PDF…** in the Documents menu starts empty, for example to make one PDF from photos. The result is always a new file, and a photo's place and date are left out of it.
- **A clearer reading screen** for PDF, Word, slides and text: the page fills the screen; tap or scroll to hide the bars, which hold the main actions. Back closes a search before it closes the document, a tap beside a small page reaches the bars, and spreadsheets have Find and Go to cell at the bottom. Zoom, fit, print, PDF tools and File information are under ⋮.
- **A smaller PDF bar** (a thin page line and one row of buttons); the line stays when the bars are hidden. After a PDF tool, Arrange pages, Merge, a page edit or Convert to PDF, the message has **Open** for the new file.
- **Keep screen on** while a document is open (Documents settings, on by default).
- **Search in Reader view** for PDF and Word, and a **Contents** list of Word headings.
- **Code is coloured by file type**, in clearer light and dark colours; `#fff`, `#include` and web addresses are no longer read as comments.
- **Documents Explore works like Audio's:** All documents, Saved in PORTA, search inside a folder, counts, and folders as a list or grid.
- In the PDF viewer, a **⋮ menu** next to the other buttons offers **Print** and **PDF tools…**, the same as in the file menus. Print is offered when the phone can print; PDF tools only for a PDF PORTA can save beside, not a document handed over by the system picker.
- The page hints in the Split and Save pages as pictures dialogs wrap instead of being cut off on a narrow phone.
- Not done: **editing a PDF's title and author**, because PORTA's PDF engine cannot write them and a hand-made writer could corrupt files.

### Documents: file actions
- A document's **⋮ menu** now offers **Add to a collection**, **Share**, **Open with…**, **Copy to…**, **Move to…**, **Rename** and **Delete**, next to Favorites and Document information. Selecting several documents shows the same actions under ⋮ in the selection bar.
- Rename, Copy and Move never overwrite a file that has the name; Delete goes to the shared bin, or removes the file for good after a second question. They work on files PORTA can reach by path, and are greyed out for files opened through the system picker.
- Your reading place, bookmarks, Recently opened entry, highlights and notes **follow a renamed or moved document**, and are dropped when you delete it for good. Android's file index is told, so lists and counts update at once.
- In the selection bar, **Select all** is now an icon (its tooltip still says "Select all N" or "Deselect all"), so the bar's ⋮, Favorites and Merge buttons fit on a narrow phone.
- **Open with…** tells the other app the document's type (PDF, Word, Excel and so on) so the right apps are offered.

### Audio: library header
- Audio's library top now moves in three parts, like Documents': the **banner** is the start of the list and returns only at the very top; the **tabs and chips** come back first on scrolling the other way, exactly as far as your finger moves; the **count and the Play all, Shuffle, Sort, Filter and Select buttons** come out from under them next, so you can start a selection from anywhere in a long list. While selecting, the selection bar stays at the top. The Albums, Artists and Genres lists have the same count and sort row.

### Documents: library
- The **Folders** tab now works like Audio's: folders are grouped by storage (Internal storage, SD card, connected drives), each folder is a card showing how many documents it holds and where it is, and opening one lets you swipe across the other folders. **Show in Explore** opens the folder in Explore. Explore's home also gained the Storage heading and a storage icon per volume.
- The type tiles at the top of Documents' All tab are gone, because they repeated the tabs and each tab's own "N documents" count. The list starts higher.
- A **grid view** shows each document as a card. The choice is remembered.
- Documents no longer count **skimming** as reading: a place is saved, and a document is added to Recently opened, only after you stay on it for 8 seconds. Closing a document never replaces the place you had reached with one you only scrolled past.
- The **Resume reading** card at the top of Documents is now off by default, because Home already shows where you left off. **Show Resume reading on Documents home** in Documents settings brings it back; the **Continue reading** chip still lists everything.
- Documents' **banner** is the start of the list: it scrolls away as you scroll down and comes back only when the list is back at its top, however far you scroll up before that. The **tabs and chips** slide away with the list and slide back in smoothly, by exactly as far as your finger moves, as soon as you scroll up, wherever in the list you are. The **count and the sort, view and select buttons** move on their own, as in Audio: on the way up they come out from under the tabs once the tabs are back, so a selection can start from any point of a long list; on the way down they leave after the tabs. While selecting, the selection bar stays at the top. Pulling a list down at the top **refreshes** the library.
- Documents **always opens on Library**, even if you left it in Explore. **Back** in Explore goes up a folder, then to Library, then (as before) through the tabs to All and out.
- Document names take **one line**, in bold, and the type, size and date line under them is smaller and faded.
- Messages with an action (such as "Choose file", "Resume" or "Undo") now **hide by themselves** after a few seconds instead of staying on screen.
- The **Presentations** tab in Documents is now called **Slides** (the same files: PPT, PPTX and the rest).
- In Documents, **Back** from a type tab (such as Slides) or Folders returns to **All**; Back on All leaves Documents.
- Documents show a **preview of the first page** instead of a plain icon, in lists and in the grid: PDF, Word and PowerPoint pages, the first cells of Excel, CSV and TSV files, and the first lines of text, source and web files. Pictures are drawn one at a time on this device, kept in memory only, never saved or sent. Protected, damaged, very large or non-local files keep their icon. **Show previews** in Documents settings turns them off.
- **Merge PDFs**: select two or more local PDFs, confirm, and PORTA saves a new `name (merged).pdf` next to the first. The originals are not changed.

### Documents: PDF page tools
- In Page thumbnails, **Select** pages and choose **Extract**, **Rotate** or **Delete**. Each saves a **new** PDF next to the original (for example `report (page 2).pdf`) and says so; the original is never changed and an existing file is never overwritten. PDFs with a password cannot be changed; PORTA does not remove passwords.

### Documents: highlights and notes
- Select text in a PDF to **Highlight**, **Underline**, **Strikethrough** or add a **Note**. Contents shows **Highlights and notes** for the document: tap one to jump to its page, remove it, add a note to the current page, or copy all notes. They are kept by PORTA in its own storage, so the PDF is not changed (and the marks are not in the file if you share it).

### Documents: reader view and slideshow
- **Reader view** for PDF (in Reading options) and Word (new button): the text only, reflowed to the screen, with smaller and larger text kept for next time. A PDF page with no text says it may be a scan; there is no OCR.
- **Present** for PowerPoint files: a full-screen slideshow with tap zones (left for the previous slide, middle for controls, right for the next), swipe, and Back to leave the show. **Speaker notes** are shown on slides that have them. No animations or transitions.

### Playback notification
- **Fixed: release builds lost the pictures of the player buttons**, which on Android 13 and newer could keep the playback notification from appearing at all.
- The notification has a **skip back** button and, while a song plays, a **heart** that adds it to Favorites or takes it out. Paused, the heart becomes an **X** that stops playback. Videos and files from Haven always show the X.
- For songs with synced lyrics, **the line being sung** shows under the song name in place of the artist. Bluetooth and car displays show it too.
- **Fixed:** Stop now takes the notification away while PORTA is open, and the notification no longer shows an earlier song's cover.
- **Tapping the notification opens Now Playing** over whatever PORTA was showing, such as a PDF; Back returns there. For a video it opens the video player.
- The status bar shows PORTA's arches instead of a plain square.

## [0.0.1] — 22 December 2026

### Storage access fix
- PORTA now **asks for All files access itself**, in the same way as the notification question: once Home opens, a dialog "Let PORTA find your files?" says what it is for and offers **Allow** (opens Android's page for PORTA directly) or **Not now**. "Not now" is remembered, so it does not ask again at every start; the "Allow access" line on Home and Settings stay for later. Closing the dialog without answering asks again next time.
- The name under the launcher icon (and in the recent-apps list) is now **Porta**, not all capitals.
- The release app can now ask for **All files access** (Android 11 and newer). Before, only debug builds declared it, so an installed release reported storage as unavailable and never showed a way to turn it on. PORTA explains why in its prompts and opens Android's own settings page, where the person switches it on. Without it, the system picker and authorized folders still work. See ADR-005 in `docs/ARCHITECTURE.md`.
- Fixed: the button that opens Android's All files access page failed with "Android storage settings could not be opened" because it was started from the wrong context. It now opens the page, and PORTA picks the permission up when you come back.
- The version is now `0.0.1` while PORTA is still being built.

### Now Playing
- One unified Now Playing screen: cover, title block, progress, transport, and Lyrics, Equalizer and Queue in a single rising sheet with three heights. Dots and a swipe on the heading switch between them; the half-height layout keeps the details and the star and menu buttons clear of each other.
- **Landscape Now Playing** fills the whole screen, including behind the display notch, around a turning vinyl record. Turning the record in either direction seeks (clockwise forward); there is one progress bar. Round Equalizer, Lyrics and Queue buttons open a sheet that rises from the bottom, like the portrait one.
- Lyrics: one shared view with follow, sweep, distance fade and blur, a source pill, a settings sheet, and two-point timing calibration. Lyrics timing is remembered per song.
- Artwork-coloured backdrop; tracks without a cover get a curated palette.

### Sound
- A professional **Equalizer** inside Now Playing: 10 bands, more presets in groups, saved presets, bass, treble, preamp, balance, width, mono, night mode and limiter, with a live response curve.
- **Volume boost** from 100% to 200% with an automatic limiter. It works with the equalizer off.
- **Gapless playback** (on by default): the next track is opened shortly before the current one ends. Crossfade still has priority when it is on.
- **Play together with other apps** (off by default): PORTA stops asking Android for audio focus, so it neither pauses nor is paused by other apps.

### Listening tools
- **Sleep timer** with hour/minute/second wheels and quick buttons (15, 30, 45, 60 minutes), plus **Stop after this track** for any track in the queue.
- **Jump to time** and **A-B repeat** in the Now Playing menu.
- **Listening recap** in Audio settings: time listened, plays, top tracks and artists and a month-by-month chart for each year. It is built on the device only and only while Count plays is on.

### Your files
- Share, Open with, Rename, **Copy to** and **Move to** another folder, and **Delete to a bin** with restore and delete for good, from the song menu and the Now Playing menu. Nothing is ever overwritten. **Share track info** sends title, artist, album and length as text, never the file's location.
- Fixed: in the Now Playing menu, actions that ask a question first (Rename, Delete) did nothing after the answer.
- Names with `%` or `#` now work with file actions.

### Audio library
- Ranked search with highlighting, per-list sort and filters, pull to refresh, a peek of what is hidden in scrolling tab rows, a swipeable folder pager and a visible Bin shortcut. The header follows the finger.

### Navigation and layout
- The full sidebar is for desktop-sized windows only. A phone held sideways gets a slim rail on Home and nothing inside a library. The whole app was checked in landscape.
- The window draws edge to edge, including the notch side in landscape.

### Online features (opt-in)
- New **Settings, Online features** screen and a question on the welcome screen. Everything is off until you turn it on; PORTA makes no network requests otherwise, and previewing a file never uses the network.
- **Update check:** asks GitHub for the newest PORTA release (once a day when PORTA opens, or on demand), shows the release page link and downloads nothing.
- All online access goes through one gateway: HTTPS only, a fixed list of hosts per feature, redirects re-checked, answers size-capped, no cookies or device details, never a file name or path. A **Network activity** list shows what was sent to which host, with a Clear button.
- Android now declares the `INTERNET` permission (cleartext traffic stays off) for these features only.
- **Lyrics download:** a **Find lyrics online** button where a song has no lyrics (the Lyrics screen and the Now Playing lyrics sheet) looks the song up on LRCLIB, a free public lyrics database, and saves what it finds in PORTA like added offline lyrics (synced when available). It sends only the song's title, artist, album and length, never a file name, and only after you tap the button. The first tap asks you to allow it; a song without a title and artist in its details is not looked up. Switch it off in Settings, Online features. The audio file is never changed.
- Cover art and subtitle downloads are planned on the same gateway.

### Release tooling
- The release build is signed from a git-ignored `android/key.properties`. A workflow (`.github/workflows/release.yml`) builds, checks and publishes signed APKs when a `v*` tag is pushed. See the Releasing section of `docs/DEVELOPMENT.md`.

## [Earlier work] — Audio music videos & queue UX

### PORTA Audio
- Music videos are listed and played inside Audio, with an **Include music videos in Audio** setting (on by default) and an Android rule that includes videos from folders that already contain audio.
- Music videos open with an inline 16:9 surface in Now Playing; tap the surface to play or pause. Crossfade is skipped around video tracks, and notification artwork falls back to a local Video thumbnail.
- New **With lyrics** listening collection for tracks with embedded lyrics or a sibling `.lrc`/`.LRC`.
- Redesigned Queue with a current-playback header, jump-to-current, clear, shuffle/restore, reorder, remove, and MV/LYRICS badges.
- Queue and music-video behavior covered by `test/audio_music_video_test.dart`; the existing stress flow now uses the Queue's Back to Now Playing control.

## [1.0.0-phase1] — Phase 1 Baseline

### Application Shell & BRISK Design
- Warm **BRISK** light (parchment) and dark (charcoal & ember) themes with bundled offline `Inter` and `Plus Jakarta Sans` typography, gateway branding, and one-time onboarding.
- Responsive navigation: floating `PremiumDock` (**Home**, **Browse**, **Recent**, **More**) that auto-collapses while scrolling secondary tabs and restores on Back (pushed library workspaces show no dock), plus grouped desktop `PortaSidebar` and keyboard shortcuts (`Ctrl+O`, `Ctrl+K`).
- Home dashboard with gateway hero, live **Continue where you left off** cards (reading, video, audio), real library counts, **Recently opened**, **Favorites**, **My collections**, and **Storage & locations**.
- Unified **Settings** (`Appearance`, `Library & storage`, `Supported formats`, category settings, granular `Privacy & data` clearing, and `About` with package notices).
- Application and bundle identifier standardized to `com.brisk.porta` across Android, Linux, Windows, macOS, and iOS.

### Browse, Search & File Management
- Native single/multiple file pickers, Android Storage Access Framework folder grants, desktop folder browsing, and optional Android debug shared-volume SQLite index (`DeviceIndex`).
- Global search across indexed and known files with category, format, and folder filters plus memory-only search history.
- Unified file actions sheet and batch selection: Favorites, named collections (create, rename, add/remove, delete without deleting source files), file details, Android `FileProvider` sharing, locate folder, and non-overwriting path rename/copy/move/delete with confirmation.

### Images
- **Images** workspace (`All images` / `Folders` tabs, `Favorites`, search, sorting, list/grid views) with bounded 320 px thumbnails.
- Offline `JPEG`, `PNG`, `GIF`, `WebP`, and `BMP` decoding with signature validation, 24 MiB Android staging cap, gallery previous/next navigation, zoom/pan, view-only rotation, expanded mode, and EXIF inspection.

### PORTA Audio
- **Audio** Player and Explore workspaces (`Tracks`, `Albums`, `Artists`, `Playlists`, `Genres`, `Folders`) with collapsible scroll headers, per-list saved sort, and `Compact lists` toggle.
- Pure-Dart metadata/duration/artwork/lyrics reader for `MP3`, `FLAC`, `Ogg`, `Opus`, `M4A`, `WAV`, and `AIFF`, cached locally.
- App-wide queue (`AudioController`), persistent `MiniPlayer`, full `Now Playing` screen, Android notification/lock-screen/headset controls (`PortaMediaSession`), synchronized `.lrc` lyrics with timing offset, speed (`0.5×–3×`), sleep timer, bookmarks, in-app display-tag editor, M3U/M3U8 import/export (desktop), and 10-band equalizer with presets, bass boost, balance, and mono controls.

### PORTA Video
- **Video** Player and Explore workspaces with `Continue watching`, `Recently added`, `Recently watched`, `Most watched`, `Favorites`, playlists, and volume folder browsing.
- Single `VideoPlayback` texture shared across portrait, fullscreen, Android picture-in-picture, and in-app floating mini-player; coordinated with Audio via `MediaCoordinator`.
- Gesture controls (double-tap skip, swipe seek/volume/brightness, pinch zoom), screen lock, embedded & sidecar `.srt`/`.vtt` subtitles with timing/style controls, audio track selection/sync, chapters, bookmarks, A–B repeat, frame stepping, speed (`0.25×–3×`), and playback diagnostics.

### PORTA Documents & Offline Office
- **Documents** Library and Explore workspaces (`All`, `PDF`, `Word`, `Spreadsheets`, `Presentations`, `Text & code`, `Web`, `Other`, `Folders`) with reading progress and resume prompts.
- **PDF (`pdfrx`):** Offline page rendering, zoom/pan/fit, Go to page, bookmarks, table-of-contents outline, text search, and encrypted-PDF password prompts.
- **Spreadsheets (`XLSX`/`XLSM`/`CSV`/`TSV`):** Custom sparse isolate parser and `SpreadsheetGrid` with sheet tabs, frozen headers, pinch zoom, formula inspection, Go to cell, and Find.
- **Word & Presentations (`DOCX`/`PPTX`):** Offline previews via vendored `office_viewer_engine_dart` with alignment, page/table splitting, line spacing, and slide-frame fixes, plus safe omission notices for unsupported embeddings/media.
- **HTML & Text:** Static HTML preview + source toggle (no scripts or remote fetches) and UTF-8/UTF-16/Latin-1 text/code reader with line numbers, Go to line, wrapping, and search.
