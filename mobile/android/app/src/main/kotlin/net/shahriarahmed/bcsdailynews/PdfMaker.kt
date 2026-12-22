package net.shahriarahmed.bcsdailynews

import android.content.res.AssetManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import java.io.File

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
    private val numeral = Typeface.createFromAsset(assets, assetPath("assets/fonts/NotoSerifBengali-Black.ttf"))

    /** [pitch] is the distance from line to line, times the size, as in lib/ui/theme.dart. */
    private class Style(val face: Typeface, val size: Float, val color: Int, val pitch: Float)

    private val styles = mapOf(
        "headline" to Style(headline, 17.5f, INK, 1.35f),
        "section" to Style(headline, 20f, INK, 1.3f),
        "label" to Style(semiBold, 11f, GREEN, 1.4f),
        "body" to Style(serif, 10.6f, INK, 1.6f),
        "question" to Style(semiBold, 11.4f, INK, 1.45f),
        "meta" to Style(medium, 9.2f, INK2, 1.45f),
        "note" to Style(medium, 8.6f, INK3, 1.45f),
    )

    /**
     * A text broken into lines of an even pitch. Android stretches a line by
     * the font's own height, which is nearly two sizes in these fonts, and
     * leaves the last line out; so the lines are placed from their baselines.
     */
    private class Lines(val layout: StaticLayout, style: Style) {
        private val metrics = layout.paint.fontMetrics
        private val natural = metrics.descent - metrics.ascent
        val pitch = style.pitch * style.size

        /** From the top of a line's box to its baseline. */
        private val rise = pitch * -metrics.ascent / natural

        /** A box as tall as the letters: a page may end between two lines. */
        val loose = pitch >= natural * 0.98f
        val count get() = layout.lineCount
        val height get() = bottom(count - 1) - top(0)
        fun baseline(line: Int): Float = layout.getLineBaseline(line).toFloat()
        fun top(line: Int): Float = baseline(line) - rise
        fun bottom(line: Int): Float = top(line) + pitch
    }

    private fun paint(style: Style) = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        typeface = style.face
        textSize = style.size
        color = style.color
    }

    private fun lines(text: String, style: Style, width: Float, align: Layout.Alignment = Layout.Alignment.ALIGN_NORMAL): Lines {
        val paint = paint(style)
        val natural = paint.fontMetrics.run { descent - ascent }
        val layout = StaticLayout.Builder.obtain(text, 0, text.length, paint, width.toInt())
            .setAlignment(align)
            .setIncludePad(false)
            .setLineSpacing(0f, style.pitch * style.size / natural)
            .setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY)
            .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE)
            .build()
        return Lines(layout, style)
    }

    /** One text with the top of its first line's box at [top]. */
    private fun put(text: String, style: Style, left: Float, top: Float, width: Float, align: Layout.Alignment = Layout.Alignment.ALIGN_NORMAL) {
        val l = lines(text, style, width, align)
        at(left, top - l.top(0)) { l.layout.draw(canvas) }
    }

    private lateinit var doc: PdfDocument
    private lateinit var page: PdfDocument.Page
    private lateinit var canvas: Canvas
    private var pageNumber = 0
    private var y = 0f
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
        doc = PdfDocument()
        try {
            pageNumber = 0
            newPage()
            blocks.forEachIndexed { i, block ->
                if (block["keep"] == true) keepWithNext(blocks, i)
                draw(block)
            }
            endPage()
            file.parentFile?.mkdirs()
            val part = File(file.path + ".part")
            part.outputStream().use { doc.writeTo(it) }
            if (!part.renameTo(file)) {
                part.copyTo(file, overwrite = true)
                part.delete()
            }
            return pageNumber
        } finally {
            doc.close()
        }
    }

    private fun newPage() {
        pageNumber++
        page = doc.startPage(PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, pageNumber).create())
        canvas = page.canvas
        y = TOP
    }

    private fun endPage() {
        val style = styles.getValue("note")
        line.color = RULE
        line.strokeWidth = 0.7f
        val top = PAGE_H - BOTTOM + 16f
        canvas.drawLine(LEFT, top, PAGE_W - RIGHT, top, line)
        put(footer, style, LEFT, top + 5f, WIDTH - 70f)
        put(warning, style, LEFT, top + 18f, WIDTH)
        put("$pageWord ${bengali(pageNumber)}".trim(), style, PAGE_W - RIGHT - 70f, top + 5f, 70f, Layout.Alignment.ALIGN_OPPOSITE)
        doc.finishPage(page)
    }

    private fun breakPage() {
        endPage()
        newPage()
    }

    private inline fun at(x: Float, top: Float, draw: () -> Unit) {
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
            need += number(block["before"])
            if (block["keep"] == true) {
                need += height(block, whole = true) + number(block["after"])
                i++
            } else {
                need += height(block, whole = false)
                break
            }
        }
        if (y + need > bottom && y > TOP + 1f) breakPage()
    }

    private fun number(value: Any?): Float = (value as? Number)?.toFloat() ?: 0f

    private fun indent(block: Map<*, *>): Float = number(block["indent"]) + if (block["bubble"] is String || block["bullet"] == true) hang(block) else 0f

    private fun hang(block: Map<*, *>): Float = if (block["bullet"] == true) 11f else HANG

    private fun textLines(block: Map<*, *>): Lines {
        val style = styles[block["style"] as? String] ?: styles.getValue("body")
        return lines(block["text"] as? String ?: "", style, WIDTH - indent(block))
    }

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
        if (y > TOP + 1f) y += number(block["before"])
        when (block["type"]) {
            "masthead" -> masthead(block)
            "rule" -> rule(block["double"] == true)
            "text" -> text(block)
            "options" -> options(block)
            "page" -> if (y > TOP + 1f) breakPage()
        }
        y += number(block["after"])
    }

    private fun rule(double: Boolean) {
        if (y + 6f > bottom) breakPage()
        line.color = if (double) INK else RULE
        line.strokeWidth = if (double) 1.6f else 0.8f
        canvas.drawLine(LEFT, y + 1f, PAGE_W - RIGHT, y + 1f, line)
        if (double) {
            line.strokeWidth = 0.6f
            canvas.drawLine(LEFT, y + 4f, PAGE_W - RIGHT, y + 4f, line)
        }
        y += if (double) 5f else 2f
    }

    private fun masthead(block: Map<*, *>) {
        val day = block["day"] as? String ?: ""
        val figure = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = numeral
            textSize = 62f
            color = INK
        }
        val base = y + 52f
        canvas.drawText(day, LEFT - 2f, base, figure)
        val x = LEFT + figure.measureText(day) + 14f
        val name = Style(headline, 19f, INK, 1.3f)
        val small = Style(medium, 11f, INK2, 1.4f)
        val brand = Style(semiBold, 11.5f, GREEN, 1.4f)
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
            }
            if (last == first) {
                if (y <= TOP + 1f) last = first + 1 else {
                    breakPage()
                    continue
                }
            }
            if (first == 0) ornament(block, l)
            val height = l.bottom(last - 1) - top
            canvas.save()
            canvas.translate(x, y - top)
            marks(l, spans, first, last)
            if (first > 0 || last < l.count) canvas.clipRect(-40f, top, WIDTH + 40f, top + height)
            l.layout.draw(canvas)
            canvas.restore()
            y += height
            first = last
            if (first < l.count) breakPage()
        }
    }

    /** The bubble with a number, or the bullet, left of a text's first line. */
    private fun ornament(block: Map<*, *>, l: Lines) {
        val middle = y + l.baseline(0) - l.top(0) - l.layout.paint.textSize * 0.36f
        val left = LEFT + number(block["indent"])
        val bubble = block["bubble"] as? String
        if (bubble != null) {
            bubble(left + 9.5f, middle, 9.5f, bubble)
        } else if (block["bullet"] == true) {
            fill.color = DOT
            canvas.drawCircle(left + 3f, middle, 1.7f, fill)
        }
    }

    /** A bubble as the answer sheet prints it: a ring with its letter or number. */
    private fun bubble(cx: Float, cy: Float, r: Float, label: String) {
        line.color = PRINT
        line.strokeWidth = 0.9f
        canvas.drawCircle(cx, cy, r, line)
        val p = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = semiBold
            textSize = r * if (label.length > 1) 0.98f else 1.16f
            color = PRINT
            textAlign = Paint.Align.CENTER
        }
        canvas.drawText(label, cx, cy + p.textSize * 0.33f, p)
    }

    /** Highlighter strokes behind the characters of [spans] on the lines drawn now. */
    private fun marks(lines: Lines, spans: List<Pair<Int, Int>>, first: Int, last: Int) {
        if (spans.isEmpty()) return
        val l = lines.layout
        fill.color = MARKER
        val size = l.paint.textSize
        for ((a, b) in spans) {
            if (a < 0 || b <= a || b > l.text.length) continue
            for (i in first until last) {
                val from = maxOf(a, l.getLineStart(i))
                val to = minOf(b, l.getLineEnd(i))
                if (from >= to) continue
                val x1 = l.getPrimaryHorizontal(from)
                val x2 = if (to >= l.getLineEnd(i)) l.getLineRight(i) else l.getPrimaryHorizontal(to)
                if (x2 <= x1) continue
                val base = l.getLineBaseline(i).toFloat()
                canvas.drawPath(Path().apply {
                    moveTo(x1 - 1f, base + size * 0.20f)
                    lineTo(x1 + 1f, base - size * 0.42f)
                    lineTo(x2 + 2f, base - size * 0.42f)
                    lineTo(x2, base + size * 0.20f)
                    close()
                }, fill)
            }
        }
    }

    private class OptionRow(val cells: List<Pair<Int, Lines>>, val height: Float)

    /** Two options to a row as in the exam, or one when they are long. */
    private fun optionRows(block: Map<*, *>): List<OptionRow> {
        val style = Style(serif, 10.4f, INK, 1.5f)
        val texts = (block["options"] as? List<*>).orEmpty().map { it as? String ?: "" }
        val p = paint(style)
        val half = (WIDTH - HANG) / 2f
        val columns = if (texts.all { p.measureText(it) < half - 30f }) 2 else 1
        val width = (WIDTH - HANG) / columns - 24f
        return texts.mapIndexed { i, t -> i to lines(t, style, width) }.chunked(columns)
            .map { row -> OptionRow(row, maxOf(19f, row.maxOf { it.second.height } + 4f)) }
    }

    private fun options(block: Map<*, *>) {
        val letters = (block["letters"] as? List<*>).orEmpty().map { it as? String ?: "" }
        val rows = optionRows(block)
        if (y + rows.sumOf { it.height.toDouble() } > bottom && y > TOP + 1f) breakPage()
        for (row in rows) {
            val columns = if (rows.any { it.cells.size > 1 }) 2 else 1
            row.cells.forEachIndexed { c, (i, l) ->
                val x = LEFT + HANG + c * (WIDTH - HANG) / columns
                val middle = y + l.baseline(0) - l.top(0) - l.layout.paint.textSize * 0.34f
                bubble(x + 7f, middle, 7f, letters.getOrElse(i) { "" })
                at(x + 20f, y - l.top(0)) { l.layout.draw(canvas) }
            }
            y += row.height
        }
    }

    private fun bengali(n: Int): String = n.toString().map { '\u09E6' + (it - '0') }.joinToString("")
}
