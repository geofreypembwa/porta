package com.brisk.porta

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.ByteArrayOutputStream
import java.io.IOException

/** Reads a picture the way a viewer would: bounded in size and turned the way the camera held it. */
internal class Pictures(private val resolver: ContentResolver) {
    fun load(uri: Uri): Bitmap? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / sample > MAX_SIDE) sample *= 2
            val decoded = resolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample })
            } ?: return null
            val turn = turnFor(uri)
            if (turn == null) decoded else Bitmap.createBitmap(
                decoded, 0, 0, decoded.width, decoded.height, turn, true,
            )
        } catch (error: IOException) {
            null
        } catch (error: SecurityException) {
            null
        } catch (error: OutOfMemoryError) {
            null
        }
    }

    private fun turnFor(uri: Uri): Matrix? {
        if (Build.VERSION.SDK_INT < 24) return null
        val orientation = try {
            resolver.openInputStream(uri)?.use {
                ExifInterface(it).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            }
        } catch (error: IOException) {
            null
        } ?: return null
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            else -> return null
        }
        return matrix
    }

    private companion object {
        const val MAX_SIDE = 4096
    }
}

/** Why a PDF could not be composed; the text is for the person to read. */
internal class ComposeFailure(message: String) : Exception(message)

/**
 * Lays a plan made of headings, paragraphs, tables and pictures out on A4 pages
 * and returns the PDF. Android's own text engine does the shaping, so every
 * script and emoji the phone can show is drawn. Nothing is read except the
 * pictures the plan names, and nothing is written: the caller gets bytes.
 *
 * Plan: `{landscape: Boolean, blocks: [ {type: ...}, ... ]}` where a block is
 * `heading` (level, text), `paragraph` (text, bullet), `mono` (text),
 * `table` (rows, weights, header), `image` (uri) or `break`.
 */
internal class PdfComposer(
    private val resolver: ContentResolver,
    private val resolve: (Uri) -> Uri,
) {
    private val pictures = Pictures(resolver)

    fun compose(plan: Map<*, *>): ByteArray {
        val landscape = plan["landscape"] == true
        val width = if (landscape) 842 else 595
        val height = if (landscape) 595 else 842
        val blocks = plan["blocks"] as? List<*> ?: throw ComposeFailure("There is nothing to convert.")
        val document = PdfDocument()
        val flow = Flow(document, width, height)
        try {
            for (block in blocks) {
                val map = block as? Map<*, *> ?: continue
                when (map["type"]) {
                    "heading" -> flow.text(
                        map["text"] as? String ?: "",
                        when ((map["level"] as? Number)?.toInt() ?: 1) {
                            1 -> TITLE
                            2 -> SUBTITLE
                            else -> SMALL_TITLE
                        },
                        before = 10f,
                        after = 4f,
                    )
                    "paragraph" -> flow.text(
                        map["text"] as? String ?: "",
                        BODY,
                        indent = if (map["bullet"] == true) 14f else 0f,
                        bullet = map["bullet"] == true,
                        after = 4f,
                    )
                    "mono" -> flow.text(map["text"] as? String ?: "", MONO)
                    "table" -> flow.table(map)
                    "image" -> flow.image(map["uri"] as? String)
                    "break" -> flow.pageBreak()
                }
            }
            if (!flow.started) throw ComposeFailure("There is nothing to convert.")
            flow.finish()
            val out = ByteArrayOutputStream()
            document.writeTo(out)
            return out.toByteArray()
        } finally {
            document.close()
        }
    }

    private fun paint(style: Int): TextPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xFF000000.toInt()
        when (style) {
            TITLE -> { textSize = 20f; typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) }
            SUBTITLE -> { textSize = 15f; typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) }
            SMALL_TITLE -> { textSize = 12.5f; typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) }
            MONO -> { textSize = 9f; typeface = Typeface.MONOSPACE }
            CELL -> { textSize = 8.5f; typeface = Typeface.SANS_SERIF }
            CELL_HEADER -> { textSize = 8.5f; typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) }
            else -> { textSize = 11f; typeface = Typeface.SANS_SERIF }
        }
    }

    private fun layout(text: String, paint: TextPaint, width: Int): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, paint, maxOf(width, 1))
            .setAlignment(Layout.Alignment.ALIGN_NORMAL)
            .setIncludePad(false)
            .setLineSpacing(0f, 1.15f)
            .build()

    /** Pages are started on demand and finished in order. */
    private inner class Flow(
        private val document: PdfDocument,
        private val width: Int,
        private val height: Int,
    ) {
        private var page: PdfDocument.Page? = null
        private var canvas: Canvas? = null
        private var number = 0
        private var y = MARGIN
        val started: Boolean get() = number > 0

        private fun open() {
            finish()
            if (number >= MAX_PAGES) throw ComposeFailure("That is more than $MAX_PAGES pages, so no PDF was made.")
            number++
            page = document.startPage(PdfDocument.PageInfo.Builder(width, height, number).create())
            canvas = page!!.canvas
            y = MARGIN
        }

        fun finish() {
            page?.let { document.finishPage(it) }
            page = null
            canvas = null
        }

        fun pageBreak() {
            if (page != null) finish()
        }

        private fun room(needed: Float) {
            if (page == null || y + needed > height - MARGIN) open()
        }

        /** Whole lines of [text], moving to a new page when the next line does not fit. */
        fun text(
            text: String,
            style: Int,
            indent: Float = 0f,
            bullet: Boolean = false,
            before: Float = 0f,
            after: Float = 0f,
        ) {
            if (text.isEmpty()) {
                room(14f)
                y += 8f
                return
            }
            val paint = paint(style)
            val laidOut = layout(text, paint, (width - 2 * MARGIN - indent).toInt())
            room(before + (laidOut.getLineBottom(0) - laidOut.getLineTop(0)))
            if (y > MARGIN) y += before
            for (line in 0 until laidOut.lineCount) {
                val top = laidOut.getLineTop(line)
                val bottom = laidOut.getLineBottom(line)
                room((bottom - top).toFloat())
                val target = canvas!!
                if (bullet && line == 0) target.drawText("•", MARGIN, y - top + laidOut.getLineBaseline(0).toFloat(), paint)
                target.save()
                target.translate(MARGIN + indent, y - top)
                target.clipRect(0f, top.toFloat(), (width - 2 * MARGIN - indent), bottom.toFloat())
                laidOut.draw(target)
                target.restore()
                y += (bottom - top).toFloat()
            }
            y += after
        }

        fun table(map: Map<*, *>) {
            val rows = (map["rows"] as? List<*>)?.mapNotNull { row ->
                (row as? List<*>)?.map { cell -> (cell as? String ?: "").take(MAX_CELL) }
            } ?: return
            if (rows.isEmpty()) return
            val columns = rows.maxOf { it.size }
            if (columns == 0) return
            val weights = (map["weights"] as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
                ?.takeIf { it.size == columns && it.all { weight -> weight > 0f } }
                ?: List(columns) { 1f }
            val total = weights.sum()
            val available = width - 2 * MARGIN
            val widths = weights.map { available * it / total }
            val header = map["header"] == true
            val line = Paint().apply { color = 0xFF9E9E9E.toInt(); strokeWidth = 0.5f }
            val shade = Paint().apply { color = 0xFFEFEFEF.toInt() }

            fun measure(row: List<String>, bold: Boolean): Pair<List<StaticLayout>, Float> {
                val cellPaint = paint(if (bold) CELL_HEADER else CELL)
                val cells = widths.mapIndexed { index, cellWidth ->
                    layout(row.getOrElse(index) { "" }, cellPaint, (cellWidth - 2 * CELL_PAD).toInt())
                }
                return cells to (cells.maxOf { it.height } + 2 * CELL_PAD)
            }

            fun paintRow(cells: List<StaticLayout>, rowHeight: Float, bold: Boolean) {
                val target = canvas!!
                var x = MARGIN
                cells.forEachIndexed { index, laidOut ->
                    val cellWidth = widths[index]
                    if (bold) target.drawRect(x, y, x + cellWidth, y + rowHeight, shade)
                    target.drawRect(x, y, x + cellWidth, y + 0.5f, line)
                    target.drawRect(x, y + rowHeight - 0.5f, x + cellWidth, y + rowHeight, line)
                    target.drawRect(x, y, x + 0.5f, y + rowHeight, line)
                    target.drawRect(x + cellWidth - 0.5f, y, x + cellWidth, y + rowHeight, line)
                    target.save()
                    target.translate(x + CELL_PAD, y + CELL_PAD)
                    laidOut.draw(target)
                    target.restore()
                    x += cellWidth
                }
                y += rowHeight
            }

            for ((index, row) in rows.withIndex()) {
                val bold = header && index == 0
                val (cells, rowHeight) = measure(row, bold)
                if (page == null || y + rowHeight > height - MARGIN) {
                    open()
                    // A header row is repeated at the top of each further page of the table.
                    if (header && !bold) {
                        val (headerCells, headerHeight) = measure(rows[0], true)
                        paintRow(headerCells, headerHeight, true)
                    }
                }
                paintRow(cells, rowHeight, bold)
            }
            y += 10f
        }

        fun image(text: String?) {
            val uri = text?.let { resolve(Uri.parse(it)) } ?: return
            val bitmap = pictures.load(uri) ?: throw ComposeFailure("A picture could not be read, so no PDF was made.")
            try {
                open()
                val area = RectF(MARGIN, MARGIN, width - MARGIN, height - MARGIN)
                val scale = minOf(area.width() / bitmap.width, area.height() / bitmap.height)
                val w = bitmap.width * scale
                val h = bitmap.height * scale
                canvas!!.drawBitmap(
                    bitmap,
                    null,
                    RectF(area.centerX() - w / 2, area.centerY() - h / 2, area.centerX() + w / 2, area.centerY() + h / 2),
                    Paint(Paint.FILTER_BITMAP_FLAG),
                )
                y = height - MARGIN
            } finally {
                bitmap.recycle()
            }
        }
    }

    private companion object {
        const val MARGIN = 48f
        const val CELL_PAD = 3f
        const val MAX_CELL = 600
        const val MAX_PAGES = 2000
        const val BODY = 0
        const val TITLE = 1
        const val SUBTITLE = 2
        const val SMALL_TITLE = 3
        const val MONO = 4
        const val CELL = 5
        const val CELL_HEADER = 6
    }
}
