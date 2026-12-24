package com.brisk.porta

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import java.io.ByteArrayOutputStream
import java.io.IOException

/**
 * Draws each page of a PDF as a JPEG at a chosen resolution, so PORTA can build
 * a smaller copy made of pictures. The PDF is only read. A password-protected
 * PDF cannot be opened by Android's renderer and is refused with a reason.
 */
internal class PdfRasterizer(private val resolver: ContentResolver) {
    /** One map per page: `jpeg` (bytes), `width` and `height` (the page size in points). */
    fun render(uri: Uri, dpi: Int, quality: Int, maxPages: Int): List<Map<String, Any>> {
        val descriptor = try {
            resolver.openFileDescriptor(uri, "r")
        } catch (error: SecurityException) {
            null
        } ?: throw ComposeFailure("PORTA can’t read this PDF.")
        descriptor.use {
            val renderer = try {
                PdfRenderer(it)
            } catch (error: SecurityException) {
                throw ComposeFailure("A protected PDF cannot be changed. PORTA does not remove passwords.")
            } catch (error: IOException) {
                throw ComposeFailure("This PDF could not be read.")
            }
            try {
                if (renderer.pageCount > maxPages) {
                    throw ComposeFailure("This PDF has more than $maxPages pages. Split it first.")
                }
                val scale = dpi.coerceIn(36, 300) / 72f
                val pages = ArrayList<Map<String, Any>>(renderer.pageCount)
                for (index in 0 until renderer.pageCount) {
                    val page = renderer.openPage(index)
                    try {
                        var factor = scale
                        val longest = maxOf(page.width, page.height) * factor
                        if (longest > MAX_SIDE) factor *= MAX_SIDE / longest
                        val bitmap = Bitmap.createBitmap(
                            maxOf(1, (page.width * factor).toInt()),
                            maxOf(1, (page.height * factor).toInt()),
                            Bitmap.Config.ARGB_8888,
                        )
                        try {
                            bitmap.eraseColor(Color.WHITE)
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            val out = ByteArrayOutputStream()
                            bitmap.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(10, 95), out)
                            pages.add(
                                mapOf(
                                    "jpeg" to out.toByteArray(),
                                    "width" to page.width.toDouble(),
                                    "height" to page.height.toDouble(),
                                ),
                            )
                        } finally {
                            bitmap.recycle()
                        }
                    } finally {
                        page.close()
                    }
                }
                return pages
            } finally {
                renderer.close()
            }
        }
    }

    private companion object {
        const val MAX_SIDE = 3000f
    }
}
