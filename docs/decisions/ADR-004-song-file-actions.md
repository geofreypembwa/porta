# ADR-004 · Changing song files: bin, rename, share, open with

Status: accepted. Implemented for Audio; the same rules would apply to other workspaces.

PORTA's rule is to preserve originals. The listener asked for deleting songs (to a bin or for good), renaming them, sharing them and opening them in another app. Two of those change files, so this record states how far the rule bends and what keeps it safe.

## Decisions

- **Only on request, only by path.** A file is changed only when the listener picks Rename or Delete and confirms. Songs PORTA reaches only through a content URI (a file from the system picker) are never renamed or deleted; their menus omit those rows. Share and Open with work for both kinds.
- **Delete goes to a bin first.** "Delete…" offers Move to bin (the default button) or Delete for good. Moving is a rename into a hidden `.porta-bin` folder at the top of the same storage volume (shared storage, memory card), or beside the song elsewhere. It is atomic, instant and keeps the bytes. The bin folder holds a `.nomedia` file and the stored files start with a dot, so music scans and other apps skip them, and the library also ignores anything inside `.porta-bin` when "Include hidden files" is on.
- **Delete for good asks twice** and cannot be undone. Moving to the bin shows an Undo.
- **The bin empties itself** after 30 days (`AudioStore.binKeepDays`) when the Audio screen opens or the Bin screen opens. Restore puts the song back in its folder; a taken name becomes `name (restored)`, never an overwrite.
- **PORTA keeps what it knows while a song is binned** (playlists, play counts, saved position, edits, lyric timing) so Restore is complete, and forgets it when the song is removed for good. A rename moves all of it to the new name. Favorites and Recent drop a binned song (they would otherwise show a missing file).
- **Edit track details is unchanged:** it stores titles and artists in PORTA and never rewrites the file's tags. Writing tags into MP3, MP4 and FLAC files is a separate, riskier feature and is not built. Rename changes the file name only; the message says so when a title tag exists.
- **The file index is told.** After a rename, bin or delete, the Android index forgets the old path immediately (`deviceIndexForget`) and, for a rename or a restore, a refresh finds the new one. Without this the old name stayed in lists until the next manual scan. A leftover entry for a file that is already gone is removed instead of reported as a failure.
- **Share and Open with** use the existing `FileProvider` (`<id>.shares`). Open with excludes PORTA from its own chooser. PORTA does not read the people or apps in the system chooser.

## What was not done

- No tag writing, no per-song rename of title, no trash on content-URI files, no cross-volume bin (a bin per volume avoids slow copies).
- A rename shows the new name at once in the open lists, but the library re-reads the index a moment later, so the song can flicker out of a list for a few seconds on a very large library.
