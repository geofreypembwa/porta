package com.brisk.porta

import android.app.WallpaperManager
import android.content.Context
import android.content.res.AssetFileDescriptor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

/**
 * Small versions of pictures and the date a camera wrote into them.
 *
 * Files are opened read-only through [SharedStorage.openReadOnly], or through
 * `contentResolver` for SAF, so the checks used for browsing apply. Nothing is
 * written outside the app's cache directory and pictures are never modified.
 */
internal class ImageSupport(
    private val context: Context,
    messenger: BinaryMessenger,
    private val storage: SharedStorage,
) {
    private val channel = MethodChannel(messenger, "porta/images")
    // As many as the phone can decode side by side; a screen of new pictures waits on this.
    private val pictures = Executors.newFixedThreadPool(Runtime.getRuntime().availableProcessors().coerceIn(3, 6))
    private val dates = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val thumbnails = ThumbnailCache(File(context.cacheDir, "porta-image-thumbnails"))

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "thumbnail" -> background(pictures, result) {
                thumbnail(call.argument<String>("uri"), call.argument<Int>("size") ?: 320)
            }
            "datesTaken" -> background(dates, result) {
                call.argument<List<String>>("uris").orEmpty().take(MAX_DATES).map(::dateTaken)
            }
            "clearThumbnails" -> background(pictures, result) {
                thumbnails.clear()
                null
            }
            "setWallpaper" -> background(dates, result) {
                setWallpaper(
                    call.argument<String>("uri").orEmpty(),
                    call.argument<Boolean>("home") == true,
                    call.argument<Boolean>("lock") == true,
                )
            }
            "encodeJpeg" -> background(dates, result) {
                encodeJpeg(
                    call.argument<ByteArray>("pixels") ?: throw IOException(),
                    call.argument<Int>("width") ?: 0,
                    call.argument<Int>("height") ?: 0,
                    call.argument<String>("uri").orEmpty(),
                )
            }
            else -> result.notImplemented()
        }
    }

    private fun background(executor: ExecutorService, result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            val value = try {
                Result.success(block())
            } catch (error: Exception) {
                Result.failure(error)
            } catch (error: OutOfMemoryError) {
                Result.failure(error)
            }
            main.post {
                value.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("image_unavailable", "The picture could not be read.", null) },
                )
            }
        }
    }

    private fun open(uri: Uri): ParcelFileDescriptor = when (uri.scheme) {
        "file" -> storage.openReadOnly(uri)
        "content" -> context.contentResolver.openFileDescriptor(uri, "r") ?: throw SecurityException()
        else -> throw SecurityException()
    }

    private fun thumbnail(raw: String?, requested: Int): String? {
        val uri = Uri.parse(raw ?: throw SecurityException())
        val size = requested.coerceIn(64, 640)
        val identity = when (uri.scheme) {
            "file" -> {
                val source = File(uri.path ?: throw SecurityException())
                "${source.path}|${source.length()}|${source.lastModified()}|$size"
            }
            "content" -> "content|$uri|${contentSize(uri) ?: -1L}|$size"
            else -> throw SecurityException()
        }
        return thumbnails.path(identity) {
            open(uri).use { file ->
                if (file.statSize > MAX_BYTES) throw IOException()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) decode(file, size) else decodeSampled(file, size)
            }
        }
    }

    /** The scale that makes the short edge [size], without a very long picture staying huge. */
    private fun scaleFor(width: Int, height: Int, size: Int): Double {
        val pixels = width.toLong() * height
        if (width <= 0 || height <= 0 || width > MAX_EDGE || height > MAX_EDGE || pixels > MAX_PIXELS) {
            throw IOException()
        }
        val byShortEdge = size.toDouble() / min(width, height)
        val byLongEdge = size * 4.0 / max(width, height)
        return min(1.0, min(byShortEdge, byLongEdge))
    }

    /** Reads every format Android can, HEIC included, already the right way up. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun decode(file: ParcelFileDescriptor, size: Int): Bitmap {
        val source = ImageDecoder.createSource {
            AssetFileDescriptor(file.dup(), 0, AssetFileDescriptor.UNKNOWN_LENGTH)
        }
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            val scale = scaleFor(info.size.width, info.size.height, size)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetSize(
                (info.size.width * scale).toInt().coerceAtLeast(1),
                (info.size.height * scale).toInt().coerceAtLeast(1),
            )
        }
    }

    private fun decodeSampled(file: ParcelFileDescriptor, size: Int): Bitmap? {
        val descriptor = file.fileDescriptor
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFileDescriptor(descriptor, null, options)
        val scale = scaleFor(options.outWidth, options.outHeight, size)
        var sample = 1
        while (sample * 2 * scale <= 1.0) sample *= 2
        Os.lseek(descriptor, 0, OsConstants.SEEK_SET)
        val turn = try {
            matrixFor(ExifInterface(descriptor).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1))
        } catch (_: IOException) {
            Matrix()
        }
        Os.lseek(descriptor, 0, OsConstants.SEEK_SET)
        val read = BitmapFactory.decodeFileDescriptor(
            descriptor,
            null,
            BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: return null
        val shrink = (scale * options.outWidth / read.width).toFloat().coerceAtMost(1f)
        turn.preScale(shrink, shrink)
        val turned = Bitmap.createBitmap(read, 0, 0, read.width, read.height, turn, true)
        if (turned != read) read.recycle()
        return turned
    }

    private fun matrixFor(orientation: Int) = Matrix().apply {
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                setRotate(90f)
                postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                setRotate(-90f)
                postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(-90f)
        }
    }

    /** The camera's own date text, such as `2026:05:01 14:30:00`, or an empty string. */
    private fun dateTaken(raw: String): String = try {
        open(Uri.parse(raw)).use { file ->
            val exif = ExifInterface(file.fileDescriptor)
            exif.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
                ?: exif.getAttribute(ExifInterface.TAG_DATETIME)
                ?: ""
        }
    } catch (_: Exception) {
        ""
    }

    /**
     * An edited picture as JPEG bytes. The camera's date, make and model come
     * along; the place does not. The turn is already in the pixels.
     */
    private fun encodeJpeg(pixels: ByteArray, width: Int, height: Int, source: String): ByteArray {
        if (width !in 1..MAX_EDITED_EDGE || height !in 1..MAX_EDITED_EDGE ||
            pixels.size.toLong() != width.toLong() * height * 4
        ) throw IOException()
        val target = File.createTempFile("edited", ".jpg", context.cacheDir)
        try {
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(pixels))
                target.outputStream().use {
                    if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it)) throw IOException()
                }
            } finally {
                bitmap.recycle()
            }
            try {
                open(Uri.parse(source)).use { file ->
                    val from = ExifInterface(file.fileDescriptor)
                    val to = ExifInterface(target.path)
                    for (tag in KEPT_TAGS) from.getAttribute(tag)?.let { to.setAttribute(tag, it) }
                    // Or a new file is given 0, which is not a turn at all.
                    to.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
                    to.saveAttributes()
                }
            } catch (_: Exception) {
                // A picture without camera facts is still a good picture.
            }
            return target.readBytes()
        } finally {
            target.delete()
        }
    }

    /** Sets the picture, turned upright and no larger than the screen needs. */
    private fun setWallpaper(source: String, home: Boolean, lock: Boolean): Boolean {
        if (!home && !lock) return false
        val screen = context.resources.displayMetrics
        // The system crops a wallpaper to the screen, and may let it scroll.
        val size = max(screen.widthPixels, screen.heightPixels)
        val bitmap = open(Uri.parse(source)).use { file ->
            if (file.statSize > MAX_BYTES) throw IOException()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) decode(file, size) else decodeSampled(file, size)
        } ?: return false
        try {
            val which = (if (home) WallpaperManager.FLAG_SYSTEM else 0) or
                (if (lock) WallpaperManager.FLAG_LOCK else 0)
            return WallpaperManager.getInstance(context).setBitmap(bitmap, null, true, which) != 0
        } finally {
            bitmap.recycle()
        }
    }

    private fun contentSize(uri: Uri): Long? = try {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else null
        }
    } catch (_: Exception) {
        null
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pictures.shutdown()
        dates.shutdown()
    }

    /** The same limits as the viewer's (`viewer_image.dart`). */
    private companion object {
        const val MAX_BYTES = 64L * 1024 * 1024
        const val MAX_PIXELS = 120L * 1000 * 1000
        const val MAX_EDGE = 32768
        const val MAX_DATES = 200
        const val MAX_EDITED_EDGE = 4096
        val KEPT_TAGS = listOf(
            ExifInterface.TAG_DATETIME,
            ExifInterface.TAG_DATETIME_ORIGINAL,
            ExifInterface.TAG_MAKE,
            ExifInterface.TAG_MODEL,
        )
    }
}
