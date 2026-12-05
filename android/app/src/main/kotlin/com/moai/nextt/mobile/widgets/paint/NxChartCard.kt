package com.moai.nextt.mobile.widgets.paint

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/**
 * A Home chart card (HomeChartCard): header, period pill and the chart body, drawn from the
 * server's `view` = `{chart:'won'|'ring'|'semi'|'columns'|'line'|'stack'|'bars'|'donut'|'leave'|'empty',
 * icon, color, title, pill, caret, half, data:{…}}`.
 */
class NxChartCard(private val fonts: NxFonts, private val theme: NxTheme) {
    private lateinit var p: NxPen
    private val hots = ArrayList<NxHot>()

    fun draw(view: JSONObject, wDp: Float, hDp: Float, scale: Float): NxDrawn {
        val bmp = Bitmap.createBitmap((wDp * scale).toInt().coerceAtLeast(1), (hDp * scale).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        c.scale(scale, scale)
        p = NxPen(c, fonts, theme)
        hots.clear()
        NxCardPainter(fonts, theme).also { it.attach(p) }.cardFill(RectF(0f, 0f, wDp, hDp), 24f)
        val x = 14f
        val w = wDp - 28f
        var y = 12f
        // header: 28 icon circle + titleSmall w700
        val col = theme.color(view.optString("color"), theme.primary)
        p.circle(x + 14f, y + 14f, 14f, alpha(col, 0.14f))
        p.icon(view.optString("icon", "chart_bar"), x + 6.5f, y + 6.5f, 15f, col)
        val ts = p.titleSmall(w = 700)
        val title = view.optString("title")
        p.text(title, x + 36f, y + (28f - p.lineHeight(title, ts)) / 2, ts, w - 36f)
        y += 28f + 6f
        // period pill
        val pill = view.optString("pill")
        if (pill.isNotBlank()) {
            val ps = p.plain(12f, 600, theme.onSurfaceVariant)
            val caret = view.optBoolean("caret", false)
            val tw = min(p.width(pill, ps), w - 18f - if (caret) 14f else 0f)
            val ph = p.lineHeight(pill, ps) + 6f
            val pw = tw + 18f + if (caret) 14f else 0f
            val r = RectF(x, y, x + pw, y + ph)
            // surfaceContainerHighest at 70 % on the card: practically the card itself
            p.rrect(r, 99f, alpha(theme.surfaceHighest, if (theme.dark) 0.7f else 0f))
            p.text(pill, x + 9f, y + 3f, ps, tw)
            if (caret) p.icon("caret_down", x + 9f + tw + 2f, y + (ph - 12f) / 2, 12f, theme.onSurfaceVariant)
            hots.add(NxHot(RectF(r.left - 4f, r.top - 6f, r.right + 8f, r.bottom + 6f), "configure"))
            y += ph
        }
        y += 8f
        val body = RectF(x, y, x + w, hDp - 12f)
        val half = view.optBoolean("half", wDp < 300f)
        val d = view.optJSONObject("data") ?: JSONObject()
        c.save()
        c.clipRect(4f, body.top - 2f, wDp - 4f, hDp - 4f)
        when (view.optString("chart")) {
            "won" -> won(d, body, half)
            "ring" -> ring(d, body, half, false)
            "semi" -> ring(d, body, half, true)
            "columns" -> columns(d, body)
            "line" -> line(d, body)
            "stack" -> stack(d, body)
            "bars" -> bars(d, body)
            "donut" -> donut(d, body, half)
            "leave" -> leave(d, body)
            else -> empty(d.optString("text", view.optString("empty_text")), body)
        }
        c.restore()
        return NxDrawn(bmp, hots.toList())
    }

    private fun vals(a: JSONArray?): DoubleArray = DoubleArray(a?.length() ?: 0) { a!!.optDouble(it, 0.0) }
    private fun strs(a: JSONArray?): List<String> = List(a?.length() ?: 0) { a!!.optString(it) }
    private val muted get() = theme.onSurfaceVariant

    // _Empty: chart icon + text, centred.
    private fun empty(text: String, r: RectF) {
        val s = p.plain(12.5f, 400, muted)
        val th = p.para(text, 0f, 0f, s, r.width(), 3, android.text.Layout.Alignment.ALIGN_CENTER, draw = false)
        val total = 26f + 6f + th
        var y = r.top + (r.height() - total) / 2
        p.icon("chart_bar", r.centerX() - 13f, y, 26f, alpha(muted, 0.45f))
        y += 32f
        p.para(text, r.left, y, s, r.width(), 3, android.text.Layout.Alignment.ALIGN_CENTER)
    }

    // ── chart_won ──
    private fun won(d: JSONObject, r: RectF, half: Boolean) {
        var y = r.top
        val amount = d.optString("amount_text")
        val hs = p.headlineSmall(w = 800, spacing = -0.5f)
        val aw = p.width(amount, hs)
        if (aw > r.width()) {
            // FittedBox(scaleDown)
            val k = r.width() / aw
            p.c.save(); p.c.scale(k, k, r.left, y)
            p.text(amount, r.left, y, hs); p.c.restore()
            y += p.lineHeight(amount, hs) * k
        } else {
            y += p.text(amount, r.left, y, hs)
        }
        y += 4f
        var x = r.left
        val chipH: Float
        if (d.has("delta") && !d.isNull("delta")) {
            val delta = d.optDouble("delta")
            val up = delta >= 0
            val col = if (up) theme.good else theme.bad
            val txt = "${if (up) "+" else "−"}${abs(delta).roundToInt()}%"
            val s = p.plain(11.5f, 700, col)
            val tw = p.width(txt, s)
            val lh = max(p.lineHeight(txt, s), 13f)
            chipH = lh + 4f
            val cw = 7f + 13f + 3f + tw + 7f
            p.rrect(RectF(x, y, x + cw, y + chipH), 99f, alpha(col, 0.12f))
            if (up) {
                p.icon("trend_up", x + 7f, y + (chipH - 13f) / 2, 13f, col)
            } else {
                p.c.save(); p.c.scale(1f, -1f, x + 13.5f, y + chipH / 2)
                p.icon("trend_up", x + 7f, y + (chipH - 13f) / 2, 13f, col); p.c.restore()
            }
            p.text(txt, x + 23f, y + (chipH - p.lineHeight(txt, s)) / 2, s)
            x += cw + 6f
        } else chipH = 16.2f
        val ms = p.plain(12f, 400, muted)
        val count = d.optString("count_text")
        p.text(count, x, y + (chipH - p.lineHeight(count, ms)) / 2, ms)
        x += p.width(count, ms) + 6f
        val cmp = d.optString("compare_text")
        if (!half && cmp.isNotBlank() && d.has("delta") && !d.isNull("delta")) p.text(cmp, x, y + (chipH - p.lineHeight(cmp, ms)) / 2, ms)
        val spark = vals(d.optJSONArray("spark"))
        if (spark.size >= 2 && spark.any { it > 0 }) {
            // the Spacer shrinks on a small widget: the line only takes the room left under the chips
            val room = r.bottom - (y + chipH + 6f)
            val sh = min(if (half) 38f else 64f, room)
            if (sh >= 18f) sparkline(spark, RectF(r.left, r.bottom - sh, r.right, r.bottom), theme.series[2])
        } else if (d.optDouble("amount", 0.0) == 0.0) {
            val e = d.optString("empty_text")
            if (e.isNotBlank()) p.text(e, r.left, r.bottom - p.lineHeight(e, ms), ms, r.width())
        }
    }

    /** fl_chart curved line (smoothness 0.35, no overshoot) through [pts]. */
    private fun curve(pts: List<Pair<Float, Float>>): Path {
        val path = Path()
        if (pts.isEmpty()) return path
        path.moveTo(pts[0].first, pts[0].second)
        val sm = 0.35f
        var tmp = Pair(0f, 0f)
        for (i in 1 until pts.size) {
            val p0 = pts[i - 1]
            val p1 = pts[i]
            val p2 = pts.getOrElse(i + 1) { p1 }
            val c1 = Pair(p0.first + tmp.first, p0.second + tmp.second)
            var tx = (p2.first - p0.first) / 2 * sm
            var ty = (p2.second - p0.second) / 2 * sm
            // preventCurveOverShooting: flat tangent at a local peak / valley
            if ((p1.second >= p0.second && p1.second >= p2.second) || (p1.second <= p0.second && p1.second <= p2.second)) ty = 0f
            tmp = Pair(tx, ty)
            val c2 = Pair(p1.first - tx, p1.second - ty)
            path.cubicTo(c1.first, c1.second, c2.first, c2.second, p1.first, p1.second)
            tx = 0f
        }
        return path
    }

    private fun sparkline(v: DoubleArray, r: RectF, col: Int) {
        val maxY = (v.maxOrNull() ?: 0.0).let { if (it <= 0) 1.0 else it * 1.1 }
        val pts = v.indices.map { i -> Pair(r.left + r.width() * i / (v.size - 1), (r.bottom - r.height() * (v[i] / maxY)).toFloat()) }
        val path = curve(pts)
        val fill = Path(path).apply { lineTo(r.right, r.bottom); lineTo(r.left, r.bottom); close() }
        val pf = p.paint().apply { shader = LinearGradient(0f, r.top, 0f, r.bottom, alpha(col, 0.28f), alpha(col, 0f), Shader.TileMode.CLAMP) }
        p.c.drawPath(fill, pf)
        val ps = p.paint().apply { style = Paint.Style.STROKE; strokeWidth = 2f; color = col; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
        p.c.drawPath(path, ps)
    }

    // ── winrate / SLA (ring), lead conversion (semi ring) ──
    private fun ring(d: JSONObject, r: RectF, half: Boolean, semi: Boolean) {
        if (d.isNull("rate") || !d.has("rate")) return empty(d.optString("empty_text"), r)
        val rate = d.optDouble("rate").coerceIn(0.0, 1.0)
        val col = theme.series[if (semi) 2 else 0]
        val legends = listOf(Triple(col, d.optString("a_label"), d.optString("a")), Triple(theme.outlineVariant, d.optString("b_label"), d.optString("b")))
        val ls = p.plain(12f, 400, muted)
        fun legendW(l: Triple<Int, String, String>) = 8f + 5f + p.width("${l.second} ${l.third}", ls)
        fun legend(l: Triple<Int, String, String>, x: Float, y: Float, maxW: Float) {
            val lh = p.lineHeight(l.second, ls)
            p.circle(x + 4f, y + lh / 2, 4f, l.first)
            p.text("${l.second} ${l.third}", x + 13f, y, ls, maxW - 13f)
        }
        val ringBox: RectF
        if (half) {
            val lh = 16.2f
            val total = legendW(legends[0]) + 10f + legendW(legends[1])
            if (total <= r.width()) {
                ringBox = RectF(r.left, r.top, r.right, r.bottom - lh - 6f)
                var lx = r.centerX() - total / 2
                val ly = r.bottom - lh
                legend(legends[0], lx, ly, r.width())
                lx += legendW(legends[0]) + 10f
                legend(legends[1], lx, ly, r.right - lx)
            } else {
                // Wrap: one legend per line (runSpacing 2), each centred
                ringBox = RectF(r.left, r.top, r.right, r.bottom - lh * 2 - 2f - 6f)
                var ly = r.bottom - lh * 2 - 2f
                for (l in legends) {
                    val lw = min(legendW(l), r.width())
                    legend(l, r.centerX() - lw / 2, ly, r.width())
                    ly += lh + 2f
                }
            }
        } else {
            val cw = (r.width() - 12f) / 2
            ringBox = RectF(r.left, r.top, r.left + cw, r.bottom)
            val lx = r.left + cw + 12f
            val total = 2 * (16.2f + 8f)
            var ly = r.centerY() - total / 2 + 4f
            for (l in legends) { legend(l, lx, ly, cw); ly += 16.2f + 8f }
        }
        val side = min(ringBox.width(), if (semi) ringBox.height() * 2 else ringBox.height())
        val bw = side
        val bh = if (semi) side / 2 + 8f else side
        val bx = ringBox.centerX() - bw / 2
        val by = ringBox.centerY() - bh / 2
        val stroke = max(8f, bw * 0.1f)
        val rad = bw / 2 - stroke / 2
        val cx = bx + bw / 2
        val cy = if (semi) by + bw / 2 else by + bh / 2
        val oval = RectF(cx - rad, cy - rad, cx + rad, cy + rad)
        val pa = p.paint().apply { style = Paint.Style.STROKE; strokeWidth = stroke; strokeCap = Paint.Cap.ROUND }
        val start = if (semi) 180f else -90f
        val sweep = if (semi) 180f else 360f
        pa.color = theme.surfaceHighest
        p.c.drawArc(oval, start, sweep, false, pa)
        if (rate > 0) { pa.color = col; p.c.drawArc(oval, start, (sweep * rate).toFloat(), false, pa) }
        val txt = "${(rate * 100).roundToInt()}%"
        val s = TStyle(if (half) 18f else 22f, 800, theme.onSurface, 1.27f, 0f)
        val th = p.lineHeight(txt, s)
        val ty = if (semi) by + (bh - th) / 2 * 1.9f else by + (bh - th) / 2
        p.text(txt, cx, ty, s, align = Paint.Align.CENTER)
    }

    // ── chart_sales_trend: ColumnsChart ──
    private fun columns(d: JSONObject, r: RectF) {
        val labels = strs(d.optJSONArray("labels"))
        val values = vals(d.optJSONArray("values"))
        val n = min(labels.size, values.size)
        if (n == 0 || values.all { it <= 0 }) return empty(d.optString("empty_text"), r)
        val maxV = values.take(n).maxOrNull() ?: 0.0
        var sel = n - 1
        for (i in n - 1 downTo 0) if (values[i] > 0) { sel = i; break }
        val base = theme.series[0]
        val top = lerp(base, Color.WHITE, if (theme.dark) 0.25f else 0.35f)
        val step = ceil(n / 7.0).toInt().coerceIn(1, 99)
        val labelH = 18f
        val tipH = 26f
        val gap = if (n > 8) 6f else 10f
        val colW = ((r.width() - gap * (n - 1)) / n).coerceIn(4f, 34f)
        val barArea = max(0f, r.height() - labelH - tipH)
        val usedW = colW * n + gap * (n - 1)
        val left = r.left + (r.width() - usedW) / 2
        val barsTop = r.top + tipH
        for (i in 0 until n) {
            val cx = left + i * (colW + gap)
            p.rrect(RectF(cx, barsTop, cx + colW, barsTop + barArea), colW / 2, alpha(theme.onSurface, if (theme.dark) 0.06f else 0.045f))
            val h = if (maxV <= 0) 0f else max(if (values[i] > 0) colW * 0.6f else 0f, (barArea * values[i] / maxV).toFloat())
            if (h > 0) {
                val br = RectF(cx, barsTop + barArea - h, cx + colW, barsTop + barArea)
                if (i == sel) {
                    val sp = p.paint().apply { color = alpha(base, 0.35f); setShadowLayer(5f, 0f, 4f, alpha(base, 0.35f)) }
                    p.c.drawRoundRect(br, colW / 2, colW / 2, sp)
                    p.gradient(br, colW / 2, 0f, br.top, 0f, br.bottom, top, base)
                } else {
                    p.rrect(br, colW / 2, alpha(base, if (theme.dark) 0.32f else 0.22f))
                }
            }
            if (i % step == 0 || i == sel) {
                val ls = p.plain(10f, if (i == sel) 700 else 500, if (i == sel) theme.onSurface else muted)
                p.text(labels[i], cx + colW / 2, barsTop + barArea + 4f, ls, align = Paint.Align.CENTER)
            }
        }
        // tooltip pill over the selected column
        val tip = d.optJSONArray("tips")?.optString(sel) ?: ""
        if (tip.isNotBlank()) {
            val selH = if (maxV <= 0) 0f else (barArea * values[sel] / maxV).toFloat()
            val ts = p.plain(11.5f, 700, theme.onInverseSurface)
            val tw = p.width(tip, ts) + 18f
            val th = p.lineHeight(tip, ts) + 8f
            val center = left + sel * (colW + gap) + colW / 2
            var tx = center - tw / 2
            tx = tx.coerceIn(r.left, r.right - tw)
            val ty = r.top + max(0f, tipH + barArea - selH - tipH - 4f) + (tipH - th) / 2
            val tr = RectF(tx, ty, tx + tw, ty + th)
            val sp = p.paint().apply { color = theme.inverseSurface; setShadowLayer(4f, 0f, 3f, alpha(Color.BLACK, 0.18f)) }
            p.c.drawRoundRect(tr, 99f, 99f, sp)
            p.text(tip, tx + 9f, ty + 4f, ts)
        }
    }

    /** fl_chart's "efficient" grid interval: about one line per 40 px, rounded to 1/2/5×10ⁿ. */
    private fun interval(viewSize: Float, diff: Double): Double {
        if (diff <= 0) return 1.0
        val count = max(1, ((viewSize - 4f) / 40f).toInt())
        val accurate = diff / count
        if (count <= 2) return accurate
        val mag = 10.0.pow(floor(log10(accurate)))
        val n = accurate / mag
        val nice = when {
            n <= 1 -> 1.0
            n <= 2 -> 2.0
            n <= 2.5 && mag >= 10 -> 2.5
            n <= 5 -> 5.0
            else -> 10.0
        }
        return nice * mag
    }

    /** _Legend: a Wrap (spacing 12) centred by its Column. */
    private fun legendRow(names: List<String>, colors: List<Int>, r: RectF): Float {
        val s = p.plain(11.5f, 400, muted)
        val lh = 15.5f
        val widths = names.map { 10f + 5f + p.width(it, s) }
        // split into lines
        val lines = ArrayList<List<Int>>()
        var cur = ArrayList<Int>()
        var used = 0f
        for (i in names.indices) {
            val add = widths[i] + if (cur.isEmpty()) 0f else 12f
            if (cur.isNotEmpty() && used + add > r.width()) { lines.add(cur); cur = ArrayList(); used = 0f }
            used += widths[i] + if (cur.isEmpty()) 0f else 12f
            cur.add(i)
        }
        if (cur.isNotEmpty()) lines.add(cur)
        var y = r.top
        for (line in lines) {
            val lw = line.sumOf { widths[it].toDouble() }.toFloat() + 12f * (line.size - 1)
            var x = r.centerX() - lw / 2
            for (i in line) {
                p.rrect(RectF(x, y + lh / 2 - 1.5f, x + 10f, y + lh / 2 + 1.5f), 2f, colors[i % colors.size])
                p.text(names[i], x + 15f, y, s)
                x += widths[i] + 12f
            }
            y += lh + 2f
        }
        return y - 2f - r.top
    }

    private fun yAxis(area: RectF, labelsLeft: Float, maxY: Double, reserved: Float, fmt: (Double) -> String, onlyInts: Boolean) {
        val iv = interval(area.height(), maxY)
        var v = 0.0
        val s = p.plain(10f, 400, muted)
        while (v <= maxY + 1e-9) {
            val y = (area.bottom - area.height() * (v / maxY)).toFloat()
            val isMax = abs(v - maxY) < 1e-6
            if (isMax) break
            p.line(area.left, y, area.right, y, alpha(theme.outlineVariant, 0.35f), 1f)
            if (!onlyInts || abs(v - v.roundToInt()) < 1e-9) {
                val t = fmt(v)
                p.text(t, labelsLeft, y - p.lineHeight(t, s) / 2, s)
            }
            v += iv
        }
    }

    // ── chart_work: two curved lines ──
    private fun line(d: JSONObject, r: RectF) {
        val labels = strs(d.optJSONArray("labels"))
        val series = d.optJSONArray("series") ?: JSONArray()
        val names = (0 until series.length()).map { series.optJSONObject(it).optString("name") }
        val data = (0 until series.length()).map { vals(series.optJSONObject(it).optJSONArray("values")) }
        if (labels.isEmpty() || data.all { s -> s.all { it <= 0 } }) return empty(d.optString("empty_text"), r)
        val colors = theme.series.toList()
        var top = r.top
        if (names.size > 1) top += legendRow(names, colors, r) + 6f
        val maxRaw = data.flatMap { it.toList() }.maxOrNull() ?: 0.0
        val maxY = if (maxRaw <= 0) 1.0 else maxRaw * 1.15
        val area = RectF(r.left + 40f, top, r.right, r.bottom - 20f)
        yAxis(area, r.left, maxY, 40f, { chartCompact(it) }, false)
        val n = labels.size
        val step = ceil(n / 6.0).toInt().coerceIn(1, 99)
        val ls = p.plain(10f, 400, muted)
        fun xOf(i: Int) = if (n == 1) area.centerX() else area.left + area.width() * i / (n - 1)
        for (i in 0 until n) if (i % step == 0) p.text(labels[i], xOf(i), area.bottom + 4f, ls, align = Paint.Align.CENTER)
        for ((si, v) in data.withIndex()) {
            val col = colors[si % colors.size]
            val pts = (0 until min(n, v.size)).map { i -> Pair(xOf(i), (area.bottom - area.height() * (v[i] / maxY)).toFloat()) }
            val path = curve(pts)
            if (names.size == 1) {
                val fill = Path(path).apply { lineTo(pts.last().first, area.bottom); lineTo(pts.first().first, area.bottom); close() }
                p.c.drawPath(fill, p.paint().apply { shader = LinearGradient(0f, area.top, 0f, area.bottom, alpha(col, 0.25f), alpha(col, 0f), Shader.TileMode.CLAMP) })
            }
            p.c.drawPath(path, p.paint().apply { style = Paint.Style.STROKE; strokeWidth = 2f; color = col; strokeCap = Paint.Cap.ROUND })
            if (n <= 8) for (pt in pts) {
                p.circle(pt.first, pt.second, 4f, theme.surface)
                p.circle(pt.first, pt.second, 3f, col)
            }
        }
    }

    // ── chart_activity: stacked columns ──
    private fun stack(d: JSONObject, r: RectF) {
        val labels = strs(d.optJSONArray("labels"))
        val series = d.optJSONArray("series") ?: JSONArray()
        val names = (0 until series.length()).map { series.optJSONObject(it).optString("name") }
        val data = (0 until series.length()).map { vals(series.optJSONObject(it).optJSONArray("values")) }
        if (labels.isEmpty() || data.all { s -> s.all { it <= 0 } }) return empty(d.optString("empty_text"), r)
        val colors = listOf(theme.good, theme.bad, theme.series[0])
        val top = r.top + legendRow(names, colors, r) + 6f
        val n = labels.size
        val totals = (0 until n).map { i -> data.sumOf { it.getOrElse(i) { 0.0 } } }
        val maxRaw = totals.maxOrNull() ?: 0.0
        val maxY = if (maxRaw <= 0) 1.0 else maxRaw * 1.15
        val area = RectF(r.left + 28f, top, r.right, r.bottom - 20f)
        yAxis(area, r.left, maxY, 28f, { it.roundToInt().toString() }, true)
        val step = ceil(n / 7.0).toInt().coerceIn(1, 99)
        val barW = if (n > 20) 5f else if (n > 10) 8f else 14f
        val ls = p.plain(10f, 400, muted)
        // spaceAround
        val space = (area.width() - barW * n) / n
        for (i in 0 until n) {
            val cx = area.left + space / 2 + i * (barW + space) + barW / 2
            var acc = 0.0
            val tot = totals[i]
            if (tot > 0) {
                p.c.save()
                val full = RectF(cx - barW / 2, (area.bottom - area.height() * (tot / maxY)).toFloat(), cx + barW / 2, area.bottom)
                val clip = Path().apply { addRoundRect(full, floatArrayOf(barW / 2, barW / 2, barW / 2, barW / 2, 0f, 0f, 0f, 0f), Path.Direction.CW) }
                p.c.clipPath(clip)
                for ((si, s) in data.withIndex()) {
                    val v = s.getOrElse(i) { 0.0 }
                    if (v <= 0) continue
                    val y0 = (area.bottom - area.height() * (acc / maxY)).toFloat()
                    val y1 = (area.bottom - area.height() * ((acc + v) / maxY)).toFloat()
                    p.c.drawRect(cx - barW / 2, y1, cx + barW / 2, y0, p.paint().apply { color = colors[si % colors.size] })
                    if (acc > 0) p.line(cx - barW / 2, y0, cx + barW / 2, y0, theme.surface, 1f)
                    acc += v
                }
                p.c.restore()
            }
            if (i % step == 0) p.text(labels[i], cx, area.bottom + 4f, ls, align = Paint.Align.CENTER)
        }
    }

    // ── pipeline / closing / activity by type: horizontal bars ──
    private fun bars(d: JSONObject, r: RectF) {
        val rows = d.optJSONArray("rows") ?: JSONArray()
        if (rows.length() == 0) return empty(d.optString("empty_text"), r)
        val amount = d.optBoolean("amount", false)
        val firstBad = d.optBoolean("first_bad", false)
        val base = theme.series[if (amount && !firstBad) 5 else 0]
        val shown = min(6, rows.length())
        var maxV = 0.0
        for (i in 0 until rows.length()) maxV = max(maxV, rows.optJSONObject(i).optDouble("value", 0.0))
        val rowH = 16.2f
        val space = (r.height() - rowH * shown) / (shown + 1)
        val ls = p.plain(12f, 400, muted)
        val vs = p.plain(11.5f, 600, theme.onSurface)
        val valW = if (amount) 76f else 34f
        for (i in 0 until shown) {
            val o = rows.optJSONObject(i)
            val y = r.top + space * (i + 1) + rowH * i
            p.text(o.optString("label"), r.left, y + (rowH - p.lineHeight(o.optString("label"), ls)) / 2, ls, 84f)
            val barMax = r.width() - 84f - 8f - valW
            val v = o.optDouble("value", 0.0)
            val bw = max(if (v > 0) 4f else 0f, (barMax * (if (maxV <= 0) 0.0 else v / maxV)).toFloat())
            if (bw > 0) {
                val br = RectF(r.left + 84f, y + (rowH - 14f) / 2, r.left + 84f + bw, y + (rowH + 14f) / 2)
                val col = if (firstBad && i == 0) theme.bad else alpha(base, 1f - i * 0.1f)
                val path = Path().apply { addRoundRect(br, floatArrayOf(0f, 0f, 4f, 4f, 4f, 4f, 0f, 0f), Path.Direction.CW) }
                p.c.drawPath(path, p.paint().apply { color = col })
            }
            val t = o.optString("text")
            p.text(t, r.right, y + (rowH - p.lineHeight(t, vs)) / 2, vs, valW, Paint.Align.RIGHT)
        }
    }

    // ── quotes / lead source / case status: donut + legend ──
    private fun donut(d: JSONObject, r: RectF, half: Boolean) {
        val slices = d.optJSONArray("slices") ?: JSONArray()
        val values = (0 until slices.length()).map { slices.optJSONObject(it).optDouble("value", 0.0) }
        val total = values.sum()
        if (total <= 0) return empty(d.optString("empty_text"), r)
        val colors = theme.series
        val dw: Float
        val lx: Float
        if (half) { dw = (r.width() - 8f) * 5 / 11; lx = r.left + dw + 8f } else { dw = (r.width() - 14f) * 4 / 9; lx = r.left + dw + 14f }
        val side = min(dw, r.height())
        val cx = r.left + dw / 2
        val cy = r.centerY()
        val inner = side * 0.3f
        val outer = inner + side * 0.17f
        val mid = (inner + outer) / 2
        val pa = p.paint().apply { style = Paint.Style.STROKE; strokeWidth = outer - inner }
        val oval = RectF(cx - mid, cy - mid, cx + mid, cy + mid)
        var start = -90f
        val gapDeg = Math.toDegrees((2.0 / mid)).toFloat()
        for ((i, v) in values.withIndex()) {
            if (v <= 0) continue
            val sweep = (360.0 * v / total).toFloat()
            pa.color = colors[i % colors.size]
            p.c.drawArc(oval, start + gapDeg / 2, max(0.5f, sweep - gapDeg), false, pa)
            start += sweep
        }
        val ts = TStyle(if (half) 15f else 18f, 800, theme.onSurface, 1.5f, 0.15f)
        val tt = d.optString("total_text", total.roundToInt().toString())
        val sub = if (half) "" else d.optString("total_label")
        val ss = p.plain(10.5f, 400, muted)
        val th = p.lineHeight(tt, ts) + if (sub.isBlank()) 0f else p.lineHeight(sub, ss)
        var ty = cy - th / 2
        ty += p.text(tt, cx, ty, ts, align = Paint.Align.CENTER)
        if (sub.isNotBlank()) p.text(sub, cx, ty, ss, side * 0.5f, Paint.Align.CENTER)
        // legend
        val lw = r.right - lx
        val n = if (half) min(3, values.size) else values.size
        val ls = p.plain(11.5f, 400, muted)
        val vs = p.plain(11.5f, 600, theme.onSurface)
        val rowH = 15.5f + 3f
        val more = if (half && values.size > 3) d.optString("more_text") else ""
        val ms = p.plain(11f, 400, muted)
        val totalH = rowH * n + if (more.isNotBlank()) p.lineHeight(more, ms) else 0f
        var y = r.centerY() - totalH / 2
        for (i in 0 until n) {
            val o = slices.optJSONObject(i)
            val yy = y + 1.5f
            p.rrect(RectF(lx, yy + 15.5f / 2 - 4f, lx + 8f, yy + 15.5f / 2 + 4f), 2f, colors[i % colors.size])
            val v = o.optString("text", values[i].roundToInt().toString())
            val vw = p.width(v, vs)
            p.text(v, r.right, yy, vs, align = Paint.Align.RIGHT)
            p.text(o.optString("label"), lx + 14f, yy, ls, lw - 14f - vw)
            y += rowH
        }
        if (more.isNotBlank()) p.text(more, lx + (lw) / 2, y, ms, lw, Paint.Align.CENTER)
    }

    // ── chart_leave: days left per type ──
    private fun leave(d: JSONObject, r: RectF) {
        val rows = d.optJSONArray("rows") ?: JSONArray()
        if (rows.length() == 0) return empty(d.optString("empty_text"), r)
        val n = rows.length()
        val rowH = 16.2f + 3f + 6f
        val space = (r.height() - rowH * n) / (n + 1)
        val ns = p.plain(12f, 400, muted)
        val vs = p.plain(11.5f, 600, theme.onSurface)
        val col = theme.series[5]
        for (i in 0 until n) {
            val o = rows.optJSONObject(i)
            val y = r.top + space * (i + 1) + rowH * i
            val t = o.optString("text")
            val tw = p.width(t, vs)
            p.text(t, r.right, y + (16.2f - p.lineHeight(t, vs)) / 2, vs, align = Paint.Align.RIGHT)
            p.text(o.optString("name"), r.left, y, ns, r.width() - tw - 6f)
            val br = RectF(r.left, y + 16.2f + 3f, r.right, y + 16.2f + 9f)
            p.rrect(br, 4f, theme.surfaceHighest)
            val k = o.optDouble("ratio", 0.0).coerceIn(0.0, 1.0).toFloat()
            if (k > 0) {
                p.c.save()
                p.c.clipPath(Path().apply { addRoundRect(br, 4f, 4f, Path.Direction.CW) })
                p.c.drawRect(br.left, br.top, br.left + br.width() * k, br.bottom, p.paint().apply { color = col })
                p.c.restore()
            }
        }
    }

    companion object {
        /** chartCompact: 1.25M / 820K / 9,999 (฿ in front when [baht]). */
        fun chartCompact(v: Double, baht: Boolean = false): String {
            val a = abs(v)
            fun trim(x: Double): String {
                val s = if (abs(x) >= 100) "%.0f".format(java.util.Locale.US, x) else if (abs(x) >= 10) "%.1f".format(java.util.Locale.US, x) else "%.2f".format(java.util.Locale.US, x)
                return if (s.contains('.')) s.trimEnd('0').trimEnd('.') else s
            }
            val s = when {
                a >= 1e9 -> "${trim(v / 1e9)}B"
                a >= 1e6 -> "${trim(v / 1e6)}M"
                a >= 1e4 -> "${trim(v / 1e3)}K"
                else -> "%,d".format(java.util.Locale.US, v.roundToInt())
            }
            return if (baht) "฿$s" else s
        }
    }
}
