package com.brisk.porta

import android.net.Uri
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.IOException
import java.io.InputStream

internal class DocumentReader(
    private val cacheDir: File,
    private val openInputStream: (Uri) -> InputStream?,
) {
    fun readPrefix(uri: Uri, limit: Int): ByteArray {
        val bytes = ByteArray(limit)
        openInputStream(uri)?.use { input ->
            var offset = 0
            while (offset < limit) {
                val count = input.read(bytes, offset, limit - offset)
                if (count <= 0) break
                offset += count
            }
            return bytes.copyOf(offset)
        }
        throw IOException("No document stream.")
    }

    fun stage(uri: Uri, limit: Int, prefix: String): File {
        val temporary = File.createTempFile(prefix, ".tmp", cacheDir)
        var complete = false
        try {
            val input = openInputStream(uri) ?: throw IOException("No document stream.")
            input.use {
                temporary.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0
                    while (true) {
                        val count = input.read(buffer, 0, minOf(buffer.size, limit - total + 1))
                        if (count <= 0) break
                        total += count
                        if (total > limit) throw DocumentTooLarge()
                        output.write(buffer, 0, count)
                    }
                }
            }
            complete = true
            return temporary
        } finally {
            if (!complete) temporary.delete()
        }
    }

    companion object {
        private var pruned = false
        private val ownedStage = Regex("""porta-(image|pdf)--?\d+\.tmp""")

        // No new stage can start in this process until the first cleanup finishes.
        @Synchronized
        fun pruneInterruptedReads(cacheDir: File) {
            if (pruned) return
            pruned = true
            cacheDir.listFiles { file -> ownedStage.matches(file.name) }?.forEach { file ->
                try {
                    if (OsConstants.S_ISREG(Os.lstat(file.absolutePath).st_mode)) file.delete()
                } catch (_: Exception) {
                    // The operating system may already have reclaimed the entry.
                }
            }
        }
    }
}

internal class DocumentTooLarge : IOException()
