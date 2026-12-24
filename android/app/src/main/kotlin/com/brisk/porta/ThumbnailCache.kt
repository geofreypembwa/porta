package com.brisk.porta

import android.graphics.Bitmap
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicInteger

/**
 * Small pictures kept in the app's cache directory, shared by images and videos.
 * An entry is named by a digest of what it was made from, so a changed file gets
 * a new one, and the least recently used entries go first when it is full.
 */
internal class ThumbnailCache(
    private val directory: File,
    private val limit: Long = 150L * 1024 * 1024,
) {
    private val written = AtomicInteger()

    /** The path of the picture for [identity], made with [produce] when it is not kept yet. */
    fun path(identity: String, produce: () -> Bitmap?): String? {
        val key = digest(identity)
        val target = File(directory, "$key.jpg")
        if (target.isFile && target.length() > 0) {
            target.setLastModified(System.currentTimeMillis())
            return target.path
        }
        val bitmap = produce() ?: return null
        directory.mkdirs()
        // Several threads may work at once; each writes its own temporary file.
        val temporary = File(directory, "$key.${Thread.currentThread().id}.tmp")
        try {
            temporary.outputStream().use { bitmap.compress(formatFor(bitmap), QUALITY, it) }
            if (!temporary.renameTo(target)) return null
        } finally {
            bitmap.recycle()
            temporary.delete()
        }
        // Listing the folder costs more than writing one entry, so not every time.
        if (written.getAndIncrement() % TRIM_EVERY == 0) trim()
        return target.path
    }

    fun clear() {
        directory.listFiles()?.forEach { it.delete() }
    }

    /** JPEG has no transparency and would turn a clear background black. */
    @Suppress("DEPRECATION")
    private fun formatFor(bitmap: Bitmap) =
        if (bitmap.hasAlpha()) Bitmap.CompressFormat.WEBP else Bitmap.CompressFormat.JPEG

    @Synchronized
    private fun trim() {
        val files = directory.listFiles()?.filter { it.isFile } ?: return
        var size = files.sumOf { it.length() }
        if (size <= limit) return
        for (file in files.sortedBy { it.lastModified() }) {
            if (size <= limit) break
            size -= file.length()
            file.delete()
        }
    }

    private fun digest(value: String): String =
        MessageDigest.getInstance("SHA-256").digest(value.toByteArray()).joinToString("") { "%02x".format(it) }

    private companion object {
        const val QUALITY = 82
        const val TRIM_EVERY = 16
    }
}
