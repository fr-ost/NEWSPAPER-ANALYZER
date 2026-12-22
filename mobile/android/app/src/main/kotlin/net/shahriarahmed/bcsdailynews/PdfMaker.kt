package net.shahriarahmed.bcsdailynews

import android.content.res.AssetManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.SpannableString
import android.text.Spanned
import android.text.StaticLayout
import android.text.TextPaint
import android.text.style.MetricAffectingSpan
import android.text.style.ScaleXSpan
import java.io.File
import java.io.FilterOutputStream
import java.io.IOException
import java.io.OutputStream
import java.util.IdentityHashMap

/**
 * Sets an edition as an A4 PDF. lib/services/pdf.dart decides what goes in
 * and sends it as a list of blocks; this only lays the blocks out. Android's
 * own text engine shapes the Bengali, which the PDF libraries for Dart can't.
 *
 * Sizes are PostScript points.
 */
class PdfMaker(assets: AssetManager, assetPath: (String) -> String) {
    private companion object {
        const val PAGE_W = 595
        const val PAGE_H = 842
        const val LEFT = 50f
        const val RIGHT = 50f
        const val TOP = 46f
        const val BOTTOM = 64f
        const val WIDTH = PAGE_W - LEFT - RIGHT

        /** Where text starts beside a number's bubble. */
        const val HANG = 27f

        /**
         * Texts are set so many times as large and drawn smaller again: at
         * their own size Android rounds the width of every letter to a whole
         * point, and words run into each other.
         */
        const val FINE = 8f

        // The light colours of lib/ui/theme.dart.
        val INK = Color.rgb(0x12, 0x20, 0x1A)
        val INK2 = Color.rgb(0x4A, 0x5D, 0x55)
        val INK3 = Color.rgb(0x5B, 0x6D, 0x66)
        val GREEN = Color.rgb(0x00, 0x69, 0x4A)
        val RULE = Color.rgb(0xC9, 0xDA, 0xD1)
        val DOT = Color.rgb(0x6E, 0x8B, 0x7E)
        val PRINT = Color.rgb(0xD6, 0x15, 0x7F)
        val MARKER = Color.rgb(0xFF, 0xE4, 0x5C)
    }

    private val medium = Typeface.createFromAsset(assets, assetPath("assets/fonts/AnekBangla-Medium.ttf"))
    private val semiBold = Typeface.createFromAsset(assets, assetPath("assets/fonts/AnekBangla-SemiBold.ttf"))
    private val headline = Typeface.createFromAsset(assets, assetPath("assets/fonts/AnekBangla_SemiCondensed-Bold.ttf"))
    private val serif = Typeface.createFromAsset(assets, assetPath("assets/fonts/NotoSerifBengali-Regular.ttf"))
    /** It has the digits only. */
    private val numeral = Typeface.createFromAsset(assets, assetPath("assets/fonts/NotoSerifBengali-Black-digits.ttf"))

    /**
     * [pitch] is the distance from line to line and [gap] the space between
     * words, both times the size: Anek's own space is too narrow in print.
     */
    private class Style(val face: Typeface, val size: Float, val color: Int, val pitch: Float, val gap: Float? = null)

    private val styles = mapOf(
        "headline" to Style(headline, 17.5f, INK, 1.35f, 0.21f),
        "section" to Style(headline, 20f, INK, 1.3f, 0.21f),
        "label" to Style(semiBold, 11f, GREEN, 1.4f, 0.22f),
        "body" to Style(serif, 10.6f, INK, 1.6f),
        "question" to Style(semiBold, 11.4f, INK, 1.45f, 0.22f),
        "meta" to Style(medium, 9.2f, INK2, 1.45f, 0.23f),
        "note" to Style(medium, 8.6f, INK3, 1.45f, 0.24f),
    )
    private val option = Style(serif, 10.4f, INK, 1.5f)

    /**
     * A text broken into lines of an even pitch. Android stretches a line by
     * the font's own height, which is nearly two sizes in these fonts, and
     * leaves the last line out; so the lines are placed from their baselines.
     */
    private class Lines(private val layout: StaticLayout, private val style: Style) {
        private val metrics = layout.paint.fontMetrics
        private val natural = (metrics.descent - metrics.ascent) / FINE
        val pitch = style.pitch * style.size

        /** From the top of a line's box to its baseline. */
        private val rise = pitch * -metrics.ascent / FINE / natural

        /** A box as tall as the letters: a page may end between two lines. */
        val loose = pitch >= natural * 0.98f
        val size get() = style.size
        val width get() = layout.width / FINE
        val count get() = layout.lineCount
        val length get() = layout.text.length
        val height get() = bottom(count - 1) - top(0)
        fun baseline(line: Int): Float = layout.getLineBaseline(line) / FINE
        fun top(line: Int): Float = baseline(line) - rise
        fun bottom(line: Int): Float = top(line) + pitch
        fun start(line: Int): Int = layout.getLineStart(line)
        fun end(line: Int): Int = layout.getLineEnd(line)

        /** Where on [line] the character at [offset] begins, or the line ends. */
        fun x(line: Int, offset: Int): Float = (if (offset >= end(line)) layout.getLineRight(line) else layout.getPrimaryHorizontal(offset)) / FINE

        fun draw(canvas: Canvas) {
            canvas.save()
            canvas.scale(1 / FINE, 1 / FINE)
            layout.draw(canvas)
            canvas.restore()
        }
    }

    private fun paint(style: Style) = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
        typeface = style.face
        textSize = style.size * FINE
        color = style.color
    }

    /** The end of a label that says where its part comes from. */
    private class Quiet(private val face: Typeface, private val size: Float, private val ink: Int) : MetricAffectingSpan() {
        override fun updateMeasureState(paint: TextPaint) {
            paint.typeface = face
            paint.textSize = size
        }

        override fun updateDrawState(paint: TextPaint) {
            updateMeasureState(paint)
            paint.color = ink
        }
    }

    private fun lines(text: String, style: Style, width: Float, align: Layout.Alignment = Layout.Alignment.ALIGN_NORMAL, note: String? = null): Lines {
        val paint = paint(style)
        val natural = paint.fontMetrics.run { descent - ascent }
        val whole = SpannableString(if (note == null) text else "$text · $note")
        if (note != null) whole.setSpan(Quiet(medium, 9.2f * FINE, INK3), text.length, whole.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        if (style.gap != null) {
            val wider = style.gap * paint.textSize / paint.measureText(" ")
            for (i in whole.indices) if (whole[i] == ' ') whole.setSpan(ScaleXSpan(wider), i, i + 1, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        val layout = StaticLayout.Builder.obtain(whole, 0, whole.length, paint, (width * FINE).toInt())
            .setAlignment(align)
            .setIncludePad(false)
            .setLineSpacing(0f, style.pitch * style.size * FINE / natural)
            .setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY)
            .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE)
            .build()
        return Lines(layout, style)
    }

    /** One text with the top of its first line's box at [top]. */
    private fun put(text: String, style: Style, left: Float, top: Float, width: Float, align: Layout.Alignment = Layout.Alignment.ALIGN_NORMAL) {
        val canvas = canvas ?: return
        val l = lines(text, style, width, align)
        at(canvas, left, top - l.top(0)) { l.draw(canvas) }
    }

    private var doc: PdfDocument? = null
    private var page: PdfDocument.Page? = null

    /** The page to draw on; null while the pages are only being counted. */
    private var canvas: Canvas? = null
    private var pageNumber = 0
    private var pageCount = 0

    /** The distances between blocks, times this. */
    private var air = 1f
    private var y = 0f

    /** What has to stay on the page with the end of the block that is being drawn. */
    private var tail = 0f
    private var footer = ""
    private var warning = ""
    private var pageWord = ""

    private val bottom = PAGE_H - BOTTOM
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

    /** Writes the blocks of [spec] to [file] and returns the number of pages. */
    fun make(spec: Map<*, *>, file: File): Int {
        footer = spec["footer"] as? String ?: ""
        warning = spec["warning"] as? String ?: ""
        pageWord = spec["pageWord"] as? String ?: ""
        val blocks = (spec["blocks"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
        texts.clear()
        // A last page of a few lines: a little closer together, they mostly
        // fit on the page before.
        air = 1f
        pageCount = lay(blocks)
        if (pageCount > 1 && y < TOP + (bottom - TOP) * 0.2f) {
            for (closer in floatArrayOf(0.85f, 0.7f, 0.55f)) {
                air = closer
                val pages = lay(blocks)
                if (pages < pageCount) {
                    pageCount = pages
                    break
                }
                air = 1f
            }
        }
        val doc = PdfDocument()
        this.doc = doc
        try {
            lay(blocks)
            file.parentFile?.mkdirs()
            val part = File(file.path + ".part")
            val out = Watched(part.outputStream())
            out.use { doc.writeTo(it) }
            out.trouble?.let {
                part.delete()
                throw it
            }
            if (!part.renameTo(file)) {
                part.copyTo(file, overwrite = true)
                part.delete()
            }
            return pageNumber
        } finally {
            this.doc = null
            canvas = null
            texts.clear()
            doc.close()
        }
    }

    /** Lays out all [blocks], drawing them if there is a document, and returns the number of pages. */
    private fun lay(blocks: List<Map<*, *>>): Int {
        pageNumber = 0
        newPage()
        blocks.forEachIndexed { i, block ->
            if (block["keep"] == true) keepWithNext(blocks, i)
            tail = tailAfter(blocks, i)
            draw(block)
        }
        endPage()
        return pageNumber
    }

    /** The height of what follows block [i] and belongs to its end: a story's sources. */
    private fun tailAfter(blocks: List<Map<*, *>>, i: Int): Float {
        var height = 0f
        var last = i
        while (last + 1 < blocks.size && blocks[last + 1]["tail"] == true) {
            height += (number(blocks[last]["after"]) + number(blocks[last + 1]["before"])) * air + height(blocks[last + 1], whole = true)
            last++
        }
        return height
    }

    private fun newPage() {
        pageNumber++
        page = doc?.startPage(PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, pageNumber).create())
        canvas = page?.canvas
        y = TOP
    }

    private fun endPage() {
        val canvas = canvas ?: return
        val style = styles.getValue("note")
        line.color = RULE
        line.strokeWidth = 0.7f
        val top = PAGE_H - BOTTOM + 16f
        canvas.drawLine(LEFT, top, PAGE_W - RIGHT, top, line)
        put(footer, style, LEFT, top + 5f, WIDTH - 90f)
        put(warning, style, LEFT, top + 18f, WIDTH)
        put("$pageWord ${bengali(pageNumber)}/${bengali(pageCount)}".trim(), style, PAGE_W - RIGHT - 90f, top + 5f, 90f, Layout.Alignment.ALIGN_OPPOSITE)
        doc?.finishPage(page)
    }

    private fun breakPage() {
        endPage()
        newPage()
    }

    private inline fun at(canvas: Canvas, x: Float, top: Float, draw: () -> Unit) {
        canvas.save()
        canvas.translate(x, top)
        draw()
        canvas.restore()
    }

    /** Starts a new page unless the block, with those bound to it, begins with some text on this one. */
    private fun keepWithNext(blocks: List<Map<*, *>>, from: Int) {
        var need = 0f
        var i = from
        while (i < blocks.size) {
            val block = blocks[i]
            need += number(block["before"]) * air
            if (block["keep"] == true) {
                need += height(block, whole = true) + number(block["after"]) * air
                i++
            } else {
                val start = height(block, whole = false)
                need += start
                // A short text goes to the next page whole if its sources don't fit (see [text]).
                if (start == height(block, whole = true)) need += tailAfter(blocks, i)
                break
            }
        }
        if (y + need > bottom && y > TOP + 1f) breakPage()
    }

    private fun number(value: Any?): Float = (value as? Number)?.toFloat() ?: 0f

    private fun indent(block: Map<*, *>): Float = number(block["indent"]) + if (block["bubble"] is String || block["bullet"] == true) hang(block) else 0f

    private fun hang(block: Map<*, *>): Float = if (block["bullet"] == true) 11f else HANG

    /** The lines of the blocks: they are the same however often the pages are laid out. */
    private val texts = IdentityHashMap<Map<*, *>, List<Lines>>()

    private fun textLines(block: Map<*, *>): Lines = texts.getOrPut(block) {
        val style = styles[block["style"] as? String] ?: styles.getValue("body")
        listOf(lines(block["text"] as? String ?: "", style, WIDTH - indent(block), note = block["note"] as? String))
    }.first()

    /** The block's height; of a long text, when not [whole], its first two lines. */
    private fun height(block: Map<*, *>, whole: Boolean): Float = when (block["type"]) {
        "text" -> {
            val l = textLines(block)
            if (whole || !l.loose || l.count <= 3) l.height else 2 * l.pitch
        }
        "options" -> optionRows(block).sumOf { it.height.toDouble() }.toFloat()
        "masthead" -> 120f
        "rule" -> 6f
        else -> 0f
    }

    private fun draw(block: Map<*, *>) {
        if (y > TOP + 1f) {
            y += number(block["before"]) * air
        } else if (block["type"] == "rule") {
            // The top of a page parts it from what went before.
            return
        }
        when (block["type"]) {
            "masthead" -> masthead(block)
            "rule" -> rule(block["double"] == true)
            "text" -> text(block)
            "options" -> options(block)
        }
        y += number(block["after"]) * air
    }

    private fun rule(double: Boolean) {
        line.color = if (double) INK else RULE
        line.strokeWidth = if (double) 1.6f else 0.8f
        canvas?.drawLine(LEFT, y + 1f, PAGE_W - RIGHT, y + 1f, line)
        if (double) {
            line.strokeWidth = 0.6f
            canvas?.drawLine(LEFT, y + 4f, PAGE_W - RIGHT, y + 4f, line)
        }
        y += if (double) 5f else 2f
    }

    private fun masthead(block: Map<*, *>) {
        val day = block["day"] as? String ?: ""
        val figure = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            typeface = numeral
            textSize = 62f
            color = INK
        }
        val base = y + 52f
        canvas?.drawText(day, LEFT - 2f, base, figure)
        val x = LEFT + figure.measureText(day) + 14f
        val name = Style(headline, 19f, INK, 1.3f, 0.21f)
        val small = Style(medium, 11f, INK2, 1.4f, 0.23f)
        val brand = Style(semiBold, 11.5f, GREEN, 1.4f, 0.22f)
        val half = 200f
        put(block["weekday"] as? String ?: "", name, x, y + 8f, half)
        put(block["month"] as? String ?: "", small, x, y + 34f, half + 30f)
        put(block["brand"] as? String ?: "", brand, PAGE_W - RIGHT - half, y + 14f, half, Layout.Alignment.ALIGN_OPPOSITE)
        put(block["line"] as? String ?: "", small, PAGE_W - RIGHT - half, y + 34f, half, Layout.Alignment.ALIGN_OPPOSITE)
        y = base + 14f
        rule(double = true)
    }

    private fun text(block: Map<*, *>) {
        val l = textLines(block)
        val x = LEFT + indent(block)
        val spans = (block["marks"] as? List<*>).orEmpty().filterIsInstance<List<*>>()
            .mapNotNull { s -> (s.getOrNull(0) as? Number)?.toInt()?.let { a -> (s.getOrNull(1) as? Number)?.toInt()?.let { b -> a to b } } }
        // In a tight text the letters reach into the next line's box, so it
        // can't be cut between two pages.
        if (!l.loose && y + l.height > bottom && y > TOP + 1f) breakPage()
        var first = 0
        while (first < l.count) {
            val top = l.top(first)
            var last = first
            while (last < l.count && y + l.bottom(last) - top <= bottom) last++
            // Never one line alone at the foot of a page or the head of the next.
            if (last < l.count) {
                if (last - first == 1 && first == 0) last = first
                if (l.count - last == 1 && last - first > 2) last--
            } else if (y + l.bottom(last - 1) - top + tail > bottom) {
                // Nor the sources: the text's last two lines go with them.
                last = if (l.loose && last - first > 3) last - 2 else first
            }
            if (last == first) {
                if (y <= TOP + 1f) last = first + 1 else {
                    breakPage()
                    continue
                }
            }
            if (first == 0) ornament(block, l)
            val height = l.bottom(last - 1) - top
            canvas?.let { canvas ->
                at(canvas, x, y - top) {
                    marks(canvas, l, spans, first, last)
                    if (first > 0 || last < l.count) canvas.clipRect(-40f, top, WIDTH + 40f, top + height)
                    l.draw(canvas)
                }
            }
            y += height
            first = last
            if (first < l.count) breakPage()
        }
    }

    /** The bubble with a number, or the bullet, left of a text's first line. */
    private fun ornament(block: Map<*, *>, l: Lines) {
        val canvas = canvas ?: return
        val middle = y + l.baseline(0) - l.top(0) - l.size * 0.36f
        val left = LEFT + number(block["indent"])
        val bubble = block["bubble"] as? String
        if (bubble != null) {
            bubble(canvas, left + 9.5f, middle, if (block["small"] == true) 7.5f else 9.5f, bubble)
        } else if (block["bullet"] == true) {
            fill.color = DOT
            canvas.drawCircle(left + 3f, middle, 1.7f, fill)
        }
    }

    /** A bubble as the answer sheet prints it: a ring with its letter or number. */
    private fun bubble(canvas: Canvas, cx: Float, cy: Float, r: Float, label: String) {
        line.color = PRINT
        line.strokeWidth = 0.9f
        canvas.drawCircle(cx, cy, r, line)
        val p = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            typeface = semiBold
            textSize = r * if (label.length > 1) 0.98f else 1.16f
            color = PRINT
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(label, cx, cy + p.textSize * 0.33f, p)
    }

    /** Highlighter strokes behind the characters of [spans] on the lines drawn now. */
    private fun marks(canvas: Canvas, l: Lines, spans: List<Pair<Int, Int>>, first: Int, last: Int) {
        fill.color = MARKER
        for ((a, b) in spans) {
            if (a < 0 || b <= a || b > l.length) continue
            for (i in first until last) {
                val from = maxOf(a, l.start(i))
                val to = minOf(b, l.end(i))
                if (from >= to) continue
                val x1 = l.x(i, from)
                val x2 = l.x(i, to)
                if (x2 <= x1) continue
                val base = l.baseline(i)
                canvas.drawPath(Path().apply {
                    moveTo(x1 - 1.6f, base + l.size * 0.24f)
                    lineTo(x1 - 0.2f, base - l.size * 0.78f)
                    lineTo(x2 + 1.6f, base - l.size * 0.78f)
                    lineTo(x2 + 0.2f, base + l.size * 0.24f)
                    close()
                }, fill)
            }
        }
    }

    private class OptionRow(val cells: List<Pair<Int, Lines>>, val height: Float)

    /** Two options to a row as in the exam, or one when they are long. */
    private fun optionRows(block: Map<*, *>): List<OptionRow> {
        val half = (WIDTH - HANG) / 2f
        val made = texts.getOrPut(block) {
            val words = (block["options"] as? List<*>).orEmpty().map { it as? String ?: "" }
            val p = paint(option)
            val width = if (words.all { p.measureText(it) / FINE < half - 30f }) half else 2 * half
            words.map { lines(it, option, width - 24f) }
        }
        val columns = if (made.all { it.width < half }) 2 else 1
        return made.mapIndexed { i, l -> i to l }.chunked(columns)
            .map { row -> OptionRow(row, maxOf(19f, row.maxOf { it.second.height } + 4f)) }
    }

    private fun options(block: Map<*, *>) {
        val letters = (block["letters"] as? List<*>).orEmpty().map { it as? String ?: "" }
        val rows = optionRows(block)
        if (y + rows.sumOf { it.height.toDouble() } > bottom && y > TOP + 1f) breakPage()
        for (row in rows) {
            canvas?.let { canvas ->
                row.cells.forEachIndexed { c, (i, l) ->
                    val x = LEFT + HANG + c * (WIDTH - HANG) / 2f
                    val middle = y + l.baseline(0) - l.top(0) - l.size * 0.34f
                    bubble(canvas, x + 7f, middle, 7f, letters.getOrElse(i) { "" })
                    at(canvas, x + 20f, y - l.top(0)) { l.draw(canvas) }
                }
            }
            y += row.height
        }
    }

    private fun bengali(n: Int): String = n.toString().map { '\u09E6' + (it - '0') }.joinToString("")
}

/**
 * Remembers the first write that failed. Android's PDF writer passes over it,
 * and on a full phone the reader would be told that half a file is ready.
 */
private class Watched(out: OutputStream) : FilterOutputStream(out) {
    var trouble: IOException? = null
        private set

    private fun watch(step: () -> Unit) {
        try {
            step()
        } catch (e: IOException) {
            if (trouble == null) trouble = e
        }
    }

    override fun write(b: Int) = watch { out.write(b) }

    override fun write(b: ByteArray, off: Int, len: Int) = watch { out.write(b, off, len) }

    override fun flush() = watch { out.flush() }

    override fun close() = watch { out.close() }
}
