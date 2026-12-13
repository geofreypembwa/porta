# Reference study: Lark Player and Obsidian Music

Status: **observation record, not an approved design.** Captured on the owner's phone
(`A202SH`, Android 14, 1260 x 2730 at 408 dpi) by driving the real apps over adb:
UI-hierarchy dumps for bounds, `screenrecord` + frame extraction for timing, and held
`input motionevent` drags to test whether a sheet tracks the finger.

Purpose: collect motion, queue and lyrics behaviour worth adapting into PORTA. Every
item below was seen on the device; anything inferred is marked *(inferred)*.

---

## 1. Lark Player (`com.dwx.larkplayer`)

### 1.1 Screen structure

- Library: top bar (app title, search, sort, settings), a horizontally scrolling chip row
  (`Videos / Songs / Playlists / Folders / Artists / Albums`), then a flat `Songs` list of
  80 dp rows (artwork 40 dp + two lines of text + `LYRICS` chip when a `.lrc` exists).
- A **full-width mini player** is pinned above the navigation inset (~70 dp card,
  265 px tall including the inset): artwork thumb, title, one shuff/queue-ish action,
  round play/pause. The *whole strip* is the tap target.
- Now Playing is a full-screen surface, not a tab.

### 1.2 Playing card ⇄ Now Playing motion (measured)

| Direction | Duration | Motion |
| --- | --- | --- |
| Card → Now Playing | **~450 ms** (frames 1.39 s → 1.83 s) | The player rises as a sheet from the bottom edge while the cover + title block scales up from the mini-player's footprint to its full size; the library behind dims and **scales up slightly** (zoom, not slide). No horizontal push, no cross-fade only. |
| Now Playing → card | **~350 ms**, ease-out | Exact reverse: sheet drops, cover shrinks back toward the card, library un-dims and un-zooms, card reappears at the bottom. |

- Closing is reachable three ways: system Back, **drag down** (interactive — dragging
  halfway leaves the player halfway down with the cover already shrinking, so it is
  progress-driven, not a threshold snap), and the same gesture continues to the card.
- Swiping **horizontally on the cover** changes track (previous/next) — no page-flip
  animation, just a cover re-theme.

### 1.3 Theme

Every screen paints a **tint derived from the current cover** (blurred, darkened wash +
bloom), and the whole surface cross-fades to the new palette (~300 ms) when the track
changes. Tracks without artwork still get a distinctive theme colour, so it is not a
strict artwork extraction.

### 1.4 Now Playing layout (top → bottom)

1. Cover card, rounded corners, full width minus ~16 dp side inset.
2. Title, left aligned, **maximum two lines then ellipsis**.
3. Artist line, left; **heart and vertical 3-dot on the same row, flush right**.
4. Seek bar with elapsed / total beneath, buffered segment drawn.
5. Transport: previous, large filled play/pause, next.
6. Bottom row: `EQ` (left), **`Lyrics` centred with an underline** (the active section),
   play-mode icon (right).

### 1.5 The 3-dot menu (beside the heart)

- Opens a **bottom sheet with a translucent, frosted surface** — the player's controls and
  colour stay visible through it.
- Header row: small cover, `Title - Artist`, and a **pencil (edit tags)** on the right.
- Items, grouped by hairline dividers:
  - `Add to playlist`, `Share`
  - `Music visualizer`, `Speed`, `Make as a ringtone`, `Sleep timer`
  - `Hide`, `Delete` (destructive styling)
- Appearance: slides up + scrim fade, **~300 ms**, ease-in-out.
- Dismissal: tap the scrim, or drag/Back; exits by sliding down while fading,
  **~320 ms** with an ease-out profile, the player visible through it the whole way.
- There is **no Queue entry** in this menu.

### 1.6 Queue

Reached from a dedicated icon in the Now Playing bottom row; opens as a **full-height
sheet over the player** in **~380 ms**: the sheet rises while the big cover **morphs into
the pinned mini header** at the top.

Structure:

- **Pinned header** = collapsed playing card: cover, `Title - Artist`, play/pause, a thin
  progress line under the text, and a centred down-chevron below it.
- `Queue` title with two right-aligned actions (scan/sort and filter) — this row also
  stays pinned while the list scrolls underneath.
- Rows: 96 px cover (real art, or a note-icon placeholder tile), bold title, grey subtitle,
  and a `≡` drag handle on every row for long-press reordering.
- **Current track marker:** a small white **animated equaliser-bars overlay on the bottom
  left of its cover**, plus a bolder title. There is no full-row tint, no accent border,
  no play icon column — the row keeps its position in the list.
- **Bottom floating dock of play-mode pills** (repeat-one, repeat-all, shuffle); the active
  mode is the filled/highlighted pill. *(This is the pattern PORTA deliberately excludes.)*

Behaviour when picking another song:

- The pinned header swaps to the tapped track **immediately** and resets the progress
  line to 0; playback starts.
- The **list does not reorder, does not scroll and does not jump** — the bars marker simply
  moves to the tapped row, which updates in place.
- The whole screen **cross-fades to the new track's theme** (~330 ms).
- In one case (a track from another source) the queue was rebuilt with the selection at the
  top and the earlier entries gone — *(inferred)* the queue follows the selected track's
  source context rather than always keeping library order.

Close/reopen:

- Closing (Back or drag down) returns to the full player.
- **Reopening always starts at the top of the list** — scroll position is not preserved.
- The current marker, play/pause state and theme are preserved.

---

## 2. Obsidian Music (`com.varun.obsidian`) — lyrics

### 2.1 How the lyrics screen is presented

- A **transparent overlay over the previous page** (the underlying screen's view nodes are
  still in the accessibility tree), with the cover blown up, blurred and colour-graded as
  the wallpaper, plus a top/bottom dark gradient for legibility.
- Top-left: two frosted circle buttons — **`X` (Close Lyrics)** and **`文A`
  (Translate Lyrics)**.
- Top-right: a small rounded cover thumbnail of the current track.
- Bottom centre: a floating **`Lyrics Provider ⌃`** pill.
- **No transport controls at all** on this screen: no play/pause, no seek, no next.
  Playback can only be steered after closing lyrics.

### 2.2 Typography and colour

- All lines are the **same heavy weight**; hierarchy is carried by **opacity, not size**.
  Active line is full white; lines fade with distance from it (≈55 % for the neighbours,
  stepping down to ~20 % several lines away) in both directions.
- Left aligned, ~24 dp leading inset, ~57 dp per single-line block, ~26 sp heavy;
  long lines wrap to 2–3 lines and the block grows accordingly.
- Near the top and bottom edges the text fades out (with an apparent blur) instead of
  being hard-clipped by the viewport.
- Text is **toned to the artwork palette** in the inactive state (warm grey over a warm
  gradient, cool grey over a cool one) rather than a fixed neutral.

### 2.3 Timing and scrolling

- The list **auto-scrolls smoothly in small steps**, keeping the active line anchored in
  the upper third of the screen (~20–30 % from the top) so the next lines are what the eye
  reads.
- Consecutive screenshots 2.5 s apart show the highlight stepping line by line as playback
  advances.
- **Manual scrolling does not disable auto-follow**: after a manual swipe the view resumes
  following playback within a few seconds.
- At the end of the file the list stops at the last line without trying to re-centre it.

### 2.4 Line interactions

- **Tapping any line seeks the track to that line** — measured 75 s → 106 s on one tap, with
  the view re-centring on the tapped line.
- Instrumental sections are rendered as an inline **`•••`** marker (accessibility label
  `Instrumental Break`), used for intros and gaps between verses.

### 2.5 Provider sheet

- The `Lyrics Provider` pill expands into a floating **frosted card** (radius ~24 dp,
  inset from the edges) with `Lyrics Provider` + `Choose lyrics source` and a collapse
  chevron.
- One row per provider: name + a small blue **`SYNC`** badge (time-coded lyrics), a status
  line (`Not found • Tap to retry`) and a right-hand status glyph (`✕` for not found).
- Providers listed on this build: `lrc.red`, `BiniLyrics`, `BetterLyrics`,
  `BetterLyrics Portato`, `PaxSenix`.

### 2.6 Loading and failure

- Loading state: centred **`Loading lyrics…`** with `Searching across providers…` beneath.
- When no provider answers, the screen **stays on that loading state indefinitely** — no
  timeout, no error message, no offline notice. That is a defect to avoid, and it also
  confirms lyrics here are **network-fetched**, unlike PORTA's offline `.lrc` model.

### 2.7 Obsidian's surrounding design language (context)

- Pure black library with big section headers (`Playlists`, `Local`, `Import`) and small
  grey counts; 20 dp-radius artwork tiles; a `Library | Downloads` segmented pill;
  `Import local folder` / `Spotify import` / `YouTube import` cards.
- Five-item bottom nav where the right-most item is a **floating circular cover button**
  that opens the player.
- Player: edge-to-edge artwork, `Title` / `Artist` overlaid bottom-left above a dark
  gradient with the 3-dot beside them, seek bar with a centred **format badge**
  (`Standard`), time on the left and **countdown** (`-03:03`) on the right, then
  previous / filled play-pause / next, then four actions: lyrics, add, queue, equalizer.

---

## 2.8 Live observation (this session) — confirmed details

- **Tap-to-seek + re-centre:** tapping any lyric line seeks playback to that line and
  re-centres the view on the tapped line (measured jump, e.g. 75 s → 106 s in the
  earlier study; re-centre confirmed again this session).
- **Auto-follow resumes after manual scroll:** a manual swipe does not disable
  auto-follow; within ~5 s the view follows playback again and re-anchors the active
  line to the upper area.
- **Close paths:** the `X` (Close Lyrics) button top-left and system Back both close
  the overlay and return to the previous page (playlist or Now Playing), confirming
  the lyrics screen is a transparent overlay over the previous page, not a new route.
- **Translate button (文A):** shows a loading spinner in the button while it works;
  for this track no translated text appeared (consistent with network-fetched lyrics;
  offline PORTA should not depend on this).
- **Quality badge:** Obsidian shows a centred badge under the progress bar
  (`High Quality` / `Standard`), i.e. the format/quality label sits on the seek row.
- **Instrumental markers (`•••`):** not present in this track; their use for intros/
  gaps was already captured in §2.4.

## 3. What this suggests for PORTA (for the morning)

Candidate, each to be argued and scoped separately:

1. **Now Playing open/close motion.** PORTA already drags 1:1 and springs into place;
   the reference adds the *zoom of the page behind* and a hard link between the card's
   footprint and the cover's start size. Cheap version: scale the library 1.0 → 1.04 and
   fade the scrim as the sheet rises.
2. **Queue current-track marker** — small equaliser bars on the cover instead of a
   tinted row; keeps the row in place, which our queue already does.
3. **Selection behaviour** — header updates + theme cross-fade + list stays put. We
   already avoid reordering; the ~330 ms theme cross-fade is the missing piece.
4. **Queue scroll reset on reopen** — matches PORTA today; no change needed, now
   confirmed as a defensible choice.
5. **3-dot menu** — frosted bottom sheet with a track header and grouped rows is a better
   fit than our `PopupMenuButton`; the pencil (edit tags) belongs there.
6. **Lyrics** — distance-based opacity ramp, active line anchored in the upper third,
   inline `•••` for instrumental breaks, tap-to-seek on a line, and a "no lyrics" state
   that must **fail loudly** rather than spin forever.
   Do **not** copy: provider-fetched lyrics (breaks offline-first), a lyrics screen with
   no transport controls, or the indefinite loading state.
7. **Explicitly excluded** (owner's earlier instruction): the queue's bottom play-mode
   dock.

Unverified / open: whether Lark's queue keeps scroll on rotation; whether Obsidian's
lyrics resume auto-follow immediately or after a delay; exact easing curves (only
durations and the shape of the frame-difference profile were measured).
