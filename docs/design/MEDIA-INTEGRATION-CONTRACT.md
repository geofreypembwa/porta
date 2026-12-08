# Media integration contract (Audio and Video)

Audio and Video are separate features with their own controllers, queues, histories and screens. They share a small set of media infrastructure under `lib/features/media/`. This document records what is shared, who owns what, and how one affects the other. Change it before changing any shared file.

## Shared components

| Component | File | Owner | Used by |
| --- | --- | --- | --- |
| Playback engine wrapper | `media/playback_session.dart` | Shared | Audio (`AudioController`, `MusicVideoSession`), Video (`EngineVideoSession`) |
| Inline video surface contract | `media/video_surface.dart` (`VideoSurfaceSource`) | Shared | Audio Now Playing (`MusicVideoSession`), any future video-backed player |
| Queue logic | `media/play_queue.dart` (`PlayQueue<T>`) | Shared | `PlayQueue<AudioTrack>`, `PlayQueue<VideoItem>` |
| Playback arbitration | `media/media_coordinator.dart` | Shared | Both controllers |
| Folder trees | `media/folder_tree.dart` | Shared | Video Explore (Audio keeps its earlier copy in `audio/domain/audio_groups.dart`) |
| Atomic JSON storage | `audio/data/json_file.dart` | Audio, reused | Video store |
| Tag and duration reader | `audio/domain/tag_reader.dart` | Audio, reused | Video reads MP4/MOV duration on desktop |
| Offline video thumbnails | `video/data/video_platform.dart` | Video, reused | Audio falls back to a cached thumbnail for music videos without embedded artwork |
| M3U parsing | `audio/domain/m3u.dart` | Audio, reused | Video playlist import |
| Device index | `device_library/` + `DeviceIndex.kt` | PORTA | Both libraries page it by kind; neither scans on its own |
| Favorites and collections | `library/local_library.dart` | PORTA | Both, filtered by file category |
| Android media session | `audio/playback/android_media_session.dart` | Audio | Audio only (see below) |

## Arbitration rules

`MediaCoordinator` decides which session may be audible. Each controller registers `isPlaying`, `pause` and `resume`, and calls `claim` before it makes sound.

1. **Audio to Video.** Starting a video with sound pauses Audio and records that Video paused it. The Audio queue, position and history are untouched.
2. **Video ends or closes.** Audio resumes only when the viewer turned on *Resume music after a video* (off by default) and Audio was paused by that video. PORTA never starts loud playback unexpectedly.
3. **Video to Audio.** Starting Audio pauses Video. Video saves its position, so Continue watching is correct.
4. **Resuming by hand** clears the "paused by" record, so a later video close never resumes something the viewer already controlled.
5. **Muted video.** Muting a video does not release its claim. Music stays paused while a video is the active session. Letting music continue under a muted video is not implemented.
6. **Images, PDFs and documents** never claim and never pause anything.
7. **Sleep timers** belong to one controller. A Video sleep timer never pauses Audio, and the reverse.

### Music videos opened from Audio

A standalone video file listed in Audio is Audio-owned. It plays through `AudioController` and `MusicVideoSession`, appears in the Audio queue, and uses Audio's history and media session. `MusicVideoSession` is a `PlaybackSession(video: true)` that also implements `VideoSurfaceSource`, so Now Playing can draw the inline 16:9 surface without involving Video's controller.

Opening the same file from Video remains Video-owned: it uses Video's controller, queue, history and full-screen player. Neither path copies the other's queue. Crossfade is skipped when either side of a transition is a video.

## Android media controls

The notification, lock screen, headset and Bluetooth controls are published by `PortaMediaSession` ([android_media_session.dart](../../lib/features/media/android_media_session.dart)) and follow whichever controller holds the active claim in `MediaCoordinator` (`Audio` or `Video`):

- When Video takes focus, the notification updates to the active video (title, `'PORTA Video'` label, cached thumbnail artwork when available, duration and transport actions: play, pause, next, previous, seek, stop).
- Stopping Video or letting Audio reclaim focus returns controls cleanly to the Audio queue if still active.
- For a music video opened from Audio, the session belongs to Audio and falls back from embedded artwork to the Video thumbnail cache through `AudioServices.artworkFor`, staying completely offline.

## Background behavior

- Audio continues in the background through the foreground service. A music video opened from Audio follows the same rule: its audio keeps playing while PORTA is in the background.
- Video pauses about 0.6 s after PORTA leaves the screen unless **Continue video audio in background** (`backgroundPlay`) or Android picture-in-picture is active. Closing picture-in-picture while in the background pauses when `backgroundPlay` is off.

## Data compatibility

- Audio data files (`porta-audio-v1.json`, `porta-audio-catalog-v1.json`) keep their version. `musicVideos` is a new optional Audio setting; missing data means `true`, so existing libraries include music videos after upgrading.
- Video uses its own files (`porta-video-v1.json`, `porta-video-catalog-v1.json`).
- `PlayQueue` became generic and moved from `audio/domain/` to `media/`. It is not persisted, so no data migration is needed.
