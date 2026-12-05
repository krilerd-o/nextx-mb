package com.moai.nextt.mobile.widgets.paint

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.fonts.Font
import android.graphics.fonts.FontFamily
import android.graphics.fonts.FontStyle
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils

/**
 * The app's own type and icons for the home-screen widgets: GoogleSans with IBM Plex Sans Thai as
 * its fallback (the same pair Flutter uses on Home), and the Lucide icon font at the two weights the
 * app draws with. [open] gives a font file by its path inside the app's flutter_assets.
 */
class NxFonts(open: (String) -> Font.Builder) {
    private val latin = HashMap<Int, Font>()
    private val thai = HashMap<Int, Font>()
    private val faces = HashMap<Int, Typeface>()
    val latinOnly = HashMap<Int, Typeface>()
    val thaiOnly = HashMap<Int, Typeface>()
    val lucide300: Typeface
    val lucide500: Typeface

    init {
        val names = mapOf(400 to "Regular", 500 to "Medium", 600 to "SemiBold", 700 to "Bold")
        for ((w, n) in names) {
            val l = open("assets/fonts/GoogleSans-$n.ttf").setWeight(w).build()
            val t = open("assets/fonts/IBMPlexSansThai-$n.ttf").setWeight(w).build()
            latin[w] = l
            thai[w] = t
            faces[w] = Typeface.CustomFallbackBuilder(FontFamily.Builder(l).build())
                .addCustomFallback(FontFamily.Builder(t).build())
                .setSystemFallback("sans-serif")
                .setStyle(FontStyle(w, FontStyle.FONT_SLANT_UPRIGHT))
                .build()
            latinOnly[w] = Typeface.CustomFallbackBuilder(FontFamily.Builder(l).build()).build()
            thaiOnly[w] = Typeface.CustomFallbackBuilder(FontFamily.Builder(t).build()).build()
        }
        val lucide = "packages/lucide_icons_flutter/assets/build_font/LucideVariable-"
        lucide300 = Typeface.CustomFallbackBuilder(FontFamily.Builder(open("${lucide}w300.ttf").build()).build()).build()
        lucide500 = Typeface.CustomFallbackBuilder(FontFamily.Builder(open("${lucide}w500.ttf").build()).build()).build()
    }

    /** Flutter picks the nearest weight we ship: 800/900 → Bold, 300 → Regular. */
    fun weightOf(w: Int): Int = when {
        w >= 700 -> 700
        w >= 600 -> 600
        w >= 500 -> 500
        else -> 400
    }

    fun face(w: Int): Typeface = faces[weightOf(w)]!!
}

/** Colours of the app's light / dark theme (AppTheme + Home cards). */
class NxTheme(val dark: Boolean) {
    val scaffold = if (dark) 0xFF111114.toInt() else 0xFFF6F7FB.toInt()
    val card = if (dark) 0xFF1E1F28.toInt() else 0xFFFFFFFF.toInt()
    val onSurface = if (dark) 0xFFE7E7EA.toInt() else 0xFF1C1C1E.toInt()
    val onSurfaceVariant = if (dark) 0xFFA1A1AA.toInt() else 0xFF6B7280.toInt()
    val primary = if (dark) 0xFF5450E5.toInt() else 0xFF16137E.toInt()
    val onPrimary = Color.WHITE
    val error = if (dark) 0xFFF87171.toInt() else 0xFFB00020.toInt()
    val surface = if (dark) 0xFF111114.toInt() else 0xFFFFFFFF.toInt()
    val surfaceHighest = if (dark) 0xFF1E1F28.toInt() else 0xFFF6F7FB.toInt()
    val outlineVariant = if (dark) 0xFF2A2A31.toInt() else 0xFFE5E7EB.toInt()
    val chipBg = if (dark) 0xFF2A2B36.toInt() else 0xFFF2F2F7.toInt()
    val chipBorder = if (dark) 0xFF3A3B46.toInt() else 0xFFE2E2E8.toInt()
    val good = if (dark) 0xFF34C77B.toInt() else 0xFF0F9D58.toInt()
    val bad = if (dark) 0xFFF07171.toInt() else 0xFFD93B3B.toInt()
    val inverseSurface = if (dark) 0xFFE7E7EA.toInt() else 0xFF2F3036.toInt()
    val onInverseSurface = if (dark) 0xFF1C1C1E.toInt() else 0xFFF2F2F7.toInt()

    /** Series colours of the Home charts (chartSeries). */
    val series: IntArray = if (dark) {
        intArrayOf(0xFF3987E5.toInt(), 0xFFD95926.toInt(), 0xFF199E70.toInt(), 0xFFC98500.toInt(), 0xFFD55181.toInt(), 0xFF9085E9.toInt())
    } else {
        intArrayOf(0xFF2A78D6.toInt(), 0xFFEB6834.toInt(), 0xFF1BAF7A.toInt(), 0xFFEDA100.toInt(), 0xFFE87BA4.toInt(), 0xFF6250D6.toInt())
    }

    fun color(name: String?, fallback: Int = primary): Int = when (name) {
        null, "" -> fallback
        "primary" -> primary
        "error" -> error
        "muted" -> onSurfaceVariant
        "text" -> onSurface
        "good" -> good
        "bad" -> bad
        else -> if (name.startsWith("s") && name.length == 2 && name[1].isDigit()) series[(name[1] - '0') % series.size]
        else try { Color.parseColor(name) } catch (_: Exception) { fallback }
    }
}

fun alpha(c: Int, a: Float): Int = Color.argb((Color.alpha(c) * a).toInt().coerceIn(0, 255), Color.red(c), Color.green(c), Color.blue(c))
fun lerp(a: Int, b: Int, t: Float): Int = Color.argb(
    (Color.alpha(a) + (Color.alpha(b) - Color.alpha(a)) * t).toInt(),
    (Color.red(a) + (Color.red(b) - Color.red(a)) * t).toInt(),
    (Color.green(a) + (Color.green(b) - Color.green(a)) * t).toInt(),
    (Color.blue(a) + (Color.blue(b) - Color.blue(a)) * t).toInt(),
)

/** Opaque colour of [fg] laid over [bg] (the widget sits on the wallpaper, Home cards sit on the page). */
fun over(fg: Int, bg: Int): Int {
    val a = Color.alpha(fg) / 255f
    return Color.rgb(
        (Color.red(fg) * a + Color.red(bg) * (1 - a)).toInt(),
        (Color.green(fg) * a + Color.green(bg) * (1 - a)).toInt(),
        (Color.blue(fg) * a + Color.blue(bg) * (1 - a)).toInt(),
    )
}

/** Lucide glyphs the widgets use (codepoint, 500 = bold variant), named as the server sends them. */
object NxIcons {
    private val MAP = mapOf(
        "sun" to (57720 to false), "check_square" to (58713 to false), "warning_circle" to (57463 to false),
        "lightning" to (57780 to false), "history" to (57845 to false), "handshake" to (58816 to false),
        "headset" to (58813 to false), "chart_bar" to (58019 to false), "cake" to (58180 to false),
        "party" to (58179 to false), "calendar_blank" to (57443 to false), "sparkle" to (58386 to true),
        "clock" to (57479 to false), "check_circle" to (57894 to false), "caret_right" to (57455 to false),
        "caret_down" to (57453 to false), "caret_up" to (57456 to false), "trend_up" to (57745 to false),
        "users" to (57764 to false), "receipt" to (58796 to false), "buildings" to (58000 to false),
        "address_book" to (57500 to false), "note" to (58115 to false), "wrench" to (57777 to false),
        "cake_fill" to (58180 to true), "bug" to (57868 to false), "bookmark" to (57440 to false),
        "subtask" to (58376 to false), "list_checks" to (57808 to false), "refresh" to (57669 to false),
        // quick shortcuts (bold)
        "q_clock" to (57479 to true), "q_calendar_check" to (58039 to true), "q_circle_check" to (57894 to true),
        "q_chat" to (57622 to true), "q_calendar" to (57443 to true), "q_wrench" to (57777 to true),
        "q_mail" to (57615 to true), "q_bot" to (57787 to true), "q_chart" to (58019 to true),
        // chart headers
        "trophy" to (58227 to false), "target" to (57728 to false), "chart_line" to (58021 to false),
        "funnel" to (58464 to false), "timer" to (58116 to false), "megaphone" to (57451 to false),
        "gauge" to (57791 to false), "shield_check" to (57855 to false), "calendar_check" to (58039 to false),
        "kanban" to (57712 to false), "calendar_clock" to (58116 to false), "chart_pie" to (57451 to false),
        "q_mic" to (57624 to false),
    )

    fun glyph(name: String?): Pair<String, Boolean>? {
        val e = MAP[name ?: return null] ?: return null
        return String(Character.toChars(e.first)) to e.second
    }
}

/** Text styles of the app theme (size, weight); `null` height = the font's own line height. */
data class TStyle(val size: Float, val weight: Int, val color: Int, val height: Float? = null, val spacing: Float = 0f)

/** Drawing helpers in dp (the canvas is pre-scaled by the screen density). */
class NxPen(val c: Canvas, val f: NxFonts, val t: NxTheme) {
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)

    private fun hasThai(s: CharSequence): Boolean = s.any { it in '฀'..'๿' }

    private fun prep(s: TStyle): TextPaint {
        paint.typeface = f.face(s.weight)
        paint.textSize = s.size
        paint.color = s.color
        paint.letterSpacing = if (s.spacing == 0f) 0f else s.spacing / s.size
        paint.isFakeBoldText = false
        return paint
    }

    /** Flutter line box: ascent/descent of the fonts the line uses (Thai lines use the taller of both). */
    fun metrics(text: CharSequence, s: TStyle): Pair<Float, Float> {
        val w = f.weightOf(s.weight)
        val p = Paint().apply { textSize = s.size }
        // Each run gets the theme's even leading: (height·size − its own ascent+descent) split half above, half below.
        fun run(face: Typeface?): Pair<Float, Float> {
            p.typeface = face
            val a = -p.fontMetrics.ascent
            val d = p.fontMetrics.descent
            if (s.height == null) return a to d
            val extra = s.height * s.size - (a + d)
            return (a + extra / 2) to (d + extra / 2)
        }
        var (asc, desc) = run(f.latinOnly[w])
        if (hasThai(text)) {
            val (ta, td) = run(f.thaiOnly[w])
            asc = maxOf(asc, ta)
            desc = maxOf(desc, td)
        }
        return asc to desc
    }

    fun lineHeight(text: CharSequence, s: TStyle): Float = metrics(text, s).let { it.first + it.second }

    fun width(text: CharSequence, s: TStyle): Float = prep(s).measureText(text, 0, text.length)

    /** One line at [x],[top]; ellipsised to [maxW]. Returns the line height. */
    fun text(text: CharSequence, x: Float, top: Float, s: TStyle, maxW: Float = Float.MAX_VALUE, align: Paint.Align = Paint.Align.LEFT): Float {
        val p = prep(s)
        // Flutter lays the line out first and only ellipsises a real overflow (sub-pixel slack allowed)
        val shown = if (maxW < Float.MAX_VALUE / 2 && p.measureText(text, 0, text.length) > maxW + 1.5f) TextUtils.ellipsize(text, p, maxW, TextUtils.TruncateAt.END) else text
        val (asc, desc) = metrics(text, s)
        p.textAlign = align
        c.drawText(shown, 0, shown.length, x, top + asc, p)
        p.textAlign = Paint.Align.LEFT
        return asc + desc
    }

    /** Wrapped text (Thai line breaking), at most [maxLines]; returns the height drawn. */
    fun para(text: CharSequence, x: Float, top: Float, s: TStyle, maxW: Float, maxLines: Int, align: Layout.Alignment = Layout.Alignment.ALIGN_NORMAL, draw: Boolean = true): Float {
        val p = prep(s)
        val w = maxW.coerceAtLeast(1f).toInt()
        val (asc, desc) = metrics(text, s)
        val line = asc + desc
        val b = StaticLayout.Builder.obtain(text, 0, text.length, TextPaint(p), w)
            .setAlignment(align)
            .setIncludePad(false)
            .setMaxLines(maxLines)
            .setEllipsize(TextUtils.TruncateAt.END)
            .setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
        val l0 = b.build()
        if (l0.lineCount == 0) return 0f
        // our line box = Flutter's; StaticLayout's natural line height comes from the primary font
        val natural = (l0.getLineBottom(0) - l0.getLineTop(0)).toFloat()
        val layout = StaticLayout.Builder.obtain(text, 0, text.length, TextPaint(p), w)
            .setAlignment(align).setIncludePad(false).setMaxLines(maxLines)
            .setEllipsize(TextUtils.TruncateAt.END).setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
            .setLineSpacing(line - natural, 1f).build()
        val lines = layout.lineCount
        if (draw) {
            c.save()
            // first baseline at top + asc, like the single-line case
            c.translate(x, top + asc - layout.getLineBaseline(0))
            layout.draw(c)
            c.restore()
        }
        return line * lines
    }

    fun lines(text: CharSequence, s: TStyle, maxW: Float, maxLines: Int): Int {
        val p = prep(s)
        return StaticLayout.Builder.obtain(text, 0, text.length, TextPaint(p), maxW.coerceAtLeast(1f).toInt())
            .setIncludePad(false).setMaxLines(maxLines).build().lineCount
    }

    /** A Lucide icon in a [size]×[size] box at [x],[top] (Flutter's Icon box). */
    fun icon(name: String?, x: Float, top: Float, size: Float, color: Int, shader: Shader? = null) {
        val (g, bold) = NxIcons.glyph(name) ?: return
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.typeface = if (bold) f.lucide500 else f.lucide300
        p.textSize = size
        p.color = color
        p.shader = shader
        val fm = p.fontMetrics
        val asc = -fm.ascent
        val desc = fm.descent
        val base = top + size * asc / (asc + desc)
        val w = p.measureText(g)
        c.drawText(g, x + (size - w) / 2, base, p)
    }

    fun rrect(r: RectF, radius: Float, color: Int) {
        fill.shader = null
        fill.style = Paint.Style.FILL
        fill.color = color
        c.drawRoundRect(r, radius, radius, fill)
    }

    fun stroke(r: RectF, radius: Float, color: Int, width: Float) {
        fill.shader = null
        fill.style = Paint.Style.STROKE
        fill.strokeWidth = width
        fill.color = color
        val h = width / 2
        c.drawRoundRect(RectF(r.left + h, r.top + h, r.right - h, r.bottom - h), radius - h, radius - h, fill)
        fill.style = Paint.Style.FILL
    }

    fun circle(cx: Float, cy: Float, r: Float, color: Int, shader: Shader? = null) {
        fill.style = Paint.Style.FILL
        fill.color = color
        fill.shader = shader
        c.drawCircle(cx, cy, r, fill)
        fill.shader = null
    }

    fun gradient(r: RectF, radius: Float, x0: Float, y0: Float, x1: Float, y1: Float, from: Int, to: Int) {
        fill.style = Paint.Style.FILL
        fill.color = Color.BLACK
        fill.shader = LinearGradient(x0, y0, x1, y1, from, to, Shader.TileMode.CLAMP)
        c.drawRoundRect(r, radius, radius, fill)
        fill.shader = null
    }

    fun line(x0: Float, y0: Float, x1: Float, y1: Float, color: Int, width: Float) {
        fill.shader = null
        fill.style = Paint.Style.STROKE
        fill.strokeWidth = width
        fill.color = color
        c.drawLine(x0, y0, x1, y1, fill)
        fill.style = Paint.Style.FILL
    }

    fun paint(): Paint = Paint(Paint.ANTI_ALIAS_FLAG)

    // ── the app's text theme (AppTheme merged with Material 3 geometry: heights, letter spacing) ──
    fun titleMedium(color: Int = t.onSurface, w: Int = 600) = TStyle(16f, w, color, 1.5f, 0.15f)
    fun titleSmall(color: Int = t.onSurface, w: Int = 500) = TStyle(14f, w, color, 1.43f, 0.1f)
    fun labelLarge(color: Int = t.onSurface, w: Int = 600) = TStyle(16f, w, color, 1.43f, 0.1f)
    fun labelMedium(color: Int = t.onSurface, w: Int = 500) = TStyle(12f, w, color, 1.33f, 0.5f)
    fun labelSmall(color: Int = t.onSurface, w: Int = 500) = TStyle(11f, w, color, 1.45f, 0.5f)
    fun bodySmall(color: Int = t.onSurface, w: Int = 400) = TStyle(13f, w, color, 1.33f, 0.4f)
    fun bodyMedium(color: Int = t.onSurface, w: Int = 400, h: Float = 1.35f) = TStyle(15f, w, color, h, 0.25f)
    fun bodyLarge(color: Int = t.onSurface, w: Int = 400) = TStyle(16f, w, color, 1.35f, 0.5f)
    fun headlineSmall(color: Int = t.onSurface, w: Int = 400, spacing: Float = 0f) = TStyle(24f, w, color, 1.33f, spacing)
    /** A bare TextStyle: inherits the page's DefaultTextStyle (bodyMedium: height 1.35, spacing 0.25). */
    fun plain(size: Float, w: Int, color: Int, h: Float = 1.35f, spacing: Float = 0.25f) = TStyle(size, w, color, h, spacing)
}
