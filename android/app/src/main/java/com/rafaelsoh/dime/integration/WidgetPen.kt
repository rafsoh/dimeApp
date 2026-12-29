package com.rafaelsoh.dime.integration

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.view.View
import androidx.annotation.DrawableRes
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.ui.theme.DimeColors
import kotlin.math.ceil
import kotlin.math.roundToInt

internal enum class WidgetWeight(val font: Int) { Medium(R.font.allo_medium), SemiBold(R.font.allo_semibold), Bold(R.font.allo_bold) }

/** Dime's fonts, read once per redraw. */
internal class WidgetFonts(context: Context) {
    private val faces = WidgetWeight.entries.associateWith { context.resources.getFont(it.font) }
    operator fun get(weight: WidgetWeight): Typeface = faces.getValue(weight)
}

/**
 * Draws a widget [width] by [height] dp. Everything is in dp from the top and from the side reading starts at, so
 * right-to-left languages mirror. [scale] is pixels per dp.
 */
internal class WidgetPen(
    private val context: Context,
    private val fonts: WidgetFonts,
    val width: Float,
    val height: Float,
    private val scale: Float,
    val colors: DimeColors,
) {
    val bitmap: Bitmap = Bitmap.createBitmap((width * scale).roundToInt().coerceAtLeast(1), (height * scale).roundToInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(bitmap)
    private val rtl = context.resources.configuration.layoutDirection == View.LAYOUT_DIRECTION_RTL
    // iOS caps its widgets' text too: they can't grow or scroll to fit it.
    private val textScale = context.resources.configuration.fontScale.coerceIn(0.85f, 1.15f)
    private val spoken = mutableListOf<String>()

    /** What a screen reader says for the drawing. */
    val description get() = spoken.joinToString(", ")

    fun say(text: String) { spoken += text }

    private fun left(start: Float, width: Float) = (if (rtl) this.width - start - width else start) * scale

    private fun rect(start: Float, top: Float, width: Float, height: Float): RectF {
        val left = left(start, width)
        return RectF(left, top * scale, left + width * scale, (top + height) * scale)
    }

    private fun paint(color: Color) = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color.toArgb() }

    fun box(start: Float, top: Float, width: Float, height: Float, radius: Float, color: Color) {
        if (width <= 0 || height <= 0) return
        val corner = minOf(radius, width / 2, height / 2) * scale
        canvas.drawRoundRect(rect(start, top, width, height), corner, corner, paint(color))
    }

    fun dashedBox(start: Float, top: Float, width: Float, height: Float, radius: Float, color: Color) {
        val line = paint(color).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1.5f * scale
            pathEffect = DashPathEffect(floatArrayOf(4 * scale, 4 * scale), 0f)
        }
        canvas.drawRoundRect(rect(start + 0.75f, top + 0.75f, width - 1.5f, height - 1.5f), radius * scale, radius * scale, line)
    }

    fun dashedLine(start: Float, y: Float, width: Float, color: Color) {
        val line = paint(color).apply {
            style = Paint.Style.STROKE
            strokeWidth = scale
            strokeCap = Paint.Cap.ROUND
            pathEffect = DashPathEffect(floatArrayOf(3 * scale, 3 * scale), 0f)
        }
        val from = left(start, width)
        canvas.drawLine(from, y * scale, from + width * scale, y * scale, line)
    }

    /** A capsule of [parts], each a share of it and a colour, 2 dp apart, over a faint track. */
    fun meter(start: Float, top: Float, width: Float, height: Float, parts: List<Pair<Double, Color>>, tick: Double? = null) {
        canvas.save()
        canvas.clipPath(Path().apply { addRoundRect(rect(start, top, width, height), height * scale / 2, height * scale / 2, Path.Direction.CW) })
        val visible = parts.filter { it.first * width >= 1 }
        val gap = if (visible.size > 1) 2f else 0f
        val full = visible.sumOf { it.first } > 0.985
        var used = 0f
        visible.forEachIndexed { index, (share, color) ->
            val last = full && index == visible.lastIndex
            val part = if (last) width - used else (width * minOf(share, 1.0).toFloat() - gap).coerceAtLeast(0f)
            box(start + used, top, part, height, 0f, color)
            used += part + gap
        }
        box(start + used, top, width - used, height, 0f, colors.primaryText.copy(alpha = 0.12f))
        canvas.restore()
        if (tick != null) paceMarker(start + (width * tick.toFloat()).coerceIn(height / 2, width - height / 2), top - 3)
    }

    /** iOS `BudgetPaceTick`: a small triangle pointing down, [middle] and [top] its upper edge. */
    private fun paceMarker(middle: Float, top: Float) {
        val round = 1.3f
        val size = 10f
        val x = left(middle, 0f)
        val inset = (size / 2 - round * 1.6f) * scale
        val path = Path().apply {
            moveTo(x - inset, (top + round) * scale)
            lineTo(x + inset, (top + round) * scale)
            lineTo(x, (top + size * 0.46f - round) * scale)
            close()
        }
        canvas.drawPath(path, paint(colors.primaryText).apply {
            style = Paint.Style.FILL_AND_STROKE
            strokeWidth = round * 2 * scale
            strokeJoin = Paint.Join.ROUND
        })
    }

    /** An icon in [color], or in its own colours. */
    fun icon(@DrawableRes id: Int, start: Float, top: Float, size: Float, color: Color?) {
        val place = rect(start, top, size, size)
        context.getDrawable(id)?.mutate()?.apply {
            if (color != null) setTint(color.toArgb())
            setBounds(place.left.roundToInt(), place.top.roundToInt(), place.right.roundToInt(), place.bottom.roundToInt())
            draw(canvas)
        }
    }

    /** iOS `WidgetEmojiTile`: an emoji, or [symbol], on a tint of its category's colour. */
    fun tile(emoji: String, @DrawableRes symbol: Int?, color: Color, start: Float, top: Float, size: Float, background: Boolean = true) {
        if (background) box(start, top, size, size, size * 0.32f, color.copy(alpha = if (color == colors.primaryText) 0.1f else 0.25f))
        if (symbol != null) {
            val drawn = size * 0.52f
            icon(symbol, start + (size - drawn) / 2, top + (size - drawn) / 2, drawn, color)
        } else {
            val text = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { textSize = size * (if (background) 0.54f else 0.8f) * scale; textAlign = Paint.Align.CENTER }
            val place = rect(start, top, size, size)
            canvas.drawText(emoji, place.centerX(), place.centerY() - (text.ascent() + text.descent()) / 2, text)
        }
    }

    fun lineHeight(size: Float) = size * textScale * LINE

    private fun textPaint(size: Float, weight: WidgetWeight, color: Color) = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        textSize = size * textScale * scale
        typeface = fonts[weight]
        this.color = color.toArgb()
    }

    fun textWidth(text: CharSequence, size: Float, weight: WidgetWeight) = Layout.getDesiredWidth(text, textPaint(size, weight, colors.primaryText)) / scale

    /**
     * One line of text, shrinking to [minScale] and then cut short to fit [width]. Returns the width it took. [atEnd]
     * puts it against the far side.
     */
    fun text(
        text: CharSequence, start: Float, top: Float, width: Float, size: Float, weight: WidgetWeight, color: Color,
        minScale: Float = 1f, atEnd: Boolean = false, spoken: Boolean = true,
    ): Float {
        if (spoken) say(text.toString())
        if (width <= 0) return 0f
        val paint = textPaint(size, weight, color)
        val room = width * scale
        val full = Layout.getDesiredWidth(text, paint)
        if (full > room) paint.textSize *= maxOf(minScale, room / full * 0.99f)
        val shown = TextUtils.ellipsize(text, paint, room, TextUtils.TruncateAt.END)
        val taken = minOf(ceil(Layout.getDesiredWidth(shown, paint)), ceil(room))
        val layout = StaticLayout.Builder.obtain(shown, 0, shown.length, paint, taken.toInt() + 1).setIncludePad(false).setMaxLines(1).build()
        val drawn = taken / scale
        canvas.save()
        canvas.translate(left(if (atEnd) start + width - drawn else start, drawn), top * scale + (lineHeight(size) * scale - layout.height) / 2)
        layout.draw(canvas)
        canvas.restore()
        return drawn
    }

    /** Several lines in the middle of the widget, for when there's nothing to show. */
    fun message(text: String, padding: Float, size: Float = 14f) {
        say(text)
        val paint = textPaint(size, WidgetWeight.Medium, colors.subtitleText)
        val room = ((width - padding * 2) * scale).toInt().coerceAtLeast(1)
        fun layout(lines: Int) = StaticLayout.Builder.obtain(text, 0, text.length, paint, room).setIncludePad(false)
            .setAlignment(Layout.Alignment.ALIGN_CENTER).setMaxLines(lines).setEllipsize(TextUtils.TruncateAt.END).build()
        val available = (height - padding) * scale
        while (layout(Int.MAX_VALUE).height > available && paint.textSize > 10 * scale) paint.textSize *= 0.94f
        val lines = (available / layout(1).height).toInt().coerceAtLeast(1)
        val drawn = layout(lines)
        canvas.save()
        canvas.translate(padding * scale, (height * scale - drawn.height) / 2)
        drawn.draw(canvas)
        canvas.restore()
    }

    /** Where [start] to [start] + [width] is on the widget, as shares of its width from the left. */
    fun across(start: Float, width: Float): Pair<Float, Float> = (left(start, width) / scale) to (left(start, width) / scale + width)

    private companion object {
        /** A line's height for its text size, as iOS sets its text styles. */
        const val LINE = 1.28f
    }
}
