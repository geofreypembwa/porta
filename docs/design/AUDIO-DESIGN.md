# PORTA Audio — design, playback architecture and capabilities

Supporting phrase: *Your sound, in one place.* This document covers the decisions, the data flow, and what the engine can actually do. The screen-by-screen status is in the [Audio screen matrix](AUDIO-SCREEN-MATRIX.md). Evidence and open gates are in the [Phase 1 baseline](../milestones/phase-1-baseline.md).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| Every new application session opens Audio on **Player**. Explore, the open folder, the Player tab and scroll offsets are remembered only in memory for the session. | Approved product decision | From the brief. Implemented in `AudioServices` session fields. Nothing is written to preferences. Milestone 16 keeps this rule. |
| Sort order is saved per list context (`tracks`, `albums`, `explore`, `collection:<name>`, `album-detail`, `artist-detail`, `genre-detail`) and survives restarts. Ties break by title, then file reference. | User feedback (Milestone 16) | Reported as forgotten after restart. The workspace choice itself stays session-only. |
| While scrolling down a long list, the collection chips, the Play all/Shuffle/Sort/Filter row, the Player/Explore switch and the status banner move away. They return on the first reverse scroll (24 px) or at the top. The header, tabs and mini-player never move. Lists with less than 240 px to scroll never hide anything. Reduced motion removes the animation. | User feedback (Milestone 16); thresholds are an engineering choice | More room for tracks without hiding navigation or playback. |
| One `AudioController` for the whole app. Screens never own a player. | Approved (brief) | One queue and one audible session. Switching workspace, leaving Audio or opening another viewer never stops music. |
| Reuse `PlaybackSession` (libmpv via media_kit) for each queued track and create a new session per track. | Engineering recommendation | The session's lease, focus and protocol restrictions already pass native tests. A new session per track keeps one file lease at a time. Consequence: no gapless playback (see capabilities). |
| Read tags with a pure-Dart reader instead of a new package or Android `MediaMetadataRetriever`. | Engineering recommendation | One implementation for Android, Linux and Windows. It is testable offline, adds no dependency or license obligation, and reads metadata only, never audio samples. |
| Persist audio data in bounded JSON (`porta-audio-v1.json`, `porta-audio-catalog-v1.json`) rather than adding SQLite. | Engineering recommendation | Follows ADR-003 and adds no dependency. The catalog has a 50,000-entry limit and its writes are debounced. Revisit if libraries far beyond 20,000 tracks need indexed queries. |
| Favorites are PORTA's shared Favorites, filtered to audio. | Approved (brief) | No second favorites store. The existing 100-item Favorites limit applies to all file types. |
| Choosing a track in a list replaces the queue with that list. Play next and Add to queue extend it. | Engineering recommendation | Matches common players. Explained in the queue screen and action labels. |
| Clearing the whole queue stops playback and asks first. Clearing upcoming tracks does not stop playback. | Approved (brief) | — |
| A play counts after 30 seconds of real listening, or half the track when that is shorter. Unknown durations use 30 seconds. Seeking, pausing, reopening screens and rebuilds never add a play. Each new playback, including each Repeat one pass and playing a finished track again, can count once. Recently played needs 10 seconds of listening, or the track finishing. Most played shows the count. | Brief recommendation, adopted in Milestone 16 (previously half or 4 minutes) | Accidental taps and skips do not inflate statistics. Existing counts were kept. |
| Positions are remembered only for tracks of 10 minutes or more (long-form). | Engineering recommendation | Resume suits audiobooks and lectures. Music restarts from the beginning. |
| Swipe-down to collapse Now Playing is not enabled. Collapse button and system Back are used. | Engineering recommendation | The gesture competes with vertical scrolling on small screens and Android's gesture navigation. Horizontal swipes on the artwork change track. |
| Video pauses the music. Images, PDFs and documents do not. | Approved (brief) | One audible session at a time. |
| Music videos are standalone video files in music folders. Audio includes them by default, with an **Include music videos in Audio** setting; Android also includes videos whose parent folder contains audio. | Approved feature brief | Keeps music videos with the music without a second scan of the whole device. The setting can be turned off where only audio is wanted. |
| A music video opened from Audio plays inline in Now Playing through Audio's queue and `MusicVideoSession`. Opened from Video, it keeps Video's controller, queue and history. | Approved feature brief | One playback path per entry point; neither workspace takes over the other's queue. |
| Crossfade is disabled when the current or next track is a video. | Engineering recommendation | A dual-session crossfade would start the next video before the current one finishes and would be visible in the inline surface. |
| The **With lyrics** collection lists tracks with embedded lyrics or a sibling `.lrc` file. Availability is checked lazily and cached for the session. | Approved feature brief | Keeps opening the collection fast and never downloads lyrics. |
| The Queue opens with a compact current-playback header, jump-to-current, clear, shuffle, reorder, remove, and MV/LYRICS badges. | Approved feature brief | Keeps playback context visible while managing the queue. |
| The equalizer uses FFmpeg filters through libmpv's `af` property, not Android `audiofx`. | Engineering decision (Milestone 16) | `audiofx` needs the player's audio session ID, which libmpv does not expose; session 0 would change other apps' audio. Filters apply only to PORTA's stream on every platform and add no dependency. Engine support is read back and reported honestly. |
| Gapless playback, normalisation, spatial effects, a virtualizer and in-file tag editing are not shown. | Engineering recommendation | They are not implemented, so showing them would be a control that does nothing. The Equalizer screen names them as unavailable. |
| Recently played and play counts have separate switches. The old single switch carries over to both. | Brief (Milestone 16, second pass) | Separate privacy choices, without losing an earlier opt-out. |
| Track details can be edited in PORTA only, never written to the file. Only values that differ from the file are stored, so later file changes still show for untouched fields. | Engineering decision (Milestone 16) | Writing tags safely needs a format-aware writer and independent verification, which PORTA does not have yet. |
| Repeat and shuffle show their state with the glyph inside a tonal field, a tooltip and a spoken announcement, not colour alone. | Now Playing redesign (2026-12-08), superseding the text badges of Milestone 16 | The tonal field is a shape cue that survives monochrome; repeat-one still has its own glyph. The tooltip and the announcement carry the words. |
| A track with no embedded cover is coloured from a curated palette picked by a stable hash of the track's reference, not from a live random number. | No-cover-art theming request (2026-12-09) | Hashing keeps the colours still through rebuilds, seeks and pauses without storing any state, while a library still looks varied. The six palettes stay inside the charcoal and parchment surfaces, so only the hue moves and text contrast holds. |

## Data flow

```
Home → Audio tile ─────────────► AudioWorkspaceScreen
                                   ├─ Player: Tracks · Albums · Artists · Playlists · Genres · Folders 
                                   └─ Explore: storage roots → folders → files
                                          │ (both read)
DeviceLibrary (Android index) ─┐          ▼
LocalLibrary (saved files) ────┼──► AudioLibrary ──► tag_reader (bounded reads)
Music folders (desktop, ───────┘          │               │
audio + music videos)                     ▼               ▼
                                     track list ◄──── AudioStore (catalog, playlists,
                                          │            history, positions, settings)
          tap a track / Play all          ▼
          ───────────────────────► AudioController ──► PlayQueue (pure logic)
                                          │
                     one at a time        ▼
                         PlaybackSession / MusicVideoSession (libmpv, lease, audio focus)
                                          │ notifies
             ┌────────────────────────────┼─────────────────────────┐
             ▼                            ▼                         ▼
        MiniPlayer                  NowPlayingScreen          PortaMediaSession
   (Home, Audio pages)      (queue, lyrics, timer, inline MV)  (notification, lock screen,
                                                               headset, Bluetooth)
```

Example: tapping track 3 of an album calls `controller.playTracks(album.tracks, start: 2)`. The queue replaces its entries, and `_load` releases any previous session. It then reopens the file through `reopenFile`, which on Android re-checks access and returns a read-only descriptor. Next it creates a `PlaybackSession`, or a `MusicVideoSession` when the entry is a video. When the session reports `ready`, the controller applies the current speed and volume, seeks to a saved position for long-form audio, and plays. When the session reports `ended`, the controller asks the queue for `automaticNext`. Repeat one replays, repeat all wraps, and with repeat off it stops at the end. That work runs in a microtask, because the session is still notifying its listeners at that moment. A `MusicVideoSession` exposes a `VideoController` through `VideoSurfaceSource`; Now Playing draws it inline and `AudioServices.artworkFor` falls back to a Video thumbnail when the file has no embedded artwork.

## Interaction rules

- **Back:** in selection mode, Back cancels the selection first. In Explore, it goes to the parent folder, then the storage list, then leaves Audio. Collapsing Now Playing returns to where it was opened and never stops playback. Back from Queue returns to Now Playing.
- **Mini-player:** shown on Home tabs and Audio pages while a track is loaded. Tapping the title area opens Now Playing for the existing session. A Stop control appears while paused. It is not shown inside file viewers, so their controls stay clear.
- **Music videos:** in Audio, the cover becomes a 16:9 inline video surface. Tapping it plays or pauses; it has no separate video controls. The MV badge identifies it, and crossfade stays off around it. Swipe-to-change-track remains for audio only.
- **Queue:** unified Spotify-inspired Queue experience across both `QueueScreen` and Now Playing's two-detent pull-up sheet (opens to a half detent at ~60% viewport height with the dimmed cover peeking above it, expands to ~92% below the status bar on a further upward swipe, returns to half on a downward scroll at the top of the list, and closes on the next downward drag): shows `Queue` + `Playing <Source>` (from the active playlist, album, artist, genre, folder, or search list), a compact pinned current track row (square cover, level indicator, accent title, badges, artist, and circular Play/Pause), header `Shuffle` + overflow (`Save as playlist`, `Clear upcoming`, confirmed `Clear queue`) controls, an upcoming-only list separated into `Next in queue` (`Play next`) and `Playing from:` / `Shuffling from:` context sections (shuffling only context tracks while keeping explicitly queued items pinned in order), clean rows with `≡` reorder handles + swipe-to-dismiss without inline `×` buttons, and MV/LYRICS badges.
- **Selection:** long-press or the checklist button. "Select all N" always names its scope, which is every track the list currently shows after its filters.
- **Keyboard (desktop):** Space toggles play in Now Playing and the arrow keys seek. In Audio, Ctrl+F searches, Ctrl+Space plays or pauses, and Ctrl+←/→ change track. Escape closes viewers as before.
- **Motion:** Now Playing slides smoothly up from / down into the mini-player card (`NowPlayingRoute`, `340 ms` open / `300 ms` close) and tracks upward drags on the mini-player or downward drags on Now Playing 1:1 with the finger and release speed. Horizontal cover drags slide artwork edge-to-edge alongside peeking neighboring covers (`240 ms` settle); the mini-player grows over `200 ms`. Programmatic animations are skipped when the system asks to reduce motion.
- **Now Playing backdrop:** the screen sits on the current track's own cover, out of focus and stretched behind everything, warmed with the accent and darkened top and bottom. It derives from embedded artwork only, so it never reaches the network. A file with no cover gets a curated palette instead — one of six deep-wash-and-accent pairs in `now_playing_palette.dart`, applied to the wash, the bloom, the play button, the seek bar, the favourite star and the artwork placeholder — chosen by a hash of the track's reference so the same file always looks the same. Both paths keep the title above 7:1 and the secondary metadata above 4.5:1.
- **Now Playing bottom section:** Equalizer, Lyrics and Queue are three independent destinations on the screen's own background, with no tray or shared surface. Equalizer and Queue use ~96 dp outer wing tap/drag targets while keeping their visible icons unchanged; the center Lyrics target keeps `'Lyrics'` when absent and previews 1–2 live lyric lines within the fixed 64 dp bar height when lyrics are available. Each opens its panel by tap or by an upward drag (`maxHeight` `0.76` for Equalizer/Lyrics and up to `0.92` below the status bar for Queue; drag down or tap scrim to dismiss). Queue rests at its half detent and follows the finger 1:1 between closed, half and full, with release speed deciding the target: a flick of about 240 px/s or faster steps one detent the way it was thrown (so a short upward swipe from half reaches full, and a short downward swipe from full returns to half or closes from half), while a slower release rests on the nearest detent. Grabbing the sheet mid-settle stops that animation and hands it back to the finger, and the same swipe continues into list scrolling once full.
- **Wide screens:** from 1100 logical pixels wide, Audio shows Now Playing as a right-hand pane instead of the mini-player.

## Capability matrix

Status words: **Implemented** (code connected to real behavior, automated tests where named), **Not verified on device** (not yet observed on a phone or desktop build), **Not implemented** (no control is shown).

### Formats

Decoding is libmpv/FFmpeg's. The Linux codec suite in Milestone 06 verified WAV (PCM), MP3, FLAC, Opus in Ogg, and AAC in M4A. Other extensions are recognized for listing (`wma`, `aiff`/`aif`, `amr`, `oga`, `m4b`, `mka`, `wv`, `ape`), but recognition is not playback support. Each still needs a real fixture on each target. A file that fails to decode is marked unavailable in the queue with a readable message.

| Tags | ID3v2.2–2.4 | FLAC / Vorbis / Opus comments | MP4 items | WAV INFO / id3 chunk | AIFF ID3 / NAME |
| --- | --- | --- | --- | --- | --- |
| Text fields | Tested | Tested | Tested | Tested | Implemented |
| Embedded artwork | Tested | Tested | Tested | Via ID3 chunk | Via ID3 chunk |
| Lyrics | USLT tested | LYRICS implemented | ©lyr implemented | — | — |
| Duration without decoding | — | Tested | Tested | Tested | — |

Since Milestone 16, MP3 durations come from the Xing/Info or VBRI header, or from size and bitrate for constant-bitrate files. Ogg Vorbis and Opus durations come from the final page's granule position. Tracks cached before this need Rebuild audio metadata once. MP3 and Opus fixtures are covered by `audio_remediation_test.dart`.

Music videos are decoded by the same libmpv/FFmpeg engine, so their container and codec support follows the Video workspace. Audio only lists video files found in music folders (or, on Android, in folders that already contain audio). An untagged music video stays in Tracks and Folders and does not create an "Unknown album" or "Unknown artist" group.

### Features

| Feature | Android | Linux | Windows | Notes |
| --- | --- | --- | --- | --- |
| Queue, next, previous, shuffle, repeat | Implemented | Implemented | Implemented | Controller tests with a fake engine. Opt-in libmpv queue test for Linux. Unified Queue header shows playback source, pinned active track with Play/Pause, Shuffle, Save/Clear menu, `Next in queue` + `Playing/Shuffling from:` upcoming sections, drag reorder, swipe remove, and MV/LYRICS badges. |
| Music videos in Audio | Implemented | Implemented | Implemented | Standalone videos in music folders, on by default with an Include music videos setting. Android includes videos in folders that contain audio. Inline 16:9 surface in Now Playing; Video tab playback is unchanged. Tested by `audio_music_video_test.dart`. |
| Desktop music folder exclusions | Implemented | Implemented | Implemented | A selected music root can exclude persistent subfolders such as Downloads or duplicate mirrors. Exclusions survive restart, are bounded, affect future scans only, and are removed when their root is removed. A missing or unreadable root remains configured and is reported without blocking readable roots. |
| With lyrics collection | Implemented | Implemented | Implemented | Tracks with embedded lyrics or a sibling `.lrc`/`.LRC`, detected lazily and cached per session. `audio_music_video_test.dart` covers detection. |
| Background playback | Implemented | Desktop keeps playing when minimized | Same as Linux | Android uses the existing foreground media service. |
| Notification / lock screen / headset / Bluetooth | Implemented: play, pause, previous, next, seek, stop, artwork, queue | — | — | Not verified on device. |
| Speed 0.5–3× with pitch kept | Implemented | Implemented | Implemented | mpv keeps pitch by default (`audio-pitch-correction`). |
| Sleep timer, including end of track | Implemented | Implemented | Implemented | A Dart timer in the app process. Android keeps the process alive while the media service runs. A forced stop cancels it. |
| Resume positions and bookmarks | Implemented | Implemented | Implemented | Long-form tracks only. |
| Lyrics (embedded, sibling `.lrc`, a chosen local file) | Implemented | Implemented | Implemented | Synchronized highlighting and auto-scroll, tap a line to seek, saved size and alignment. Never downloaded. |
| M3U/M3U8 import and export | Implemented (Android SAF document/create picker & Desktop file selector) | Implemented | Implemented | Remote entries are skipped, never fetched. Relative entries without a local path on Android SAF imports are counted and skipped. |
| 10-band equalizer, presets, custom presets, bass boost, balance, mono | Implemented, engine support not verified | Implemented, engine support not verified | Implemented, not verified | FFmpeg `equalizer`, `bass`, `pan` and `stereotools` with automatic headroom. Unit tests with a fake engine; opt-in native test for Linux. The screen says when the engine rejects the filters. |
| ReplayGain & crossfade | Implemented | Implemented | Implemented | Track/Album/Off + Preamp (-6..+6 dB) via `libmpv` options + ID3v2 `TXXX` / Vorbis / MP4 tag reading; dual-session crossfade (2–12 s) with shared audio-focus handoff. Crossfade is skipped when the current or next track is a music video. |
| Volume boost to 200% | Implemented | Implemented | Implemented | Gain plus an always-on limiter in the same `af` chain, so it works with the equalizer off. Slider in the Equalizer panel. |
| Jump to time, A-B repeat | Implemented | Implemented | Implemented | Now Playing menu. Setting B seeks back to A so the loop is heard at once. Tested by `audio_jump_loop_test.dart`. |
| Stop after this track | Implemented | Implemented | Implemented | Any queue track can carry the stop. Independent of the sleep timer. |
| Play together with other apps | Implemented | n/a | n/a | Off by default. When on, PORTA does not request Android audio focus. |
| Listening recap | Implemented | Implemented | Implemented | Month-by-month time and plays, top tracks and artists, per year, stored on the device only and only while Count plays is on. Cleared with the statistics. |
| Share track info | Implemented | Implemented | Implemented | Sends title, artist, album, length and format as text, never the file location. |
| Copy to, Move to | Implemented | Implemented | Implemented | Folders PORTA can write to. Never overwrites. Playlists, favorites, bookmarks and the queue follow a moved file. |
| Virtualizer | Not implemented | Not implemented | Not implemented | Named as unavailable on the Equalizer screen. |
| Gapless playback | Implemented | Implemented | Implemented | On by default. The next track is opened about 8 s before the end and started the moment the current one ends (measured about 0.16 s on the test phone). Skipped when crossfade is on, a sleep stop is set, or the next track is a music video. Tested by `audio_gapless_test.dart`. |
| In-file tag editing | Not implemented | Not implemented | Not implemented | Needs a safe, format-aware writer. M16 adds PORTA-only edits of track details (files untouched). |
| Output device selection | Not implemented | Not implemented | Not implemented | Android routes audio through the system output switcher. |

### Android background behavior

Audio continues when PORTA is minimized, another app opens, the screen locks, or another PORTA viewer opens. It pauses on interruptions from other apps, as Android requests through audio focus, and when headphones disconnect. When the task is swiped away while paused, the session ends. While playing, the foreground service keeps it alive. **Force stop** from Android Settings ends the process and its playback. PORTA cannot and does not try to prevent that.

## Privacy

Everything above works offline. PORTA does not fetch artwork, lyrics, artist information or playlist URLs. Music videos and their thumbnails stay local; a thumbnail is only loaded from the Video thumbnail cache when the music file has no embedded artwork. Library data, playlists, history and positions stay in app-private storage, which is excluded from Android backup by the existing data-extraction rules. Metadata, artwork, playlist and lyric files are treated as untrusted. Reads are bounded: tags up to 16 MiB, artwork 8 MiB, lyrics files 512 KiB, playlists 4 MiB. Malformed structures produce empty fields rather than errors. Original files are never modified.
