# PORTA Audio — design, playback architecture and capabilities

Supporting phrase: *Your sound, in one place.* This document covers the decisions, the data flow, and what the engine can actually do. The screen-by-screen status is in the [Audio screen matrix](AUDIO-SCREEN-MATRIX.md). Evidence and open gates are in the [Phase 1 baseline](../milestones/phase-1-baseline.md).

## Decision log

| Decision | Kind | Reason |
| --- | --- | --- |
| ~~Every new application session opens Audio on **Player**; Explore is remembered for the session.~~ Replaced: opening Audio from Home always shows **Library** (Player). The Explore button switches to Explore. The open folder, the Player tab and scroll offsets are still remembered only in memory for the session. | User brief (2026-12-03) | `openAudioWorkspace(workspace: AudioWorkspace.player)` from Home. `locateInExplore` still opens Explore on purpose. Nothing is written to preferences. |
| Now Playing takes its colours from the track's artwork. A track without artwork gets a random cool colour (teal, indigo, violet, ocean blue, emerald, cyan, deep purple, orchid, midnight), kept for that track for the session; two tracks in a row never get the same one. Light or dark still follows the app. | User brief (2026-12-03) | `NowPlayingTheme` seeds `ColorScheme.fromImageProvider` (fidelity variant) from the cover decoded at 96 px, entirely on the device. Track changes cross-fade over 450 ms, or instantly with reduced motion. Menus, sheets and Lyrics opened from Now Playing use the same colours. Contrast on real covers needs a device check. |
| Now Playing follows the flagship prototype (2026-12-03): soft colour fields in the track's colours drift behind the page over a faint grain; the cover rests at 93% with a lighter shadow while paused; the seek bar thickens while dragged; the play button is a gradient circle with a glow; three small level bars sit beside the title; a bottom row holds Equalizer, the current lyric line (tap or drag up for Lyrics) and Queue, which left the app bar. | User brief (prototype HTML, partly pasted) | The drift and level bars follow the playback position, not a clock: they rest when paused, stop with reduced motion, and never redraw on their own. Soft radial gradients replace the prototype's blur for phone performance. Fonts stay PORTA's bundled ones; nothing loads from the network. The prototype's album-specific snow effect was not adopted. Shuffle and repeat keep their text badges instead of the prototype's dot, so state never depends on colour. |
| Scrolling hides only the dock. The video and audio mini-players stay and move down into the dock's place, keeping clear of the system navigation area. | User brief (2026-12-03), replacing "the whole layer hides" | `PortaBottomChrome` wraps only the dock in `BottomChromeSlide`; `_SystemInset` grows by the bottom inset as the dock hides. |
| Library's Folders tab lists every folder that holds audio, flat, under **Internal storage**, **SD card** and **Other locations** (only the groups present). A folder opens as its own track list inside Library; Back returns to Folders. It no longer switches to Explore, which keeps the folder tree. | User brief (2026-12-03) | `LibraryFoldersView` and `storageOf` (`library_folders_view.dart`). Storage comes from Android's mounted volumes (primary, removable SD), then from `/storage/emulated/…` and `/storage/XXXX-XXXX` paths; desktop folders fall under Other locations. Needs a phone check with a real SD card. |
| Sort order is saved per list context (`tracks`, `albums`, `explore`, `collection:<name>`, `album-detail`, `artist-detail`, `genre-detail`) and survives restarts. Ties break by title, then file reference. | User feedback (Milestone 16) | Reported as forgotten after restart. The workspace choice itself stays session-only. |
| While scrolling down a long list, the collection chips, the Play all/Shuffle/Sort/Filter row, the Player/Explore switch and the status banner move away. They return on the first reverse scroll (24 px) or at the top. Lists with less than 240 px to scroll never hide anything. Reduced motion removes the animation. *Player now uses the next two rules; Explore keeps this one.* | User feedback (Milestone 16); thresholds are an engineering choice | More room for tracks without hiding navigation or playback. |
| On phones, the mini-players and the dock form one bottom layer that slides down with the scroll and back on scroll up, following the finger and settling at either end. This replaces "the mini-player never moves". | User brief (Audio Experience upgrade, 2026-12-03) | One stable layer across Home and every workspace. See [Phase 2 Audio Experience](../milestones/phase-2-audio-experience.md). |
| In Player, scrolling down is spent first on the header, which disappears from its top edge (title banner, then tabs, then chips and status line) while the list stays still; then the list scrolls and the bottom layer slides away. Scrolling up returns the bottom layer first, then the header. A drag that ends with the header part-hidden settles on the nearer end. This replaces "the header and tabs never move" for Player. | User brief (Audio Experience upgrade, 2026-12-03); mechanism is an engineering choice | Shared `CollapsingHeaderPhysics` hands the header exactly the pixels the list does not scroll, so content never moves faster than the finger. |
| One `AudioController` for the whole app. Screens never own a player. | Approved (brief) | One queue and one audible session. Switching workspace, leaving Audio or opening another viewer never stops music. |
| Reuse `PlaybackSession` (libmpv via media_kit) for each queued track and create a new session per track. | Engineering recommendation | The session's lease, focus and protocol restrictions already pass native tests. A new session per track keeps one file lease at a time. Consequence: no gapless playback (see capabilities). |
| Read tags with a pure-Dart reader instead of a new package or Android `MediaMetadataRetriever`. | Engineering recommendation | One implementation for Android, Linux and Windows. It is testable offline, adds no dependency or license obligation, and reads metadata only, never audio samples. |
| Persist audio data in bounded JSON (`porta-audio-v1.json`, `porta-audio-catalog-v1.json`) rather than adding SQLite. | Engineering recommendation | Follows ADR-003 and adds no dependency. The catalog has a 50,000-entry limit and its writes are debounced. Revisit if libraries far beyond 20,000 tracks need indexed queries. |
| Favorites are PORTA's shared Favorites, filtered to audio. | Approved (brief) | No second favorites store. The existing 100-item Favorites limit applies to all file types. |
| Choosing a track in a list replaces the queue with that list. Play next and Add to queue extend it. | Engineering recommendation | Matches common players. Explained in the queue screen and action labels. |
| Clearing the whole queue stops playback and asks first. Clearing upcoming tracks does not stop playback. | Approved (brief) | — |
| A play counts after 30 seconds of real listening, or half the track when that is shorter. Unknown durations use 30 seconds. Seeking, pausing, reopening screens and rebuilds never add a play. Each new playback, including each Repeat one pass and playing a finished track again, can count once. Recently played needs 10 seconds of listening, or the track finishing. Most played shows the count. | Brief recommendation, adopted in Milestone 16 (previously half or 4 minutes) | Accidental taps and skips do not inflate statistics. Existing counts were kept. |
| Positions are remembered only for tracks of 10 minutes or more (long-form). | Engineering recommendation | Resume suits audiobooks and lectures. Music restarts from the beginning. |
| ~~Swipe-down to collapse Now Playing is not enabled.~~ Replaced: dragging down anywhere on Now Playing collapses it once the page has moved 25% of the screen height or on a downward flick (700 px/s); a shorter drag springs back. Content that can scroll keeps its own drags until it is at its top. The collapse button and system Back remain. | User brief (Audio Experience upgrade, 2026-12-03), reversing the earlier engineering recommendation | The earlier concern (competition with scrolling) is handled by letting scrollable content win first. Horizontal swipes on the artwork still change track. Needs a check with Android gesture navigation on a phone. |
| Video pauses the music. Images, PDFs and documents do not. | Approved (brief) | One audible session at a time. |
| The equalizer uses FFmpeg filters through libmpv's `af` property, not Android `audiofx`. | Engineering decision (Milestone 16) | `audiofx` needs the player's audio session ID, which libmpv does not expose; session 0 would change other apps' audio. Filters apply only to PORTA's stream on every platform and add no dependency. Engine support is read back and reported honestly. |
| Crossfade, gapless, ReplayGain, normalisation, spatial effects and in-file tag editing are not shown. | Engineering recommendation | They are not implemented, so showing them would be a control that does nothing. The Equalizer screen names them as unavailable. |
| Recently played and play counts have separate switches. The old single switch carries over to both. | Brief (Milestone 16, second pass) | Separate privacy choices, without losing an earlier opt-out. |
| Track details can be edited in PORTA only, never written to the file. Only values that differ from the file are stored, so later file changes still show for untouched fields. | Engineering decision (Milestone 16) | Writing tags safely needs a format-aware writer and independent verification, which PORTA does not have yet. |
| Repeat and shuffle show their state with an icon and a text badge (ALL, ONE, ON), a tooltip and an announcement, not colour alone. | User feedback (Milestone 16) | The repeat state was reported as unclear. |

## Data flow

```
Home → Audio tile ─────────────► AudioWorkspaceScreen
                                   ├─ Player: Tracks · Albums · Artists · Playlists · Genres · Folders 
                                   └─ Explore: storage roots → folders → files
                                          │ (both read)
DeviceLibrary (Android index) ─┐          ▼
LocalLibrary (saved files) ────┼──► AudioLibrary ──► tag_reader (bounded reads)
Music folders (desktop) ───────┘          │               │
                                          ▼               ▼
                                     track list ◄──── AudioStore (catalog, playlists,
                                          │            history, positions, settings)
          tap a track / Play all          ▼
          ───────────────────────► AudioController ──► PlayQueue (pure logic)
                                          │
                     one at a time        ▼
                                   PlaybackSession (libmpv, lease, audio focus)
                                          │ notifies
             ┌────────────────────────────┼─────────────────────────┐
             ▼                            ▼                         ▼
        MiniPlayer                  NowPlayingScreen          PortaMediaSession
   (Home, Audio pages)          (queue, lyrics, timer)   (notification, lock screen,
                                                          headset, Bluetooth)
```

Example: tapping track 3 of an album calls `controller.playTracks(album.tracks, start: 2)`. The queue replaces its entries, and `_load` releases any previous session. It then reopens the file through `reopenFile`, which on Android re-checks access and returns a read-only descriptor. Next it creates a `PlaybackSession` and opens it. When the session reports `ready`, the controller applies the current speed and volume, seeks to a saved position for long-form audio, and plays. When the session reports `ended`, the controller asks the queue for `automaticNext`. Repeat one replays, repeat all wraps, and with repeat off it stops at the end. That work runs in a microtask, because the session is still notifying its listeners at that moment.

## Interaction rules

- **Back:** in selection mode, Back cancels the selection first. In Explore, it goes to the parent folder, then the top of Explore, then Library. Only Back in Library leaves Audio. Collapsing Now Playing returns to where it was opened and never stops playback.
- **Mini-player:** shown on Home tabs, Audio pages and, on phones, every library workspace (in the shared bottom layer) while a track is loaded. Tapping the title area opens Now Playing for the existing session. A Stop control appears while paused. It is not shown inside file viewers, so their controls stay clear.
- **Selection:** long-press or the checklist button. "Select all N" always names its scope, which is every track the list currently shows after its filters.
- **Keyboard (desktop):** Space toggles play in Now Playing and the arrow keys seek. In Audio, Ctrl+F searches, Ctrl+Space plays or pauses, and Ctrl+←/→ change track. Escape closes viewers as before.
- **Motion:** Now Playing grows out of the tapped mini-player over 320 ms (container transform: one translation and clip per frame, page laid out once) and shrinks back over 260 ms; the Queue sheet slides up; the mini-player grows over 200 ms. Opening and closing are instant when the system asks to reduce motion; a drag still follows the finger.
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

### Features

| Feature | Android | Linux | Windows | Notes |
| --- | --- | --- | --- | --- |
| Queue, next, previous, shuffle, repeat | Implemented | Implemented | Implemented | Controller tests with a fake engine. Opt-in libmpv queue test for Linux. |
| Background playback | Implemented | Desktop keeps playing when minimized | Same as Linux | Android uses the existing foreground media service. |
| Notification / lock screen / headset / Bluetooth | Implemented: play, pause, previous, next, seek, stop, artwork, queue | — | — | Not verified on device. |
| Speed 0.5–3× with pitch kept | Implemented | Implemented | Implemented | mpv keeps pitch by default (`audio-pitch-correction`). |
| Sleep timer, including end of track | Implemented | Implemented | Implemented | A Dart timer in the app process. Android keeps the process alive while the media service runs. A forced stop cancels it. |
| Resume positions and bookmarks | Implemented | Implemented | Implemented | Long-form tracks only. |
| Lyrics (embedded, sibling `.lrc`, a chosen local file) | Implemented | Implemented | Implemented | Synchronized highlighting and auto-scroll, tap a line to seek, saved size and alignment. Never downloaded. |
| M3U/M3U8 import and export | Implemented (Android SAF document/create picker & Desktop file selector) | Implemented | Implemented | Remote entries are skipped, never fetched. Relative entries without a local path on Android SAF imports are counted and skipped. |
| 10-band equalizer, presets, custom presets, bass boost, balance, mono | Implemented, engine support not verified | Implemented, engine support not verified | Implemented, not verified | FFmpeg `equalizer`, `bass`, `pan` and `stereotools` with automatic headroom. Unit tests with a fake engine; opt-in native test for Linux. The screen says when the engine rejects the filters. |
| ReplayGain & crossfade | Implemented | Implemented | Implemented | Track/Album/Off + Preamp (-6..+6 dB) via `libmpv` options + ID3v2 `TXXX` / Vorbis / MP4 tag reading; dual-session crossfade (2–12 s) with shared audio-focus handoff. |
| Virtualizer | Not implemented | Not implemented | Not implemented | Named as unavailable on the Equalizer screen. |
| Gapless playback | Not supported | Not supported | Not supported | Overlapping crossfade handles seamless track transitions when enabled. |
| In-file tag editing | Not implemented | Not implemented | Not implemented | Needs a safe, format-aware writer. M16 adds PORTA-only edits of track details (files untouched). |
| Output device selection | Not implemented | Not implemented | Not implemented | Android routes audio through the system output switcher. |

### Android background behavior

Audio continues when PORTA is minimized, another app opens, the screen locks, or another PORTA viewer opens. It pauses on interruptions from other apps, as Android requests through audio focus, and when headphones disconnect. When the task is swiped away while paused, the session ends. While playing, the foreground service keeps it alive. **Force stop** from Android Settings ends the process and its playback. PORTA cannot and does not try to prevent that.

## Privacy

Everything above works offline. PORTA does not fetch artwork, lyrics, artist information or playlist URLs. Library data, playlists, history and positions stay in app-private storage, which is excluded from Android backup by the existing data-extraction rules. Metadata, artwork, playlist and lyric files are treated as untrusted. Reads are bounded: tags up to 16 MiB, artwork 8 MiB, lyrics files 512 KiB, playlists 4 MiB. Malformed structures produce empty fields rather than errors. Original files are never modified.
