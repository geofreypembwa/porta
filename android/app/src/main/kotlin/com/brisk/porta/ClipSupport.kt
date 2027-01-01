package com.brisk.porta

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Plays the sounds PORTA's own engine cannot: AMR voice notes and MIDI, with
 * Android's player. One at a time, from a file already on this device.
 */
class ClipSupport(context: Context, messenger: BinaryMessenger) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val channel = MethodChannel(messenger, "porta/clip")
    private var player: MediaPlayer? = null

    // Another app taking the sound pauses this one.
    private val focus = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0) pause()
    }

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "open" -> open(call.argument<String>("path"), result)
                "play" -> {
                    @Suppress("DEPRECATION")
                    val granted = audio.requestAudioFocus(
                        focus,
                        AudioManager.STREAM_MUSIC,
                        AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
                    )
                    // Not over a call: the screen shows it as paused again.
                    if (granted == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) player?.start()
                    result.success(null)
                }
                "pause" -> {
                    pause()
                    result.success(null)
                }
                "seek" -> {
                    player?.seekTo(call.argument<Int>("position") ?: 0)
                    result.success(null)
                }
                "state" -> result.success(
                    mapOf(
                        "position" to (player?.currentPosition ?: 0),
                        "playing" to (player?.isPlaying ?: false),
                    ),
                )
                "close" -> {
                    release()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: IllegalStateException) {
            result.error("clip_failed", "This sound could not be played.", null)
        }
    }

    private fun open(path: String?, result: MethodChannel.Result) {
        release()
        if (path == null) {
            result.error("clip_failed", "This sound could not be played.", null)
            return
        }
        val next = MediaPlayer()
        var answered = false
        fun fail() {
            if (answered) return
            answered = true
            result.error("clip_failed", "This sound could not be played.", null)
        }
        try {
            next.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            next.setDataSource(path)
            next.setOnPreparedListener {
                if (!answered) {
                    answered = true
                    result.success(it.duration.coerceAtLeast(0))
                }
            }
            next.setOnErrorListener { _, _, _ ->
                fail()
                true
            }
            player = next
            next.prepareAsync()
        } catch (error: Exception) {
            // Refused by the system: not a sound it knows, or unreadable.
            next.release()
            player = null
            fail()
        }
    }

    private fun pause() {
        try {
            player?.takeIf { it.isPlaying }?.pause()
        } catch (error: IllegalStateException) {
            // Nothing is playing to pause.
        }
    }

    private fun release() {
        player?.release()
        player = null
        @Suppress("DEPRECATION")
        audio.abandonAudioFocus(focus)
    }

    fun dispose() {
        release()
        channel.setMethodCallHandler(null)
    }
}
