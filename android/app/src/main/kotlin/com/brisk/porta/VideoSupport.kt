package com.brisk.porta

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * Video helpers for PORTA's player: technical details and thumbnails read with
 * Android's MediaMetadataRetriever, picture-in-picture, and window brightness.
 *
 * `file://` URIs are opened through [SharedStorage.openReadOnly], so the same
 * volume, symlink and permission checks as browsing apply; SAF `content://`
 * URIs open read-only through `contentResolver`. Nothing is written outside
 * the app's cache directory and original videos are never modified.
 */
internal class VideoSupport(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val storage: SharedStorage,
) {
    private val channel = MethodChannel(messenger, "porta/video")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val thumbnails = ThumbnailCache(File(activity.cacheDir, "porta-video-thumbnails"))

    // One retriever stays open while a seek swipe asks for frames. Only the
    // worker thread touches these.
    private var previewSource: String? = null
    private var previewDescriptor: ParcelFileDescriptor? = null
    private var previewRetriever: MediaMetadataRetriever? = null

    private var autoEnter = false
    private var playing = false
    private var aspect = Rational(16, 9)

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "details" -> background(result) { details(call.argument<String>("uri")) }
            "thumbnail" -> background(result) {
                thumbnail(call.argument<String>("uri"), call.argument<Int>("width") ?: 320)
            }
            "previewFrame" -> background(result) {
                previewFrame(
                    call.argument<String>("uri"),
                    call.argument<Number>("ms")?.toLong() ?: 0L,
                    call.argument<Int>("width") ?: 240,
                )
            }
            "trim" -> background(result) {
                trim(
                    call.argument<String>("uri"),
                    call.argument<Number>("startMs")?.toLong() ?: 0L,
                    call.argument<Number>("endMs")?.toLong() ?: 0L,
                )
            }
            "cutStart" -> background(result) {
                cutStart(call.argument<String>("uri"), call.argument<Number>("startMs")?.toLong() ?: 0L)
            }
            "releasePreview" -> background(result) {
                releasePreview()
                null
            }
            "clearThumbnails" -> background(result) {
                thumbnails.clear()
                null
            }
            "pipSupported" -> result.success(pipSupported())
            // Android's own screen mirroring; PORTA sends nothing itself.
            "castSettings" -> result.success(
                try {
                    activity.startActivity(Intent(Settings.ACTION_CAST_SETTINGS))
                    true
                } catch (_: ActivityNotFoundException) {
                    false
                },
            )
            "enterPip" -> {
                updatePip(call)
                result.success(enterPip())
            }
            "updatePip" -> {
                updatePip(call)
                result.success(null)
            }
            "setBrightness" -> {
                // A value between 0 and 1 for this window only; -1 restores the system level.
                val value = (call.argument<Double>("value") ?: -1.0).toFloat()
                val window = activity.window
                val attributes = window.attributes
                attributes.screenBrightness =
                    if (value < 0f) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE else value.coerceIn(0.01f, 1f)
                window.attributes = attributes
                result.success(null)
            }
            "getBrightness" -> {
                // The window's own level, or the system level while the window follows it.
                val own = activity.window.attributes.screenBrightness
                val level = if (own >= 0f) own.toDouble() else try {
                    Settings.System.getInt(activity.contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0
                } catch (_: Settings.SettingNotFoundException) {
                    -1.0
                }
                result.success(level)
            }
            "saveImage" -> background(result) {
                saveImage(call.argument<ByteArray>("bytes"), call.argument<String>("name"))
            }
            "getVolume" -> {
                val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                result.success(
                    mapOf(
                        "value" to audio.getStreamVolume(AudioManager.STREAM_MUSIC),
                        "max" to audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC),
                    ),
                )
            }
            "setVolume" -> {
                // Media volume in the system's own steps, without the system volume panel.
                val audio = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val value = (call.argument<Int>("value") ?: 0).coerceIn(0, max)
                try {
                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, value, 0)
                } catch (_: SecurityException) {
                    // Do Not Disturb can refuse volume changes.
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Saves a PNG to Pictures/PORTA through MediaStore, which needs no storage
     * permission on Android 10 and later. Returns false where that is not
     * available or the write fails.
     */
    private fun saveImage(bytes: ByteArray?, name: String?): Boolean {
        if (bytes == null || name.isNullOrBlank() || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return false
        }
        val resolver = activity.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/PORTA")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
        return try {
            resolver.openOutputStream(uri)?.use { it.write(bytes) } ?: throw java.io.IOException()
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            true
        } catch (_: Exception) {
            resolver.delete(uri, null, null)
            false
        }
    }

    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            val value = try {
                Result.success(block())
            } catch (error: Exception) {
                Result.failure(error)
            } catch (error: OutOfMemoryError) {
                // A very large frame is a failed picture, not a closed app.
                Result.failure(error)
            }
            main.post {
                value.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("video_unavailable", "The video could not be read.", null) },
                )
            }
        }
    }

    private fun openReadOnlyUri(uri: Uri): ParcelFileDescriptor = when (uri.scheme) {
        "file" -> storage.openReadOnly(uri)
        "content" -> activity.contentResolver.openFileDescriptor(uri, "r") ?: throw SecurityException()
        else -> throw SecurityException()
    }

    private fun <T> withRetriever(raw: String?, block: (MediaMetadataRetriever) -> T): T {
        val uri = Uri.parse(raw ?: throw SecurityException())
        return openReadOnlyUri(uri).use { pfd ->
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(pfd.fileDescriptor)
                block(retriever)
            } finally {
                retriever.release()
            }
        }
    }

    /** Where a cut asked for at [startMs] really begins: the key frame at or before it. */
    private fun cutStart(raw: String?, startMs: Long): Long? {
        val uri = Uri.parse(raw ?: throw SecurityException())
        openReadOnlyUri(uri).use { pfd ->
            val extractor = MediaExtractor()
            try {
                extractor.setDataSource(pfd.fileDescriptor)
                val at = keyFrame(extractor, startMs * 1000)
                return if (at < 0) null else at / 1000
            } finally {
                extractor.release()
            }
        }
    }

    /**
     * The time of the picture's key frame at or before [wantedUs], or
     * [wantedUs] for a file without a picture. Leaves no track selected.
     */
    private fun keyFrame(extractor: MediaExtractor, wantedUs: Long): Long {
        val video = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
        } ?: return wantedUs
        extractor.selectTrack(video)
        extractor.seekTo(wantedUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        val at = extractor.sampleTime
        extractor.unselectTrack(video)
        return at
    }

    /**
     * Copies the samples between [startMs] and [endMs] into a new MP4 in the
     * cache, without re-encoding, and returns its path. The cut begins at the
     * key frame at or before [startMs]. Returns null when Android's muxer
     * cannot hold one of the tracks' formats.
     */
    private fun trim(raw: String?, startMs: Long, endMs: Long): String? {
        val uri = Uri.parse(raw ?: throw SecurityException())
        if (endMs <= startMs) return null
        val folder = File(activity.cacheDir, "porta-video-trim")
        // What an earlier cut left behind is not needed any more.
        folder.listFiles()?.forEach { it.delete() }
        folder.mkdirs()
        val out = File(folder, "cut.mp4")
        var done = false
        openReadOnlyUri(uri).use { pfd ->
            val extractor = MediaExtractor()
            var muxer: MediaMuxer? = null
            try {
                extractor.setDataSource(pfd.fileDescriptor)
                val writer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                muxer = writer
                // Picture and sound begin at the same moment, or the sound
                // of the seconds before the chosen point is missing.
                val from = keyFrame(extractor, startMs * 1000)
                if (from < 0) return null
                val tracks = mutableMapOf<Int, Int>()
                var bufferSize = 1 shl 20
                for (i in 0 until extractor.trackCount) {
                    val format = extractor.getTrackFormat(i)
                    val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                    if (!mime.startsWith("video/") && !mime.startsWith("audio/")) continue
                    tracks[i] = writer.addTrack(format)
                    extractor.selectTrack(i)
                    if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                        bufferSize = maxOf(bufferSize, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
                    }
                }
                if (tracks.isEmpty()) return null
                withRetriever(raw) { retriever ->
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                        ?.toIntOrNull()
                }?.let { writer.setOrientationHint(it) }
                writer.start()
                extractor.seekTo(from, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                val buffer = ByteBuffer.allocate(minOf(bufferSize, 16 shl 20))
                val info = MediaCodec.BufferInfo()
                var written = false
                val finished = mutableSetOf<Int>()
                while (finished.size < tracks.size) {
                    val size = extractor.readSampleData(buffer, 0)
                    if (size < 0) break
                    val track = extractor.sampleTrackIndex
                    val time = extractor.sampleTime
                    if (time > endMs * 1000) {
                        finished.add(track)
                    } else if (time >= from) {
                        written = true
                        val key = extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                        info.set(
                            0,
                            size,
                            time - from,
                            if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0,
                        )
                        writer.writeSampleData(tracks.getValue(track), buffer, info)
                    }
                    extractor.advance()
                }
                writer.stop()
                done = written
            } catch (error: IllegalArgumentException) {
                return null
            } catch (error: IllegalStateException) {
                return null
            } finally {
                runCatching { muxer?.release() }
                extractor.release()
                if (!done) out.delete()
            }
        }
        return if (done) out.path else null
    }

    /** Technical facts reported by the container. Missing keys stay absent. */
    private fun details(raw: String?): Map<String, Any?> = withRetriever(raw) { retriever ->
        fun text(key: Int) = retriever.extractMetadata(key)?.takeIf { it.isNotBlank() }
        fun number(key: Int) = text(key)?.toLongOrNull()
        val values = mutableMapOf<String, Any?>(
            "durationMs" to number(MediaMetadataRetriever.METADATA_KEY_DURATION),
            "width" to number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH),
            "height" to number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT),
            "rotation" to number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION),
            "bitrate" to number(MediaMetadataRetriever.METADATA_KEY_BITRATE),
            "hasAudio" to (text(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"),
            "hasVideo" to (text(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"),
            "mime" to text(MediaMetadataRetriever.METADATA_KEY_MIMETYPE),
            "title" to text(MediaMetadataRetriever.METADATA_KEY_TITLE),
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            values["frameCount"] = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            values["colorStandard"] = number(MediaMetadataRetriever.METADATA_KEY_COLOR_STANDARD)
            values["colorTransfer"] = number(MediaMetadataRetriever.METADATA_KEY_COLOR_TRANSFER)
            values["colorRange"] = number(MediaMetadataRetriever.METADATA_KEY_COLOR_RANGE)
        }
        values.filterValues { it != null }
    }

    /**
     * Returns the path of a cached JPEG frame. The cache key includes the file's
     * size and modification time, so a changed file gets a new thumbnail.
     */
    private fun thumbnail(raw: String?, requestedWidth: Int): String? {
        val uri = Uri.parse(raw ?: throw SecurityException())
        val width = requestedWidth.coerceIn(64, 640)
        val cacheIdentity = when (uri.scheme) {
            "file" -> {
                val source = File(uri.path ?: throw SecurityException())
                "${source.path}|${source.length()}|${source.lastModified()}|$width"
            }
            "content" -> {
                val size = queryContentSize(uri)
                "content|$uri|${size ?: -1L}|$width"
            }
            else -> throw SecurityException()
        }
        return thumbnails.path(cacheIdentity) {
            withRetriever(raw) { retriever -> representativeFrame(retriever, width) }
        }
    }

    private fun queryContentSize(uri: Uri): Long? = try {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val col = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (col >= 0 && !cursor.isNull(col)) cursor.getLong(col).takeIf { it >= 0 } else null
            } else null
        }
    } catch (_: Exception) {
        null
    }

    /** A JPEG of the frame near [ms], for the seek swipe's preview. */
    private fun previewFrame(raw: String?, ms: Long, requestedWidth: Int): ByteArray? {
        val source = raw ?: throw SecurityException()
        if (previewSource != source) {
            releasePreview()
            val descriptor = openReadOnlyUri(Uri.parse(source))
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(descriptor.fileDescriptor)
            } catch (error: Exception) {
                retriever.release()
                descriptor.close()
                throw error
            }
            previewSource = source
            previewDescriptor = descriptor
            previewRetriever = retriever
        }
        val retriever = previewRetriever ?: return null
        val frame = scaledFrame(retriever, ms.coerceAtLeast(0L) * 1000L, requestedWidth.coerceIn(64, 1280))
            ?: return null
        return try {
            ByteArrayOutputStream().use { out ->
                frame.compress(Bitmap.CompressFormat.JPEG, 75, out)
                out.toByteArray()
            }
        } finally {
            frame.recycle()
        }
    }

    private fun releasePreview() {
        previewRetriever?.release()
        previewDescriptor?.close()
        previewRetriever = null
        previewDescriptor = null
        previewSource = null
    }

    /** Avoids a black opening frame by trying later positions. */
    private fun representativeFrame(retriever: MediaMetadataRetriever, width: Int): Bitmap? {
        val durationUs = (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            ?.toLongOrNull() ?: 0L) * 1000L
        val positions = if (durationUs > 0) {
            listOf(durationUs / 10, durationUs / 3, durationUs / 2).map { it.coerceAtMost(durationUs - 1) }
        } else {
            listOf(0L)
        }
        var fallback: Bitmap? = null
        for (position in positions) {
            val frame = scaledFrame(retriever, position, width) ?: continue
            if (!isMostlyDark(frame)) {
                fallback?.recycle()
                return frame
            }
            if (fallback == null) fallback = frame else frame.recycle()
        }
        return fallback
    }

    private fun scaledFrame(retriever: MediaMetadataRetriever, positionUs: Long, width: Int): Bitmap? {
        val option = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            return retriever.getScaledFrameAtTime(positionUs, option, width, width)
        }
        val frame = retriever.getFrameAtTime(positionUs, option) ?: return null
        if (frame.width <= width) return frame
        val height = (frame.height.toLong() * width / frame.width).toInt().coerceAtLeast(1)
        val scaled = Bitmap.createScaledBitmap(frame, width, height, true)
        if (scaled != frame) frame.recycle()
        return scaled
    }

    private fun isMostlyDark(bitmap: Bitmap): Boolean {
        var total = 0L
        var count = 0
        val stepX = (bitmap.width / 16).coerceAtLeast(1)
        val stepY = (bitmap.height / 16).coerceAtLeast(1)
        var y = 0
        while (y < bitmap.height) {
            var x = 0
            while (x < bitmap.width) {
                val pixel = bitmap.getPixel(x, y)
                total += ((pixel shr 16 and 0xff) * 299 + (pixel shr 8 and 0xff) * 587 + (pixel and 0xff) * 114) / 1000
                count++
                x += stepX
            }
            y += stepY
        }
        return count == 0 || total / count < 18
    }

    // Picture-in-picture -------------------------------------------------------

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun updatePip(call: MethodCall) {
        val width = call.argument<Int>("width") ?: 16
        val height = call.argument<Int>("height") ?: 9
        // Android accepts ratios between 1:2.39 and 2.39:1.
        val ratio = (width.toDouble() / height.coerceAtLeast(1)).coerceIn(1 / 2.39, 2.39)
        aspect = Rational((ratio * 1000).toInt(), 1000)
        autoEnter = call.argument<Boolean>("autoEnter") == true
        playing = call.argument<Boolean>("playing") == true
        if (pipSupported() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                activity.setPictureInPictureParams(params())
            } catch (_: IllegalStateException) {
                // The activity does not currently allow picture-in-picture.
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun params(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder().setAspectRatio(aspect)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) builder.setAutoEnterEnabled(autoEnter && playing)
        return builder.build()
    }

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !pipSupported()) return false
        return try {
            activity.enterPictureInPictureMode(params())
        } catch (_: IllegalStateException) {
            false
        }
    }

    /** Before Android 12, automatic entry happens when the user leaves the app. */
    fun userLeaving() {
        if (autoEnter && playing && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) enterPip()
    }

    fun pipChanged(active: Boolean) {
        channel.invokeMethod("pipChanged", active)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.execute { releasePreview() }
        worker.shutdown()
    }
}
