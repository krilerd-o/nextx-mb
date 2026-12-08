package com.moai.nextt.mobile.widgets

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Widget state on the phone (app-private SharedPreferences, never shared with other apps):
 * the widget token + server written by the app at login, the last payloads, the rows the app
 * wrote for "ล่าสุด", and a punch waiting for the network.
 * The token can only read widget data and clock in/out, and the app revokes it at logout.
 */
class NxWidgetStore(context: Context) {
    private val p: SharedPreferences = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    val token: String? get() = p.getString(K_TOKEN, null)?.takeIf { it.isNotBlank() }
    val baseUrl: String? get() = p.getString(K_BASE, null)?.trimEnd('/')?.takeIf { it.isNotBlank() }
    val lang: String get() = p.getString(K_LANG, "th") ?: "th"
    val signedIn: Boolean get() = token != null && baseUrl != null
    var etag: String?
        get() = p.getString(K_ETAG, null)
        set(v) = p.edit().putString(K_ETAG, v).apply()
    var lastIds: String?
        get() = p.getString(K_IDS, null)
        set(v) = p.edit().putString(K_IDS, v).apply()

    fun configure(token: String, baseUrl: String, lang: String) {
        val changed = token != this.token || baseUrl != this.baseUrl || lang != this.lang
        val e = p.edit().putString(K_TOKEN, token).putString(K_BASE, baseUrl).putString(K_LANG, lang)
        if (changed) e.remove(K_DATA).remove(K_ETAG)
        e.apply()
    }

    fun setLang(lang: String) {
        if (lang != this.lang) p.edit().putString(K_LANG, lang).remove(K_ETAG).apply()
    }

    /** Sign-out: drop token, data and queues; keep which chart each placed widget shows. */
    fun clear() {
        val e = p.edit()
        for (k in p.all.keys) if (!k.startsWith(K_CHART) && !k.startsWith(K_RANGE)) e.remove(k)
        e.apply()
    }

    /** Chart key ("chart_won:month") of chart widget [widgetId], or null when not chosen yet. */
    fun chartKey(widgetId: Int): String? = p.getString("$K_CHART$widgetId", null)?.let { NxCharts.normalize(it) }

    fun setChartKey(widgetId: Int, key: String) {
        p.edit().putString("$K_CHART$widgetId", key).apply()
    }

    fun removeCharts(ids: IntArray) {
        val e = p.edit()
        for (id in ids) e.remove("$K_CHART$id")
        e.apply()
    }

    /** The range chip widget [widgetId] is on ("today", "week", …), or null for the server's default. */
    fun range(widgetId: Int): String? = p.getString("$K_RANGE$widgetId", null)

    fun setRange(widgetId: Int, range: String) {
        p.edit().putString("$K_RANGE$widgetId", range).apply()
    }

    fun removeRanges(ids: IntArray) {
        val e = p.edit()
        for (id in ids) e.remove("$K_RANGE$id")
        e.apply()
    }

    /** Charts this user may see (written by the app from its menus); null = not known yet → all. */
    var allowedCharts: Set<String>?
        get() = p.getString(K_ALLOWED, null)?.let { s -> s.split(",").filter { it.isNotBlank() }.toSet() }
        set(v) = p.edit().putString(K_ALLOWED, v?.joinToString(",")).apply()

    /** Payload for [id] or null. */
    fun payload(id: String): JSONObject? = try {
        JSONObject(p.getString(K_DATA, "{}") ?: "{}").optJSONObject(id)
    } catch (_: Exception) {
        null
    }

    /** Merge a /api/widgets/data `list` into the stored payloads. */
    fun savePayloads(list: JSONArray) {
        val all = try { JSONObject(p.getString(K_DATA, "{}") ?: "{}") } catch (_: Exception) { JSONObject() }
        for (i in 0 until list.length()) {
            val w = list.optJSONObject(i) ?: continue
            val id = w.optString("id")
            if (id.isNotEmpty()) all.put(id, w)
        }
        p.edit().putString(K_DATA, all.toString()).putLong(K_FETCHED, System.currentTimeMillis())
            .remove(K_ERR_CODE).remove(K_ERR_MSG).remove(K_ERR_AT).apply()
    }

    /**
     * Why the last refresh failed (HTTP code, 0 = no connection / exception), or null after a
     * successful one. Shown on a widget that has no data yet instead of an endless "loading",
     * and to the app (Settings → วิดเจ็ตบนหน้าจอโทรศัพท์).
     */
    class Failure(val code: Int, val message: String?, val at: Long)

    val lastError: Failure?
        get() = if (!p.contains(K_ERR_AT)) null else Failure(p.getInt(K_ERR_CODE, 0), p.getString(K_ERR_MSG, null), p.getLong(K_ERR_AT, 0L))

    fun recordError(code: Int, message: String?) {
        p.edit().putInt(K_ERR_CODE, code).putString(K_ERR_MSG, message?.take(200)).putLong(K_ERR_AT, System.currentTimeMillis()).apply()
    }

    fun clearError() {
        p.edit().remove(K_ERR_CODE).remove(K_ERR_MSG).remove(K_ERR_AT).apply()
    }

    val fetchedAt: Long get() = p.getLong(K_FETCHED, 0L)

    var recentRows: JSONArray
        get() = try { JSONArray(p.getString(K_RECENT, "[]") ?: "[]") } catch (_: Exception) { JSONArray() }
        set(v) = p.edit().putString(K_RECENT, v.toString()).apply()

    /** Punches made without network, sent by the refresh job (oldest first). */
    var pendingPunches: JSONArray
        get() = try { JSONArray(p.getString(K_PENDING, "[]") ?: "[]") } catch (_: Exception) { JSONArray() }
        set(v) = p.edit().putString(K_PENDING, v.toString()).apply()

    /** Mark today's punch state locally right after a punch (the widget flips before the next refresh). */
    fun markPunched(action: String) {
        val today = payload("today") ?: return
        val punch = today.optJSONObject("punch") ?: return
        punch.put("state", if (action == "in") "out" else "done")
        today.put("punch", punch)
        savePayloads(JSONArray().put(today))
    }

    companion object {
        const val PREFS = "nx_device_widgets"
        private const val K_TOKEN = "token"
        private const val K_BASE = "base_url"
        private const val K_LANG = "lang"
        private const val K_DATA = "data"
        private const val K_ETAG = "etag"
        private const val K_IDS = "ids"
        private const val K_FETCHED = "fetched_at"
        private const val K_RECENT = "recent"
        private const val K_PENDING = "pending_punch"
        private const val K_CHART = "chart_w_"
        private const val K_RANGE = "range_w_"
        private const val K_ALLOWED = "allowed_charts"
        private const val K_ERR_CODE = "err_code"
        private const val K_ERR_MSG = "err_msg"
        private const val K_ERR_AT = "err_at"
    }
}
