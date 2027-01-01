package com.brisk.porta

import android.app.Activity
import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.print.pdf.PrintedPdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.FileOutputStream
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

/**
 * Hands one file to Android's print service. The file is only read: a PDF is
 * streamed as it is, a picture is drawn onto one page and plain text is laid
 * out on as many pages as it needs. Nothing is written to storage, and the
 * system's own print dialog asks the person which printer, paper and pages.
 */
internal class PrintSupport(
    private val activity: Activity,
    private val resolver: ContentResolver,
    private val resolve: (Uri) -> Uri,
) {
    private val pictures = Pictures(resolver)

    /** Starts a print job for [uri]. False when the file cannot be printed. */
    fun print(uri: Uri, kind: String, name: String): Boolean {
        val manager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
            ?: return false
        val adapter = when (kind) {
            "pdf" -> PdfAdapter(uri, name)
            "image" -> ImageAdapter(uri, name)
            "text" -> TextAdapter(uri, name)
            else -> return false
        }
        manager.print(name, adapter, null)
        return true
    }

    /** The channel calls that build or draw PDFs: `composePdf`, `printPlan` and `renderPdfPages`. */
    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "renderPdfPages" -> {
                val text = call.argument<String>("uri")
                if (text.isNullOrEmpty()) {
                    result.success(false)
                    return
                }
                renderPages(
                    text,
                    call.argument<Int>("dpi") ?: 110,
                    call.argument<Int>("quality") ?: 70,
                    call.argument<Int>("maxPages") ?: 100,
                    result,
                )
            }
            else -> {
                val plan = call.argument<Map<String, Any?>>("plan")
                when {
                    plan == null -> result.success(false)
                    call.method == "composePdf" -> compose(plan, result)
                    else -> printPlan(plan, call.argument<String>("name") ?: "Document", result)
                }
            }
        }
    }

    /** Draws the pages of the PDF at [text] as JPEGs, off the main thread. */
    private fun renderPages(text: String, dpi: Int, quality: Int, maxPages: Int, result: MethodChannel.Result) {
        Thread {
            val outcome: Any = try {
                PdfRasterizer(resolver).render(resolve(Uri.parse(text)), dpi, quality, maxPages)
            } catch (error: ComposeFailure) {
                error
            } catch (error: IOException) {
                ComposeFailure("This PDF could not be read.")
            } catch (error: IllegalArgumentException) {
                ComposeFailure("PORTA can’t read this PDF.")
            } catch (error: SecurityException) {
                ComposeFailure("PORTA can’t read this PDF.")
            } catch (error: OutOfMemoryError) {
                ComposeFailure("This PDF is too large to shrink on this phone.")
            }
            Handler(Looper.getMainLooper()).post {
                if (outcome is ComposeFailure) result.error("compose_failed", outcome.message, null)
                else result.success(outcome)
            }
        }.start()
    }

    /** Lays a plan out as a PDF and returns its bytes on the main thread; a failure carries its reason. */
    fun compose(plan: Map<*, *>, result: MethodChannel.Result) {
        Thread {
            val outcome = try {
                PdfComposer(resolver, resolve).compose(plan)
            } catch (error: ComposeFailure) {
                error
            } catch (error: IOException) {
                ComposeFailure("PORTA couldn’t make the PDF.")
            } catch (error: IllegalArgumentException) {
                ComposeFailure("PORTA can’t read one of the files in this document.")
            } catch (error: SecurityException) {
                ComposeFailure("PORTA can’t read one of the files in this document.")
            } catch (error: OutOfMemoryError) {
                ComposeFailure("This is too large to convert on this phone.")
            }
            Handler(Looper.getMainLooper()).post {
                if (outcome is ByteArray) result.success(outcome)
                else result.error("compose_failed", (outcome as ComposeFailure).message, null)
            }
        }.start()
    }

    /** Lays a plan out as a PDF and hands it to the print dialog. Nothing is saved. */
    fun printPlan(plan: Map<*, *>, name: String, result: MethodChannel.Result) {
        Thread {
            val outcome = try {
                PdfComposer(resolver, resolve).compose(plan)
            } catch (error: ComposeFailure) {
                error
            } catch (error: IOException) {
                ComposeFailure("PORTA couldn’t make the PDF.")
            } catch (error: IllegalArgumentException) {
                ComposeFailure("PORTA can’t read one of the files in this document.")
            } catch (error: SecurityException) {
                ComposeFailure("PORTA can’t read one of the files in this document.")
            } catch (error: OutOfMemoryError) {
                ComposeFailure("This is too large to print on this phone.")
            }
            Handler(Looper.getMainLooper()).post {
                if (outcome is ByteArray) {
                    val manager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
                    if (manager == null) {
                        result.success(false)
                    } else {
                        manager.print(name, BytesAdapter(outcome, name), null)
                        result.success(true)
                    }
                } else {
                    result.error("compose_failed", (outcome as ComposeFailure).message, null)
                }
            }
        }.start()
    }

    private fun wanted(page: Int, ranges: Array<out PageRange>) =
        ranges.any { page >= it.start && page <= it.end }

    private fun cancelled(signal: CancellationSignal) = signal.isCanceled

    /** The pages written, as the runs of neighbouring page numbers Android expects back. */
    private fun runs(pages: List<Int>): Array<PageRange> {
        val ranges = mutableListOf<PageRange>()
        var start = -1
        var end = -1
        for (page in pages) {
            if (start >= 0 && page == end + 1) {
                end = page
            } else {
                if (start >= 0) ranges.add(PageRange(start, end))
                start = page
                end = page
            }
        }
        if (start >= 0) ranges.add(PageRange(start, end))
        return ranges.toTypedArray()
    }

    /** A PDF goes to the printer as it is. */
    private inner class PdfAdapter(private val uri: Uri, private val name: String) :
        PrintDocumentAdapter() {
        private var pages = PrintDocumentInfo.PAGE_COUNT_UNKNOWN

        override fun onLayout(
            old: PrintAttributes?,
            attributes: PrintAttributes,
            signal: CancellationSignal,
            callback: LayoutResultCallback,
            extras: Bundle?,
        ) {
            if (cancelled(signal)) {
                callback.onLayoutCancelled()
                return
            }
            if (pages == PrintDocumentInfo.PAGE_COUNT_UNKNOWN) pages = countPages()
            callback.onLayoutFinished(
                PrintDocumentInfo.Builder(name)
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                    .setPageCount(pages)
                    .build(),
                old == null,
            )
        }

        /** The page count, or unknown when Android cannot open the PDF (for example a protected one). */
        private fun countPages(): Int = try {
            resolver.openFileDescriptor(uri, "r")?.use { descriptor ->
                PdfRenderer(descriptor).use { it.pageCount }
            } ?: PrintDocumentInfo.PAGE_COUNT_UNKNOWN
        } catch (error: IOException) {
            PrintDocumentInfo.PAGE_COUNT_UNKNOWN
        } catch (error: SecurityException) {
            PrintDocumentInfo.PAGE_COUNT_UNKNOWN
        }

        override fun onWrite(
            ranges: Array<out PageRange>,
            destination: ParcelFileDescriptor,
            signal: CancellationSignal,
            callback: WriteResultCallback,
        ) {
            Thread {
                try {
                    resolver.openInputStream(uri)?.use { input ->
                        FileOutputStream(destination.fileDescriptor).use { output ->
                            val buffer = ByteArray(64 * 1024)
                            while (true) {
                                if (cancelled(signal)) {
                                    callback.onWriteCancelled()
                                    return@Thread
                                }
                                val count = input.read(buffer)
                                if (count < 0) break
                                output.write(buffer, 0, count)
                            }
                        }
                    } ?: throw IOException("No PDF stream.")
                    callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
                } catch (error: IOException) {
                    callback.onWriteFailed(null)
                } catch (error: SecurityException) {
                    callback.onWriteFailed(null)
                }
            }.start()
        }
    }

    /** A PDF made in memory goes to the printer as it is. */
    private inner class BytesAdapter(private val bytes: ByteArray, private val name: String) :
        PrintDocumentAdapter() {
        override fun onLayout(
            old: PrintAttributes?,
            attributes: PrintAttributes,
            signal: CancellationSignal,
            callback: LayoutResultCallback,
            extras: Bundle?,
        ) {
            if (cancelled(signal)) {
                callback.onLayoutCancelled()
                return
            }
            callback.onLayoutFinished(
                PrintDocumentInfo.Builder(name)
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                    .setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN)
                    .build(),
                old == null,
            )
        }

        override fun onWrite(
            ranges: Array<out PageRange>,
            destination: ParcelFileDescriptor,
            signal: CancellationSignal,
            callback: WriteResultCallback,
        ) {
            try {
                FileOutputStream(destination.fileDescriptor).use { it.write(bytes) }
                callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            } catch (error: IOException) {
                callback.onWriteFailed(null)
            }
        }
    }

    /** A picture drawn to fit one page, turned the way the camera held it. */
    private inner class ImageAdapter(private val uri: Uri, private val name: String) :
        PrintDocumentAdapter() {
        private var document: PrintedPdfDocument? = null
        private var bitmap: Bitmap? = null

        override fun onLayout(
            old: PrintAttributes?,
            attributes: PrintAttributes,
            signal: CancellationSignal,
            callback: LayoutResultCallback,
            extras: Bundle?,
        ) {
            if (cancelled(signal)) {
                callback.onLayoutCancelled()
                return
            }
            document?.close()
            document = PrintedPdfDocument(activity, attributes)
            if (bitmap == null) bitmap = pictures.load(uri)
            if (bitmap == null) {
                callback.onLayoutFailed(null)
                return
            }
            callback.onLayoutFinished(
                PrintDocumentInfo.Builder(name)
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_PHOTO)
                    .setPageCount(1)
                    .build(),
                true,
            )
        }

        override fun onWrite(
            ranges: Array<out PageRange>,
            destination: ParcelFileDescriptor,
            signal: CancellationSignal,
            callback: WriteResultCallback,
        ) {
            val pdf = document
            val picture = bitmap
            if (pdf == null || picture == null || cancelled(signal)) {
                callback.onWriteCancelled()
                return
            }
            try {
                val written = mutableListOf<Int>()
                if (wanted(0, ranges)) {
                    written.add(0)
                    val page = pdf.startPage(0)
                    val canvas = page.canvas
                    val area = RectF(MARGIN, MARGIN, canvas.width - MARGIN, canvas.height - MARGIN)
                    val scale = minOf(area.width() / picture.width, area.height() / picture.height)
                    val width = picture.width * scale
                    val height = picture.height * scale
                    val target = RectF(
                        area.centerX() - width / 2,
                        area.centerY() - height / 2,
                        area.centerX() + width / 2,
                        area.centerY() + height / 2,
                    )
                    canvas.drawBitmap(picture, null, target, Paint(Paint.FILTER_BITMAP_FLAG))
                    pdf.finishPage(page)
                }
                FileOutputStream(destination.fileDescriptor).use { pdf.writeTo(it) }
                callback.onWriteFinished(runs(written))
            } catch (error: IOException) {
                callback.onWriteFailed(null)
            }
        }

        override fun onFinish() {
            document?.close()
            document = null
            bitmap?.recycle()
            bitmap = null
        }
    }

    /** Plain text, wrapped to the page and split over as many pages as it needs. */
    private inner class TextAdapter(private val uri: Uri, private val name: String) :
        PrintDocumentAdapter() {
        private var document: PrintedPdfDocument? = null
        private var layout: StaticLayout? = null
        private var starts = listOf<Int>()
        private var height = 0f
        private var text: String? = null

        override fun onLayout(
            old: PrintAttributes?,
            attributes: PrintAttributes,
            signal: CancellationSignal,
            callback: LayoutResultCallback,
            extras: Bundle?,
        ) {
            if (cancelled(signal)) {
                callback.onLayoutCancelled()
                return
            }
            try {
                val content = text ?: readText().also { text = it }
                document?.close()
                document = PrintedPdfDocument(activity, attributes)
                val size = attributes.mediaSize ?: PrintAttributes.MediaSize.ISO_A4
                val pageWidth = size.widthMils / 1000f * 72f
                val pageHeight = size.heightMils / 1000f * 72f
                height = pageHeight - 2 * MARGIN
                val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    textSize = 10f
                    typeface = Typeface.MONOSPACE
                }
                val laidOut = StaticLayout.Builder
                    .obtain(content, 0, content.length, paint, (pageWidth - 2 * MARGIN).toInt())
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .build()
                layout = laidOut
                starts = pageStarts(laidOut, height)
            } catch (error: IOException) {
                callback.onLayoutFailed(null)
                return
            } catch (error: SecurityException) {
                callback.onLayoutFailed(null)
                return
            }
            callback.onLayoutFinished(
                PrintDocumentInfo.Builder(name)
                    .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                    .setPageCount(starts.size)
                    .build(),
                true,
            )
        }

        /** The first line of each page: as many whole lines as fit the page height. */
        private fun pageStarts(laidOut: StaticLayout, pageHeight: Float): List<Int> {
            val starts = mutableListOf(0)
            var top = laidOut.getLineTop(0)
            for (line in 0 until laidOut.lineCount) {
                if (laidOut.getLineBottom(line) - top > pageHeight && line > starts.last()) {
                    starts.add(line)
                    top = laidOut.getLineTop(line)
                }
            }
            return starts
        }

        private fun readText(): String {
            val bytes = resolver.openInputStream(uri)?.use { input ->
                val out = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    out.write(buffer, 0, count)
                    if (out.size() > MAX_TEXT_BYTES) throw IOException("Too large to print.")
                }
                out.toByteArray()
            } ?: throw IOException("No text stream.")
            return String(bytes, Charsets.UTF_8)
        }

        override fun onWrite(
            ranges: Array<out PageRange>,
            destination: ParcelFileDescriptor,
            signal: CancellationSignal,
            callback: WriteResultCallback,
        ) {
            val pdf = document
            val laidOut = layout
            if (pdf == null || laidOut == null || cancelled(signal)) {
                callback.onWriteCancelled()
                return
            }
            try {
                val written = mutableListOf<Int>()
                for (index in starts.indices) {
                    if (!wanted(index, ranges)) continue
                    written.add(index)
                    val page = pdf.startPage(index)
                    val canvas = page.canvas
                    val first = starts[index]
                    val last = if (index + 1 < starts.size) starts[index + 1] else laidOut.lineCount
                    val top = laidOut.getLineTop(first)
                    val bottom = laidOut.getLineBottom(last - 1)
                    canvas.save()
                    canvas.translate(MARGIN, MARGIN - top)
                    canvas.clipRect(0f, top.toFloat(), canvas.width - 2 * MARGIN, bottom.toFloat())
                    laidOut.draw(canvas)
                    canvas.restore()
                    pdf.finishPage(page)
                }
                FileOutputStream(destination.fileDescriptor).use { pdf.writeTo(it) }
                callback.onWriteFinished(runs(written))
            } catch (error: IOException) {
                callback.onWriteFailed(null)
            }
        }

        override fun onFinish() {
            document?.close()
            document = null
        }
    }

    private companion object {
        const val MARGIN = 36f
        const val MAX_TEXT_BYTES = 1_000_000
    }
}
