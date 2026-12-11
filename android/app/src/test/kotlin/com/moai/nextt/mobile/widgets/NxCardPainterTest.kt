package com.moai.nextt.mobile.widgets

import com.moai.nextt.mobile.widgets.NxTestKit.fonts
import com.moai.nextt.mobile.widgets.NxTestKit.view
import com.moai.nextt.mobile.widgets.paint.NxCardPainter
import com.moai.nextt.mobile.widgets.paint.NxChartCard
import com.moai.nextt.mobile.widgets.paint.NxDrawn
import com.moai.nextt.mobile.widgets.paint.NxTheme
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The widget painters draw the server's `view` like the Home cards, with tap areas on the painted parts. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class NxCardPainterTest {
    private fun card(v: JSONObject, w: Float, h: Float, dark: Boolean = false, scale: Float = 2f) =
        NxCardPainter(fonts, NxTheme(dark)).draw(v, w, h, scale)

    private fun chart(v: JSONObject, w: Float, h: Float, dark: Boolean = false) = NxChartCard(fonts, NxTheme(dark)).draw(v, w, h, 2f)

    private fun assertSane(name: String, d: NxDrawn, w: Float, h: Float, scale: Float = 2f) {
        assertEquals("$name width", (w * scale).toInt(), d.bitmap.width)
        assertEquals("$name height", (h * scale).toInt(), d.bitmap.height)
        for (hot in d.hots) {
            assertTrue("$name tap area inside the card: ${hot.rect} ${hot.link}", hot.rect.left >= -0.5f && hot.rect.top >= -0.5f && hot.rect.right <= w + 0.5f && hot.rect.bottom <= h + 0.5f)
            assertTrue("$name tap area has a size", hot.rect.width() > 0f && hot.rect.height() > 0f)
        }
        // something was painted (not an empty / one-colour bitmap)
        val px = IntArray(d.bitmap.width * d.bitmap.height)
        d.bitmap.getPixels(px, 0, d.bitmap.width, 0, 0, d.bitmap.width, d.bitmap.height)
        assertTrue("$name painted", px.toSet().size > 20)
    }

    @Test fun everySectionDrawsInBothThemesAndSizes() {
        for (name in NxTestKit.SECTIONS) for (dark in listOf(false, true)) {
            for ((w, h) in listOf(388f to 250f, 180f to 180f, 600f to 150f)) assertSane("$name $w×$h dark=$dark", card(view(name), w, h, dark), w, h)
        }
    }

    @Test fun everyChartDrawsFullAndHalfWidth() {
        for (name in NxTestKit.CHARTS) for (dark in listOf(false, true)) {
            for ((w, h) in listOf(388f to 252f, 150f to 150f)) assertSane("$name $w×$h dark=$dark", chart(view(name), w, h, dark), w, h)
        }
        val empty = JSONObject().put("chart", "empty").put("icon", "trophy").put("color", "#10B981").put("title", "ยอดปิดการขาย")
            .put("pill", "เดือนนี้").put("data", JSONObject().put("text", "แตะเพื่อเลือกกราฟ"))
        assertSane("empty chart", chart(empty, 150f, 150f), 150f, 150f)
    }

    @Test fun lightAndDarkDiffer() {
        val l = card(view("s_today"), 388f, 232f, false).bitmap
        val d = card(view("s_today"), 388f, 232f, true).bitmap
        assertNotEquals(l.getPixel(l.width / 2, 8), d.getPixel(d.width / 2, 8))
    }

    @Test fun clockInButtonIsATapArea() {
        val links = card(view("s_today"), 388f, 232f).hots.map { it.link }
        assertTrue("attend button punches: $links", "punch:out" in links)
        assertTrue("next appointment opens it: $links", links.any { it.startsWith("/calendar/") })
    }

    @Test fun workRangeChipsAreTapAreasInOrder() {
        val hots = card(view("s_work"), 388f, 250f).hots.filter { it.link.startsWith("range:") }
        assertEquals(listOf("range:yesterday", "range:today", "range:tomorrow", "range:week"), hots.map { it.link })
        for (i in 1 until hots.size) {
            assertTrue("chips left to right", hots[i].rect.left > hots[i - 1].rect.right)
            assertEquals("one row", hots[0].rect.top, hots[i].rect.top, 0.01f)
        }
    }

    @Test fun chipsCutOffAtTheEdgeAreNotTappable() {
        val narrow = card(view("s_work"), 200f, 250f).hots.filter { it.link.startsWith("range:") }
        assertTrue("fewer chips fit a narrow widget: ${narrow.size}", narrow.size < 4)
    }

    @Test fun rowsThatDoNotFitAreLeftOut() {
        fun rows(h: Float) = card(view("s_pending"), 388f, h).hots.count { it.link.startsWith("/calendar/") || it.link.startsWith("/workspace/") }
        val tall = rows(400f)
        val short = rows(170f)
        assertEquals("all four pending rows on a tall widget", 4, tall)
        assertTrue("a short widget shows fewer rows ($short)", short in 1 until tall)
    }

    @Test fun pendingMixesActivitiesAndWorkspace() {
        val links = card(view("s_pending"), 388f, 400f).hots.map { it.link }
        assertTrue(links.any { it.startsWith("/calendar/") })
        assertTrue(links.any { it.startsWith("/workspace/") })
    }

    @Test fun quickShortcutsAreTapAreas() {
        val links = card(view("s_quick"), 388f, 400f).hots.map { it.link }
        assertTrue("ลงเวลา shortcut: $links", "/hr/attendance" in links)
        assertTrue("shortcuts: $links", links.size >= 8)
    }

    @Test fun unknownBlocksAndBadDataDoNotCrash() {
        val v = JSONObject().put("frame", "card").put("pad", JSONArray(listOf(16, 16, 16, 12))).put(
            "blocks",
            JSONArray()
                .put(JSONObject().put("t", "nope"))
                .put(JSONObject().put("t", "header").put("title", "x").put("color", "not-a-colour"))
                .put(JSONObject().put("t", "worklines"))
                .put(JSONObject().put("t", "chips").put("items", JSONArray())),
        )
        assertSane("bad view", card(v, 250f, 110f), 250f, 110f)
    }
}
