package com.moai.nextt.mobile.widgets.paint

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import org.json.JSONArray
import org.json.JSONObject

/** A tappable area of a drawn widget, in dp from the top-left; [link] = app route, "punch:in|out" or "configure". */
data class NxHot(val rect: RectF, val link: String)

class NxDrawn(val bitmap: Bitmap, val hots: List<NxHot>)

/**
 * Draws a Home card exactly as the app lays it out (same fonts, icons, colours and metrics), from
 * the `view` the server sends with each widget: `{frame:'card'|'page', pad:[l,t,r,b], blocks:[…]}`.
 * Everything is in dp; the canvas is scaled by [scale] px per dp.
 */
class NxCardPainter(private val fonts: NxFonts, private val theme: NxTheme) {
    private lateinit var p: NxPen
    private val hots = ArrayList<NxHot>()
    private var width = 0f

    /** Lets another painter reuse this one's pieces (the card fill) on its own canvas. */
    fun attach(pen: NxPen) {
        p = pen
    }

    fun draw(view: JSONObject, wDp: Float, hDp: Float, scale: Float): NxDrawn {
        val bmp = Bitmap.createBitmap((wDp * scale).toInt().coerceAtLeast(1), (hDp * scale).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        c.scale(scale, scale)
        p = NxPen(c, fonts, theme)
        hots.clear()
        width = wDp
        val frame = view.optString("frame", "card")
        val all = RectF(0f, 0f, wDp, hDp)
        if (frame == "page") {
            p.rrect(all, 24f, theme.scaffold)
        } else {
            cardFill(all, 24f)
        }
        val pad = view.optJSONArray("pad")
        val l = pad?.optDouble(0, 16.0)?.toFloat() ?: 16f
        val t = pad?.optDouble(1, 16.0)?.toFloat() ?: 16f
        val r = pad?.optDouble(2, 16.0)?.toFloat() ?: 16f
        val b = pad?.optDouble(3, 12.0)?.toFloat() ?: 12f
        c.save()
        c.clipRect(RectF(0f, 0f, wDp, hDp - minOf(b, 6f)))
        var y = t
        val limit = hDp - b
        val blocks = view.optJSONArray("blocks") ?: JSONArray()
        for (i in 0 until blocks.length()) {
            val blk = blocks.optJSONObject(i) ?: continue
            val used = block(blk, l, y, wDp - l - r, limit)
            if (used < 0) break
            y += used
        }
        c.restore()
        return NxDrawn(bmp, hots.toList())
    }

    // ───────────────────────── frame ─────────────────────────

    /** The Home card fill (homeCardDecoration), laid over the page colour so it looks the same on any wallpaper. */
    fun cardFill(r: RectF, radius: Float, onPage: Boolean = false) {
        val dark = theme.dark
        // homeCardDecoration as Flutter paints it on the page: the milky gradient over its own soft
        // shadow (measured from the app's render: top-left → bottom-right).
        val from = if (dark) Color.rgb(35, 35, 41) else Color.rgb(253, 253, 254)
        val to = if (dark) Color.rgb(20, 21, 26) else Color.rgb(242, 243, 246)
        if (onPage) shadow(r, radius)
        p.gradient(r, radius, r.left, r.top, r.right, r.bottom, from, to)
        p.stroke(r, radius, alpha(Color.WHITE, if (dark) 0.09f else 0.85f), if (dark) 1f else 1.2f)
    }

    /** homeCardShadows (the soft wide one) for cards drawn on the page. */
    private fun shadow(r: RectF, radius: Float) {
        val sp = Paint(Paint.ANTI_ALIAS_FLAG)
        sp.color = Color.TRANSPARENT
        if (theme.dark) {
            sp.setShadowLayer(11f, 0f, 8f, alpha(Color.BLACK, 0.34f))
            p.c.drawRoundRect(RectF(r.left + 4, r.top + 4, r.right - 4, r.bottom - 4), radius, radius, sp)
        } else {
            sp.color = theme.scaffold
            sp.setShadowLayer(15f, 0f, 12f, 0x120F172A)
            p.c.drawRoundRect(RectF(r.left + 8, r.top + 8, r.right - 8, r.bottom - 8), radius, radius, sp)
            sp.setShadowLayer(1f, 0f, 1f, 0x0A0F172A)
            p.c.drawRoundRect(r, radius, radius, sp)
        }
    }

    private fun hot(r: RectF, link: String?) {
        if (!link.isNullOrBlank()) hots.add(NxHot(r, link))
    }

    // ───────────────────────── blocks ─────────────────────────

    /** Draws one block at [x],[y] in a column [w] wide; returns the height used, or -1 when it does not fit. */
    private fun block(b: JSONObject, x: Float, y: Float, w: Float, limit: Float): Float = when (b.optString("t")) {
        "gap" -> b.optDouble("h", 8.0).toFloat()
        "header" -> b.optDouble("inset", 0.0).toFloat().let { i -> fit(y, limit, header(b, x + i, y, w - 2 * i, true)) { header(b, x + i, y, w - 2 * i, false) } }
        "chips" -> fit(y, limit, 40f) { chips(b, x, y, w) }
        "attend" -> fit(y, limit, 48f) { attend(b, x, y, w) }
        "divider" -> fit(y, limit, 24f) { p.line(x, y + 12f, x + w, y + 12f, theme.outlineVariant, 0.6f); 24f }
        "dotrow" -> fit(y, limit, dotRow(b, x, y, w, true)) { dotRow(b, x, y, w, false) }
        "pills" -> fit(y, limit, pillsH()) { pills(b, x, y, w) }
        "worklines" -> rows(b, y, limit, 34.02f) { r, yy -> workLine(r, x, yy, w) }
        "pendrows" -> rows(b, y, limit, 54f) { r, yy -> pendRow(r, x, yy, w) }
        "links" -> fit(y, limit, 40f) { links(b, x, y, w) }
        "grid" -> grid(b, x, y, w, limit)
        "figures" -> figures(b, x, y, w, limit)
        "empty" -> fit(y, limit, emptyH(b, w)) { empty(b, x, y, w) }
        "title" -> fit(y, limit, 48f) { sectionTitle(b, x, y, w) }
        "listrows" -> rows(b, y, limit, listRowH()) { r, yy -> listRow(r, x, yy, w) }
        "statcards" -> fit(y, limit, statCardH(b)) { statCards(b, x, y, w) }
        "recent" -> fit(y, limit, 136f) { recent(b, x, y, w) }
        "isaac" -> isaac(b, x, y, w, limit)
        "bdhead" -> fit(y, limit, bdHeadH()) { bdHead(b, x, y, w) }
        "bdrows" -> rows(b, y, limit, 64f) { r, yy -> bdRow(r, x, yy, w) }
        "sub" -> fit(y, limit, 26f + 64f) { sub(b, x, y, w) } // only with room for one row under it
        "note" -> fit(y, limit, 25.29f) { note(b, x, y, w) }
        else -> 0f
    }

    private inline fun fit(y: Float, limit: Float, h: Float, draw: () -> Float): Float = if (y + h > limit + 0.5f) -1f else draw()

    /** List blocks: rows that fit (at least one row's worth of room), then stop. */
    private inline fun rows(b: JSONObject, y: Float, limit: Float, rowH: Float, row: (JSONObject, Float) -> Float): Float {
        val list = b.optJSONArray("rows") ?: return 0f
        var yy = y
        for (i in 0 until list.length()) {
            val r = list.optJSONObject(i) ?: continue
            if (yy + rowH > limit + 0.5f) return if (yy == y) -1f else yy - y
            yy += row(r, yy)
        }
        return yy - y
    }

    private fun color(o: JSONObject, key: String = "color", fb: Int = theme.primary) = theme.color(o.optString(key, ""), fb)

    // HomeBoxHeader: 34 icon chip, title, count badge, caret.
    private fun header(b: JSONObject, x: Float, y: Float, w: Float, measure: Boolean): Float {
        val caret = b.optString("caret", "")
        val rowH = if (caret == "right") 40f else 34f
        if (measure) return rowH
        val col = color(b)
        val top = y + (rowH - 34f) / 2
        p.rrect(RectF(x, top, x + 34f, top + 34f), 10f, alpha(col, 0.12f))
        p.icon(b.optString("icon"), x + 7.5f, top + 7.5f, 19f, col)
        var right = x + w
        if (caret == "right") {
            p.icon("caret_right", right - 29f, y + 11f, 18f, theme.onSurfaceVariant)
            right -= 40f
        } else if (caret == "down") {
            p.icon("caret_down", right - 18f, y + 8f, 18f, theme.onSurfaceVariant)
            right -= 24f
        }
        if (b.has("count")) {
            val s = p.labelLarge(Color.WHITE)
            val txt = b.optString("count")
            val tw = p.width(txt, s)
            val bh = p.lineHeight(txt, s) + 6f
            val bw = tw + 20f
            val bt = y + (rowH - bh) / 2
            p.rrect(RectF(right - bw, bt, right, bt + bh), 12f, col)
            p.text(txt, right - bw + 10f, bt + 3f, s)
            right -= bw + 8f
        }
        val ts = p.titleMedium(w = 700)
        val title = b.optString("title")
        p.text(title, x + 44f, y + (rowH - p.lineHeight(title, ts)) / 2, ts, right - x - 44f)
        hot(RectF(x, y, x + w, y + rowH), b.optString("link", ""))
        return rowH
    }

    // HomeChips: ChoiceChips (compact), the selected one filled with the accent.
    private fun chips(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val items = b.optJSONArray("items") ?: return 0f
        val sel = b.optInt("sel", -1)
        // ChoiceChip (compact): a 32 chip in its 40 tap row
        val h = 32f
        val top = y + 4f
        var cx = x
        p.c.save()
        p.c.clipRect(x, y, x + w, y + 40f)
        for (i in 0 until items.length()) {
            val label = items.optString(i)
            val on = i == sel
            val s = TStyle(14f, 600, if (on) theme.onPrimary else theme.onSurface, 1.43f, 0.1f)
            val cw = p.width(label, s) + 32f
            val r = RectF(cx, top, cx + cw, top + h)
            p.rrect(r, h / 2, if (on) theme.primary else theme.chipBg)
            p.stroke(r, h / 2, if (on) theme.primary else theme.chipBorder, 1f)
            p.text(label, cx + 16f, top + (h - p.lineHeight(label, s)) / 2, s)
            // A chip cut off by the edge is not tappable: the user cannot see what it picks.
            if (r.right <= x + w) hot(r, b.optJSONArray("links")?.optString(i))
            cx += cw + 6f
            if (cx > x + w) break
        }
        p.c.restore()
        return 40f
    }

    private fun dot(cx: Float, cy: Float, col: Int, icon: String?, d: Float = 42f, iconSize: Float = 20f, a: Float = 0.12f) {
        p.circle(cx, cy, d / 2, alpha(col, a))
        p.icon(icon, cx - iconSize / 2, cy - iconSize / 2, iconSize, col)
    }

    // ลงเวลาวันนี้: status dot, two lines, the dark FilledButton.
    private fun attend(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val col = color(b, fb = theme.primary)
        // Row of 48 (the button's tap target); dot, text and the 40-high button centred in it.
        dot(x + 21f, y + 24f, col, b.optString("icon", "clock"))
        val cta = b.optString("cta")
        val bs = p.labelLarge(theme.surface)
        val bw = p.width(cta, bs) + 36f
        val br = RectF(x + w - bw, y + 4f, x + w, y + 44f)
        p.rrect(br, 20f, theme.onSurface)
        p.text(cta, br.left + 18f, br.top + (40f - p.lineHeight(cta, bs)) / 2, bs)
        hot(br, b.optString("action", "").ifBlank { b.optString("link") }.let { if (it == "in" || it == "out") "punch:$it" else it })
        twoLines(b.optString("label"), b.optString("status"), null, x + 54f, y, 48f, br.left - 8f - (x + 54f))
        return 48f
    }

    /** labelMedium (muted) over titleSmall w700 (+ an optional bodySmall), centred in [rowH]. */
    private fun twoLines(label: String, title: String, sub: String?, x: Float, y: Float, rowH: Float, w: Float): Float {
        val ls = p.labelMedium(theme.onSurfaceVariant)
        val tsy = p.titleSmall(w = 700)
        val ss = p.bodySmall()
        val h1 = p.lineHeight(label, ls)
        val h2 = p.lineHeight(title, tsy)
        val h3 = if (sub.isNullOrBlank()) 0f else p.lineHeight(sub, ss)
        val total = h1 + h2 + h3
        var ty = y + (maxOf(rowH, total) - total) / 2
        ty += p.text(label, x, ty, ls, w)
        ty += p.text(title, x, ty, tsy, w)
        if (!sub.isNullOrBlank()) p.text(sub, x, ty, ss, w)
        return maxOf(rowH, total)
    }

    // นัดถัดไป: amber dot, two lines, caret.
    private fun dotRow(b: JSONObject, x: Float, y: Float, w: Float, measure: Boolean): Float {
        val sub = b.optString("sub", "")
        val h = maxOf(42f, 15.96f + 20.02f + if (sub.isBlank()) 0f else 17.29f)
        if (measure) return h
        dot(x + 21f, y + h / 2, color(b), b.optString("icon", "calendar_blank"))
        twoLines(b.optString("label"), b.optString("title"), sub, x + 54f, y, h, w - 54f - 26f)
        p.icon("caret_right", x + w - 18f, y + (h - 18f) / 2, 18f, theme.onSurfaceVariant)
        hot(RectF(x, y, x + w, y + h), b.optString("link"))
        return h
    }

    private fun pillsH() = 24f + 31.92f + 15.96f

    // _CountPill × 3.
    private fun pills(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val items = b.optJSONArray("items") ?: return 0f
        val n = items.length().coerceAtLeast(1)
        val pw = (w - 8f * (n - 1)) / n
        val h = pillsH()
        for (i in 0 until items.length()) {
            val it = items.optJSONObject(i) ?: continue
            val col = color(it)
            val px = x + i * (pw + 8f)
            p.rrect(RectF(px, y, px + pw, y + h), 16f, alpha(col, 0.12f))
            val vy = y + 12f + p.text(it.optString("v"), px + 12f, y + 12f, p.headlineSmall(col, 700), pw - 24f)
            p.text(it.optString("label"), px + 12f, vy, p.labelMedium(), pw - 24f)
            hot(RectF(px, y, px + pw, y + h), it.optString("link"))
        }
        return h
    }

    // _WorkLine: type icon · title  board · status pill.
    private fun workLine(r: JSONObject, x: Float, y: Float, w: Float): Float {
        val h = 20.02f + 14f
        val col = color(r)
        p.icon(r.optString("icon", "check_square"), x, y + (h - 17f) / 2, 17f, col)
        var right = x + w
        val status = r.optString("status")
        if (status.isNotBlank()) {
            val s = p.labelSmall()
            val sw = p.width(status, s) + 16f
            val sh = p.lineHeight(status, s) + 4f
            p.rrect(RectF(right - sw, y + (h - sh) / 2, right, y + (h + sh) / 2), 8f, theme.surfaceHighest)
            p.text(status, right - sw + 8f, y + (h - sh) / 2 + 2f, s)
            right -= sw + 8f
        }
        val title = r.optString("title", "—")
        val board = r.optString("board")
        val ts = p.titleSmall()
        val bs = p.bodySmall(theme.onSurfaceVariant)
        val tx = x + 27f
        val avail = right - tx
        val tw = p.width(title, ts)
        val ty = y + 7f
        p.text(title, tx, ty + (20.02f - p.lineHeight(title, ts)) / 2, ts, avail)
        if (board.isNotBlank() && tw < avail) {
            val bt = "  $board"
            // same baseline as the title
            val (ta, _) = p.metrics(title, ts)
            val (ba, _) = p.metrics(bt, bs)
            p.text(bt, tx + tw, ty + (20.02f - p.lineHeight(title, ts)) / 2 + ta - ba, bs, avail - tw)
        }
        hot(RectF(x, y, x + w, y + h), r.optString("link"))
        return h
    }

    // งานค้าง row: red/amber rail, icon, title + "เลยกำหนด n วัน · board", caret.
    private fun pendRow(r: JSONObject, x: Float, y: Float, w: Float): Float {
        val h = 54f
        p.rrect(RectF(x, y + 8f, x + 4f, y + 46f), 2f, color(r, "bar", theme.error))
        p.icon(r.optString("icon", "check_square"), x + 14f, y + 18f, 18f, color(r, "icolor", theme.onSurfaceVariant))
        val tx = x + 42f
        val tw = w - 42f - 26f
        val ts = p.titleSmall()
        val ss = p.bodySmall(theme.onSurfaceVariant)
        val title = r.optString("title")
        val sub = r.optString("sub")
        val ch = p.lineHeight(title, ts) + p.lineHeight(sub, ss)
        var ty = y + (h - ch) / 2
        ty += p.text(title, tx, ty, ts, tw)
        p.text(sub, tx, ty, ss, tw)
        p.icon("caret_right", x + w - 16f, y + 19f, 16f, theme.onSurfaceVariant)
        hot(RectF(x, y, x + w, y + h), r.optString("link"))
        return h
    }

    // TextButtons at the end of a box.
    private fun links(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val items = b.optJSONArray("items") ?: return 0f
        var right = x + w
        val s = p.labelLarge(theme.primary)
        for (i in items.length() - 1 downTo 0) {
            val it = items.optJSONObject(i) ?: continue
            val label = it.optString("label")
            val bw = maxOf(64f, p.width(label, s) + 24f)
            p.text(label, right - bw / 2, y + (40f - p.lineHeight(label, s)) / 2, s, align = Paint.Align.CENTER)
            hot(RectF(right - bw, y, right, y + 40f), it.optString("link"))
            right -= bw
        }
        return 40f
    }

    // ทางลัด: 4 columns of 54px tinted tiles.
    private fun grid(b: JSONObject, x: Float, y: Float, w: Float, limit: Float): Float {
        val items = b.optJSONArray("items") ?: return 0f
        val cols = if (w >= 560f) 8 else 4
        val cw = w / cols
        val rowH = 8f + 54f + 6f + 15.96f + 8f
        var yy = y
        var i = 0
        while (i < items.length()) {
            if (yy + rowH > limit + 0.5f) return if (yy == y) -1f else yy - y
            for (c in 0 until cols) {
                val it = items.optJSONObject(i + c) ?: break
                val col = color(it)
                val cx = x + c * cw
                val tile = RectF(cx + (cw - 54f) / 2, yy + 8f, cx + (cw + 54f) / 2, yy + 62f)
                p.rrect(tile, 18f, alpha(col, if (theme.dark) 0.22f else 0.12f))
                p.stroke(tile, 18f, alpha(col, 0.18f), 1f)
                p.icon(it.optString("icon"), tile.left + 15f, tile.top + 15f, 24f, col)
                p.text(it.optString("label"), cx + cw / 2, yy + 68f, p.labelMedium(), cw, Paint.Align.CENTER)
                hot(RectF(cx, yy, cx + cw, yy + rowH), it.optString("link"))
            }
            i += cols
            yy += rowH
        }
        return yy - y
    }

    // _FigureGrid: tinted tiles, 3 per row.
    private fun figures(b: JSONObject, x: Float, y: Float, w: Float, limit: Float): Float {
        val items = b.optJSONArray("items") ?: return 0f
        val fw = (w - 16f) / 3
        var yy = y
        var i = 0
        while (i < items.length()) {
            var rowH = 0f
            for (c in 0 until 3) {
                val it = items.optJSONObject(i + c) ?: break
                rowH = maxOf(rowH, 18f + 24f + 15.95f + if (it.optString("hint").isNotBlank()) 15.95f else 0f)
            }
            if (yy + rowH > limit + 0.5f) return if (yy == y) -1f else yy - y - 8f
            for (c in 0 until 3) {
                val it = items.optJSONObject(i + c) ?: break
                val col = color(it)
                val fx = x + c * (fw + 8f)
                val h = 18f + 24f + 15.95f + if (it.optString("hint").isNotBlank()) 15.95f else 0f
                p.rrect(RectF(fx, yy, fx + fw, yy + h), 14f, alpha(col, 0.09f))
                var ty = yy + 9f
                ty += p.text(it.optString("v"), fx + 10f, ty, p.titleMedium(col, 800), fw - 20f)
                ty += p.text(it.optString("label"), fx + 10f, ty, p.labelSmall(), fw - 20f)
                val hint = it.optString("hint")
                if (hint.isNotBlank()) p.text(hint, fx + 10f, ty, p.labelSmall(theme.onSurfaceVariant), fw - 20f)
                hot(RectF(fx, yy, fx + fw, yy + h), it.optString("link"))
            }
            i += 3
            yy += rowH + 8f
        }
        return yy - y - 8f
    }

    private fun emptyStyle(b: JSONObject) = when (b.optString("style")) {
        "plain" -> p.plain(15f, 400, theme.onSurfaceVariant)
        "title" -> p.titleSmall()
        else -> p.bodyMedium(theme.onSurfaceVariant)
    }

    private fun emptyH(b: JSONObject, w: Float): Float {
        val pv = b.optDouble("pv", 12.0).toFloat()
        val s = emptyStyle(b)
        val txt = b.optString("text")
        return pv * 2 + p.lineHeight(txt, s) * p.lines(txt, s, w, 3)
    }

    // "ไม่มีงานในช่วงนี้" etc. (with an optional icon dot, as in "ไม่มีงานค้าง").
    private fun empty(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val pv = b.optDouble("pv", 12.0).toFloat()
        val s = emptyStyle(b)
        val txt = b.optString("text")
        val icon = b.optString("icon")
        if (icon.isNotBlank()) {
            val col = color(b)
            dot(x + 17f, y + 17f, col, icon, 34f, 19f)
            val th = p.lineHeight(txt, s)
            p.text(txt, x + 44f, y + (34f - th) / 2, s, w - 44f)
            hot(RectF(x, y, x + w, y + 34f), b.optString("link"))
            return 34f
        }
        val h = p.para(txt, x, y + pv, s, w, 3)
        hot(RectF(x, y, x + w, y + h + pv * 2), b.optString("link"))
        return h + pv * 2
    }

    // _SectionTitle: titleMedium w700 + TextButton.
    private fun sectionTitle(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val action = b.optJSONObject("action")
        val rowH = if (action != null) 40f else 24f
        val s = p.titleMedium(w = 700)
        val title = b.optString("text")
        var right = x + w
        if (action != null) {
            val ls = p.labelLarge(theme.primary)
            val label = action.optString("label")
            val bw = maxOf(64f, p.width(label, ls) + 24f)
            p.text(label, right - bw / 2, y + (40f - p.lineHeight(label, ls)) / 2, ls, align = Paint.Align.CENTER)
            hot(RectF(right - bw, y, right, y + 40f), action.optString("link"))
            right -= bw
        }
        p.text(title, x, y + (rowH - p.lineHeight(title, s)) / 2, s, right - x)
        return rowH + 8f
    }

    private fun listRowH() = 24f + 20.02f + 17.29f + 8f

    // _ListRow: a small card per appointment.
    private fun listRow(r: JSONObject, x: Float, y: Float, w: Float): Float {
        val sub = r.optString("sub")
        val inner = 20.02f + if (sub.isBlank()) 0f else 17.29f
        val ch = maxOf(22f, inner) + 24f
        val card = RectF(x, y, x + w, y + ch)
        cardFill(card, 20f, onPage = true)
        p.icon(r.optString("icon", "calendar_blank"), x + 14f, y + (ch - 22f) / 2, 22f, theme.primary)
        val tx = x + 14f + 22f + 12f
        val tw = w - 14f - 22f - 12f - 14f - 18f
        var ty = y + (ch - inner) / 2
        ty += p.text(r.optString("title"), tx, ty, p.titleSmall(), tw)
        if (sub.isNotBlank()) p.text(sub, tx, ty, p.bodySmall(theme.onSurfaceVariant), tw)
        if (r.optString("link").isNotBlank()) p.icon("caret_right", x + w - 14f - 18f, y + (ch - 18f) / 2, 18f, theme.onSurfaceVariant)
        hot(card, r.optString("link"))
        return ch + 8f
    }

    private fun statCardH(b: JSONObject) = 14f + 38f + 14f + 31.92f + 2f + 17.29f + 8f + 16f + 14f

    // HomeStatCard strip (156 wide, 12 apart, scrolls past the edge).
    private fun statCards(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val items = b.optJSONArray("items") ?: return 0f
        val h = statCardH(b)
        val n = items.length()
        val fits = n * 156f + 12f * (n - 1) <= w
        val cw = if (fits) (w - 12f * (n - 1)) / n else 156f
        p.c.save()
        p.c.clipRect(x - 16f, y - 16f, x + w + 16f, y + h + 24f)
        for (i in 0 until n) {
            val it = items.optJSONObject(i) ?: continue
            val cx = x + i * (cw + 12f)
            if (cx > x + w) break
            val col = color(it)
            val card = RectF(cx, y, cx + cw, y + h)
            cardFill(card, 24f, onPage = true)
            dot(cx + 14f + 19f, y + 14f + 19f, col, it.optString("icon"), 38f, 19f, if (theme.dark) 0.22f else 0.12f)
            var ty = y + 14f + 38f + 14f
            ty += p.text(it.optString("v"), cx + 14f, ty, p.headlineSmall(w = 800, spacing = -0.5f), cw - 28f) + 2f
            ty += p.text(it.optString("label"), cx + 14f, ty, p.bodySmall(theme.onSurfaceVariant), cw - 28f) + 8f
            val added = it.optString("added")
            if (added.isNotBlank()) {
                val s = p.plain(11.5f, 700, theme.good)
                val aw = p.width(added, s) + 14f
                val ah = p.lineHeight(added, s) + 4f
                p.rrect(RectF(cx + 14f, ty, cx + 14f + aw, ty + ah), 99f, alpha(theme.good, 0.12f))
                p.text(added, cx + 21f, ty + 2f, s)
            } else {
                p.text(it.optString("mine"), cx + 14f, ty, p.labelSmall(alpha(theme.onSurfaceVariant, 0.8f)))
            }
            // Only a card that is fully on the widget opens its page; a peeking one just hints at more.
            if (card.right <= x + w + 0.5f) hot(card, it.optString("link"))
        }
        p.c.restore()
        return h + 8f
    }

    // RecentStrip: 148-wide cards.
    private fun recent(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val items = b.optJSONArray("rows") ?: return 0f
        val h = 112f
        p.c.save()
        p.c.clipRect(x - 16f, y - 16f, x + w + 16f, y + h + 24f)
        for (i in 0 until items.length()) {
            val it = items.optJSONObject(i) ?: continue
            val cx = x + i * 158f
            if (cx > x + w) break
            val col = color(it)
            val card = RectF(cx, y, cx + 148f, y + h)
            cardFill(card, 20f, onPage = true)
            p.rrect(RectF(cx + 12f, y + 12f, cx + 38f, y + 38f), 8f, alpha(col, 0.14f))
            p.icon(it.optString("icon"), cx + 17.5f, y + 17.5f, 15f, col)
            val ls = p.labelSmall(col, 700)
            val label = it.optString("label")
            p.text(label, cx + 44f, y + 12f + (26f - p.lineHeight(label, ls)) / 2, ls, 148f - 56f)
            p.para(it.optString("title"), cx + 12f, y + 46f, TStyle(14f, 500, theme.onSurface, 1.25f, 0.1f), 124f, 2)
            val time = it.optString("time")
            if (time.isNotBlank()) {
                val ts = p.labelSmall(theme.onSurfaceVariant)
                p.text(time, cx + 12f, y + h - 12f - p.lineHeight(time, ts), ts, 124f)
            }
            if (card.right <= x + w + 0.5f) hot(card, it.optString("link"))
        }
        p.c.restore()
        return h + 24f
    }

    // ไอแซคแนะนำ: avatar, title + suggestion, round toggle; the summary items below when there are any.
    private fun isaac(b: JSONObject, x: Float, y: Float, w: Float, limit: Float): Float {
        val items = b.optJSONArray("items") ?: JSONArray()
        val open = items.length() > 0
        val title = b.optString("title")
        val text = if (open) b.optString("open_text", b.optString("text")) else b.optString("text")
        val ts = TStyle(16f, 800, theme.onSurface, 1.43f, 0.1f)
        val bs = p.bodyMedium(theme.onSurfaceVariant, h = 1.35f)
        val colX = x + 12f + 46f + 12f
        val colW = w - 12f - 46f - 12f - 10f - 40f - 12f
        val th = p.lineHeight(title, ts) + 2f + p.para(text, colX, 0f, bs, colW, 2, draw = false)
        val headH = maxOf(46f, th) + 24f
        // avatar
        val ay = y + headH / 2
        p.circle(x + 12f + 23f, ay, 23f, Color.BLACK, LinearGradient(x + 12f, ay - 23f, x + 58f, ay + 23f, 0xFF1E1B4B.toInt(), 0xFF0F172A.toInt(), Shader.TileMode.CLAMP))
        p.icon("sparkle", x + 12f + 12f, ay - 11f, 22f, Color.WHITE, LinearGradient(x + 24f, 0f, x + 46f, 0f, 0xFFF9A8D4.toInt(), 0xFFA5B4FC.toInt(), Shader.TileMode.CLAMP))
        var ty = y + (headH - th) / 2
        ty += p.text(title, colX, ty, ts, colW) + 2f
        p.para(text, colX, ty, bs, colW, 2)
        val tx = x + w - 12f - 20f
        p.circle(tx, ay, 20f, if (theme.dark) Color.WHITE else 0xFF0F172A.toInt())
        p.icon(if (open) "caret_up" else "caret_down", tx - 9f, ay - 9f, 18f, if (theme.dark) 0xFF0F172A.toInt() else Color.WHITE)
        hot(RectF(x, y, x + w, y + headH), b.optString("link"))
        var yy = y + headH
        if (!open) return headH
        // body: divider, items, "สรุปเมื่อ"
        val bx = x + 14f
        val bw = w - 14f - 8f
        p.line(bx, yy + 0.5f, bx + bw, yy + 0.5f, alpha(theme.outlineVariant, 0.5f), 1f)
        yy += 1f + 10f
        val istyle = p.bodyMedium(h = 1.45f)
        val iw = bw - 6f - 2f - 7f - 10f - 22f
        for (i in 0 until items.length()) {
            val it = items.optJSONObject(i) ?: continue
            val txt = it.optString("text")
            val hh = p.para(txt, 0f, 0f, istyle, iw, 3, draw = false) + 14f
            if (yy + hh > limit - 22f) break
            p.circle(bx + 2f + 3.5f, yy + 7f + 7f + 3.5f, 3.5f, 0xFF8B5CF6.toInt())
            p.para(txt, bx + 2f + 17f, yy + 7f, istyle, iw, 3)
            if (it.optString("link").isNotBlank()) p.icon("caret_right", bx + 2f + 17f + iw + 6f, yy + 7f + 3f, 16f, theme.primary)
            hot(RectF(x, yy, x + w, yy + hh), it.optString("link"))
            yy += hh
        }
        val at = b.optString("at")
        if (at.isNotBlank() && yy + 4f + 12f + 16f <= limit) {
            yy += 4f
            yy += p.text(at, bx, yy + 12f, p.labelSmall(theme.onSurfaceVariant), bw) + 24f
        }
        return yy - y
    }

    private fun bdHeadH() = 14f + 40f + 6f

    // วันเกิดลูกค้าวันนี้ header row.
    private fun bdHead(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val pink = 0xFFEC4899.toInt()
        val top = y + 14f
        val rowH = 40f
        p.circle(x + 16f + 17f, top + rowH / 2, 17f, alpha(pink, 0.14f))
        p.icon(b.optString("icon", "cake"), x + 16f + 8f, top + rowH / 2 - 9f, 18f, pink)
        val action = b.optJSONObject("action")
        var right = x + w - 8f
        if (action != null) {
            val ls = p.labelLarge(theme.primary)
            val label = action.optString("label")
            val bw = maxOf(64f, p.width(label, ls) + 24f)
            p.text(label, right - bw / 2, top + (40f - p.lineHeight(label, ls)) / 2, ls, align = Paint.Align.CENTER)
            hot(RectF(right - bw, top, right, top + 40f), action.optString("link"))
            right -= bw
        }
        val tx = x + 16f + 34f + 10f
        val t1 = TStyle(14f, 800, theme.onSurface, 1.43f, 0.1f)
        val t2 = p.bodySmall(theme.onSurfaceVariant)
        val title = b.optString("title")
        val sub = b.optString("sub")
        val ch = p.lineHeight(title, t1) + p.lineHeight(sub, t2)
        var ty = top + (rowH - ch) / 2
        ty += p.text(title, tx, ty, t1, right - tx)
        p.text(sub, tx, ty, t2, right - tx)
        return bdHeadH()
    }

    // CalBirthdayTile: ringed initial avatar, name, type pill · company, when.
    private fun bdRow(r: JSONObject, x: Float, y: Float, w: Float): Float {
        val pink = 0xFFEC4899.toInt()
        val left = x + 14f
        val name = r.optString("name")
        val ns = TStyle(16f, 700, theme.onSurface, 1.35f, 0.5f)
        val colH = p.lineHeight(name, ns) + 2f + 15.6f
        val rowH = maxOf(40f, colH)
        val top = y + 10f
        val acx = left + 20f
        val acy = top + rowH / 2
        p.circle(acx, acy, 20f, Color.BLACK, LinearGradient(acx - 20f, acy - 20f, acx + 20f, acy + 20f, 0xFFF472B6.toInt(), 0xFFFB923C.toInt(), Shader.TileMode.CLAMP))
        p.circle(acx, acy, 18f, 0xFFFCE7F3.toInt())
        val initial = r.optString("initial", "?")
        val isz = 36f * 0.4f
        val istyle = p.plain(isz, 800, pink)
        p.text(initial, acx, acy - p.lineHeight(initial, istyle) / 2, istyle, align = Paint.Align.CENTER)
        // cake badge (bottom-right, on a surface circle)
        val bcx = acx + 20f + 3f - (3f + 36f * 0.32f / 2)
        val bcy = acy + 20f + 3f - (3f + 36f * 0.32f / 2)
        p.circle(bcx, bcy, 3f + 36f * 0.16f, theme.surface)
        p.icon("cake_fill", bcx - 36f * 0.16f, bcy - 36f * 0.16f, 36f * 0.32f, pink)
        // when (right)
        val when_ = r.optString("when")
        val ws = p.labelMedium(pink, 700)
        val ww = minOf(130f, p.width(when_, ws))
        p.text(when_, x + w - 12f, top + (rowH - p.lineHeight(when_, ws)) / 2, ws, 130f, Paint.Align.RIGHT)
        val tx = left + 40f + 12f
        val tw = x + w - 12f - ww - 8f - tx
        var ty = top + (rowH - colH) / 2
        ty += p.text(name, tx, ty, ns, tw) + 2f
        // type pill
        val tcol = color(r, "tcolor", 0xFF10B981.toInt())
        val type = r.optString("type")
        val ps = p.plain(10f, 800, lerp(tcol, Color.BLACK, 0.3f), h = 1.2f)
        val pw = p.width(type, ps) + 12f
        val ph = p.lineHeight(type, ps) + 2f
        val pr = RectF(tx, ty + (15.6f - ph) / 2 + 0.8f, tx + pw, ty + (15.6f + ph) / 2 + 0.8f)
        p.rrect(pr, 20f, alpha(tcol, 0.14f))
        p.stroke(pr, 10f, alpha(tcol, 0.5f), 0.8f)
        p.text(type, tx + 6f, pr.top + 1f, ps)
        val org = r.optString("org")
        if (org.isNotBlank()) p.text(org, tx + pw + 6f, ty + (15.6f - 17.29f) / 2, p.bodySmall(theme.onSurfaceVariant), tw - pw - 6f)
        hot(RectF(x, y, x + w, y + rowH + 20f), r.optString("link"))
        return rowH + 20f
    }

    // "พรุ่งนี้" sub-heading of the birthday box.
    private fun sub(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val s = p.labelMedium(theme.onSurfaceVariant, 800)
        return 8f + p.text(b.optString("text"), x + 16f, y + 8f, s, w - 32f) + 2f
    }

    // "และอีก n คน"
    private fun note(b: JSONObject, x: Float, y: Float, w: Float): Float {
        val s = p.bodySmall(theme.onSurfaceVariant)
        return p.text(b.optString("text"), x + 16f, y, s, w - 32f) + 8f
    }
}
