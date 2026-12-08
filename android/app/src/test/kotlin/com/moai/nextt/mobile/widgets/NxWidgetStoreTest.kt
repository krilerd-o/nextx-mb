package com.moai.nextt.mobile.widgets

import android.content.Context
import android.os.PowerManager
import org.robolectric.RuntimeEnvironment
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NxWidgetStoreTest {
    private lateinit var context: Context
    private lateinit var store: NxWidgetStore

    @Before fun setUp() {
        context = RuntimeEnvironment.getApplication()
        store = NxWidgetStore(context)
        store.clear()
    }

    @Test fun signInNeedsTokenAndServer() {
        assertFalse(store.signedIn)
        store.configure("nxw_abc", "https://api.example.test/", "th")
        assertTrue(store.signedIn)
        assertEquals("https://api.example.test", store.baseUrl)
    }

    @Test fun newTokenDropsOldData() {
        store.configure("nxw_a", "https://a.test", "th")
        store.savePayloads(JSONArray().put(JSONObject().put("id", "today")))
        store.etag = "W/\"1\""
        store.configure("nxw_b", "https://a.test", "th")
        assertNull(store.payload("today"))
        assertNull(store.etag)
    }

    @Test fun payloadsMergeById() {
        store.savePayloads(JSONArray().put(JSONObject().put("id", "today").put("v", 1)).put(JSONObject().put("id", "work").put("v", 1)))
        store.savePayloads(JSONArray().put(JSONObject().put("id", "today").put("v", 2)))
        assertEquals(2, store.payload("today")!!.getInt("v"))
        assertEquals(1, store.payload("work")!!.getInt("v"))
        assertTrue(store.fetchedAt > 0)
    }

    @Test fun rangeIsKeptPerWidgetAndRemovedWithIt() {
        store.setRange(11, "week")
        store.setRange(12, "tomorrow")
        assertEquals("week", store.range(11))
        assertEquals("tomorrow", store.range(12))
        store.removeRanges(intArrayOf(11))
        assertNull(store.range(11))
        assertEquals("tomorrow", store.range(12))
    }

    @Test fun signOutKeepsChartAndRangeChoices() {
        store.configure("nxw_a", "https://a.test", "th")
        store.setChartKey(7, "chart_won:quarter")
        store.setRange(8, "week")
        store.savePayloads(JSONArray().put(JSONObject().put("id", "today")))
        store.clear()
        assertFalse(store.signedIn)
        assertNull(store.payload("today"))
        assertEquals("chart_won:quarter", store.chartKey(7))
        assertEquals("week", store.range(8))
    }

    @Test fun punchFlipsTheTodayButtonBeforeTheNextRefresh() {
        store.savePayloads(JSONArray().put(JSONObject().put("id", "today").put("punch", JSONObject().put("state", "in"))))
        store.markPunched("in")
        assertEquals("out", store.payload("today")!!.getJSONObject("punch").getString("state"))
        store.markPunched("out")
        assertEquals("done", store.payload("today")!!.getJSONObject("punch").getString("state"))
    }

    @Test fun aFailedRefreshIsKeptUntilDataArrives() {
        assertNull(store.lastError)
        store.recordError(503, "ระบบไม่ว่าง")
        assertEquals(503, store.lastError?.code)
        assertEquals("ระบบไม่ว่าง", store.lastError?.message)
        store.recordError(0, "UnknownHostException")
        assertEquals("no connection = code 0", 0, store.lastError?.code)
        store.savePayloads(JSONArray().put(JSONObject().put("id", "today")))
        assertNull("data arrived (app or job)", store.lastError)
        store.recordError(429, null)
        store.clearError()
        assertNull(store.lastError)
        store.recordError(500, null)
        store.clear()
        assertNull("sign-out forgets it", store.lastError)
    }

    @Test fun offlinePunchesQueue() {
        store.pendingPunches = JSONArray().put(JSONObject().put("action", "in").put("request_id", "r1"))
        assertEquals("r1", store.pendingPunches.getJSONObject(0).getString("request_id"))
    }

    @Test fun backgroundRefreshWaitsInBatterySaver() {
        val pm = shadowOf(context.getSystemService(PowerManager::class.java))
        pm.setIsPowerSaveMode(true)
        assertTrue("periodic refresh is skipped", NxWidgetRefreshJob.skipForBatterySaver(context, periodic = true))
        assertFalse("a tap / punch / the app still refresh", NxWidgetRefreshJob.skipForBatterySaver(context, periodic = false))
        pm.setIsPowerSaveMode(false)
        assertFalse(NxWidgetRefreshJob.skipForBatterySaver(context, periodic = true))
    }

    @Test fun chartKeysAreNormalised() {
        assertEquals("chart_won:quarter", NxCharts.normalize("chart_won:quarter"))
        assertEquals("chart_won:month", NxCharts.normalize("chart_won:fortnight"))
        assertEquals("chart_closing:year", NxCharts.normalize("chart_closing:month"))
        assertEquals("chart_sales_trend:m6", NxCharts.normalize("chart_sales_trend"))
        assertNull(NxCharts.normalize("chart_nope:month"))
        assertEquals(13, NxCharts.CATALOG.size)
        for (c in NxCharts.CATALOG) assertTrue("${c.id} has its Home look", NxCharts.look(c.id).first != "chart_bar" || c.id == "chart_bar")
        assertEquals("ไตรมาสนี้", NxCharts.periodLabel("quarter", true))
        assertEquals("90 days", NxCharts.periodLabel("d90", false))
    }
}
