package com.moai.nextt.mobile.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import com.moai.nextt.mobile.MainActivity
import com.moai.nextt.mobile.R
import org.json.JSONArray
import org.json.JSONObject
import android.graphics.fonts.Font
import com.moai.nextt.mobile.widgets.paint.NxCardPainter
import com.moai.nextt.mobile.widgets.paint.NxChartCard
import com.moai.nextt.mobile.widgets.paint.NxDrawn
import com.moai.nextt.mobile.widgets.paint.NxFonts
import com.moai.nextt.mobile.widgets.paint.NxTheme
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * NEXTX home-screen widgets: one provider per Home section (each is its own entry in the
 * phone's widget picker), all drawn by [NxWidgetRenderer] from the payload the server sends.
 */
abstract class NxSectionWidget(private val sectionId: String) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, NxWidgetRenderer.render(context, sectionId, id, manager.getAppWidgetOptions(id)))
        NxWidgetRefreshJob.schedule(context)
        // stale (> 10 min) or never loaded → load now (the job runs only with a network)
        if (System.currentTimeMillis() - NxWidgetStore(context).fetchedAt > 10 * 60_000L) NxWidgetRefreshJob.refreshNow(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        manager.updateAppWidget(id, NxWidgetRenderer.render(context, sectionId, id, options))
    }

    override fun onEnabled(context: Context) {
        NxWidgetRefreshJob.refreshNow(context)
    }

    override fun onDisabled(context: Context) {
        if (NxWidgets.placedSections(context).isEmpty()) NxWidgetRefreshJob.cancel(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            NxWidgets.ACTION_REFRESH -> NxWidgetRefreshJob.refreshNow(context)
            // A chip on the card (e.g. งานของฉัน: เมื่อวาน / วันนี้ / พรุ่งนี้ / สัปดาห์นี้): every range is already
            // in the stored payload, so switching is instant and needs no network.
            NxWidgets.ACTION_RANGE -> {
                val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
                val range = intent.getStringExtra(NxWidgets.EXTRA_RANGE)
                if (id != AppWidgetManager.INVALID_APPWIDGET_ID && !range.isNullOrBlank()) {
                    NxWidgetStore(context).setRange(id, range)
                    val m = AppWidgetManager.getInstance(context)
                    m.updateAppWidget(id, NxWidgetRenderer.render(context, sectionId, id, m.getAppWidgetOptions(id)))
                }
            }
        }
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        NxWidgetStore(context).removeRanges(appWidgetIds)
    }
}

class NxTodayWidget : NxSectionWidget("today")
class NxAiWidget : NxSectionWidget("ai")
class NxWorkWidget : NxSectionWidget("work")
class NxPendingWidget : NxSectionWidget("pending")
class NxQuickWidget : NxSectionWidget("quick")
class NxRecentWidget : NxSectionWidget("recent")
class NxSalesWidget : NxSectionWidget("sales")
class NxCasesWidget : NxSectionWidget("cases")
class NxStatsWidget : NxSectionWidget("stats")
class NxBirthdaysWidget : NxSectionWidget("birthdays")
class NxUpcomingWidget : NxSectionWidget("upcoming")

object NxWidgets {
    const val ACTION_REFRESH = "com.moai.nextt.mobile.widgets.REFRESH"
    const val ACTION_RANGE = "com.moai.nextt.mobile.widgets.RANGE"
    const val EXTRA_RANGE = "nx_range"

    /** Section id → provider (same order as Home). */
    val PROVIDERS: List<Pair<String, Class<out NxSectionWidget>>> = listOf(
        "today" to NxTodayWidget::class.java,
        "ai" to NxAiWidget::class.java,
        "work" to NxWorkWidget::class.java,
        "pending" to NxPendingWidget::class.java,
        "quick" to NxQuickWidget::class.java,
        "recent" to NxRecentWidget::class.java,
        "sales" to NxSalesWidget::class.java,
        "cases" to NxCasesWidget::class.java,
        "stats" to NxStatsWidget::class.java,
        "birthdays" to NxBirthdaysWidget::class.java,
        "upcoming" to NxUpcomingWidget::class.java,
    )

    fun providerOf(section: String): Class<out NxSectionWidget>? = PROVIDERS.firstOrNull { it.first == section }?.second

    /** Ids with at least one widget on the home screen: sections, then chart keys ("chart_won:month"). */
    fun placedSections(context: Context): List<String> {
        val m = AppWidgetManager.getInstance(context)
        val sections = PROVIDERS.filter { (_, cls) -> m.getAppWidgetIds(ComponentName(context, cls)).isNotEmpty() }.map { it.first }
        val store = NxWidgetStore(context)
        val charts = NxCharts.widgetIds(context).toList().mapNotNull { store.chartKey(it) }.distinct()
        return sections + charts
    }

    /** Redraw every placed widget from the stored payloads (cheap: no network). */
    fun redrawAll(context: Context) {
        val m = AppWidgetManager.getInstance(context)
        for ((section, cls) in PROVIDERS) {
            for (id in m.getAppWidgetIds(ComponentName(context, cls))) {
                m.updateAppWidget(id, NxWidgetRenderer.render(context, section, id, m.getAppWidgetOptions(id)))
            }
        }
        for (id in NxCharts.widgetIds(context)) m.updateAppWidget(id, NxWidgetRenderer.render(context, NxCharts.SECTION, id, m.getAppWidgetOptions(id)))
    }

    /** Opens the app at [path] (an app route such as /calendar/12). */
    fun openApp(context: Context, path: String, requestCode: Int): PendingIntent {
        val clean = if (path.startsWith("/")) path else "/$path"
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("moainext://app$clean"), context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun refreshIntent(context: Context, cls: Class<*>, requestCode: Int): PendingIntent {
        val intent = Intent(context, cls).setAction(ACTION_REFRESH)
        return PendingIntent.getBroadcast(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** A chip that switches widget [widgetId] of [section] to [range] (handled by the section's provider). */
    fun rangeIntent(context: Context, section: String, widgetId: Int, range: String, requestCode: Int): PendingIntent? {
        val cls = providerOf(section) ?: return null
        val intent = Intent(context, cls).setAction(ACTION_RANGE)
            .setData(Uri.parse("nxwidget://range/$widgetId/$range"))
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            .putExtra(EXTRA_RANGE, range)
        return PendingIntent.getBroadcast(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    fun punchIntent(context: Context, action: String, requestCode: Int): PendingIntent {
        val intent = Intent(context, NxQuickPunchActivity::class.java)
            .putExtra(NxQuickPunchActivity.EXTRA_ACTION, action)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
        return PendingIntent.getActivity(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
}

/**
 * Draws one widget exactly like its card on the app's Home: the server's `view` is painted by
 * [NxCardPainter] / [NxChartCard] (app fonts, Lucide icons, colours and metrics) once for light
 * and once for dark (the night resource picks which shows), and the painted buttons / rows get
 * tap areas on top.
 */
object NxWidgetRenderer {
    private val HOTS = intArrayOf(
        R.id.nx_hot1, R.id.nx_hot2, R.id.nx_hot3, R.id.nx_hot4, R.id.nx_hot5, R.id.nx_hot6, R.id.nx_hot7, R.id.nx_hot8,
        R.id.nx_hot9, R.id.nx_hot10, R.id.nx_hot11, R.id.nx_hot12, R.id.nx_hot13, R.id.nx_hot14, R.id.nx_hot15, R.id.nx_hot16,
    )
    private val TAPS = intArrayOf(
        R.id.nx_hot1_tap, R.id.nx_hot2_tap, R.id.nx_hot3_tap, R.id.nx_hot4_tap, R.id.nx_hot5_tap, R.id.nx_hot6_tap, R.id.nx_hot7_tap, R.id.nx_hot8_tap,
        R.id.nx_hot9_tap, R.id.nx_hot10_tap, R.id.nx_hot11_tap, R.id.nx_hot12_tap, R.id.nx_hot13_tap, R.id.nx_hot14_tap, R.id.nx_hot15_tap, R.id.nx_hot16_tap,
    )

    /** Pixels per bitmap at most (two bitmaps per widget stay well under the RemoteViews limit). */
    private const val MAX_PIXELS = 1_100_000f

    /** Header of each section (HomeBoxHeader icon / colour) for the sign-in / loading / locked states. */
    private val LOOK = mapOf(
        "today" to ("sun" to "#F59E0B"), "ai" to ("sparkle" to "#8B5CF6"), "work" to ("check_square" to "#3B82F6"),
        "pending" to ("warning_circle" to "error"), "quick" to ("lightning" to "#0EA5E9"), "recent" to ("history" to "primary"),
        "sales" to ("handshake" to "#10B981"), "cases" to ("headset" to "#EF4444"), "stats" to ("chart_bar" to "primary"),
        "birthdays" to ("cake" to "#EC4899"), "upcoming" to ("calendar_blank" to "#F59E0B"),
    )

    @Volatile private var fonts: NxFonts? = null

    /** The app's own fonts from the APK (flutter_assets) — loaded once per process. */
    private fun fontsOf(context: Context): NxFonts = fonts ?: synchronized(this) {
        fonts ?: NxFonts { path -> Font.Builder(context.applicationContext.assets, "flutter_assets/$path") }.also { fonts = it }
    }

    fun render(context: Context, section: String, widgetId: Int, options: Bundle?): RemoteViews {
        val store = NxWidgetStore(context)
        val th = store.lang != "en"
        val chart = section == NxCharts.SECTION
        val (view, rootLink) = if (chart) chartView(context, store, widgetId, th) else sectionView(context, store, section, widgetId, th)
        // The launcher reports the widget's portrait size (min width × max height) and its landscape
        // size (max width × min height). Each orientation gets its own picture so nothing is stretched.
        fun opt(key: String) = (options?.getInt(key, 0) ?: 0).takeIf { it > 0 }?.toFloat()
        val pw = opt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) ?: 250f
        val ph = opt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT) ?: 180f
        val lw = opt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH)
        val lh = opt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        val both = lw != null && lh != null && (kotlin.math.abs(lw - pw) >= 8f || kotlin.math.abs(lh - ph) >= 8f)
        // RemoteViews may carry about 1.5 × screen × 4 bytes of bitmaps: 4 pictures (2 sizes × light/dark)
        // get 0.3 × screen pixels each (a 4×2 widget is ~0.7 M px on a 1080×2400 phone, so still full density).
        val dm = context.resources.displayMetrics
        val budget = if (both) minOf(MAX_PIXELS, 0.3f * dm.widthPixels * dm.heightPixels) else MAX_PIXELS
        val portrait = build(context, section, view, rootLink, widgetId, pw, ph, budget, widgetId * 40)
        return if (both) RemoteViews(build(context, section, view, rootLink, widgetId, lw!!, lh!!, budget, widgetId * 40 + 20), portrait) else portrait
    }

    /** One picture pair (light / dark) of [view] at [wDp] × [hDp] with its tap areas. */
    private fun build(context: Context, section: String, view: JSONObject, rootLink: String, widgetId: Int, wDp: Float, hDp: Float, budget: Float, base: Int): RemoteViews {
        val density = context.resources.displayMetrics.density
        val scale = minOf(density, sqrt(budget / (wDp * hDp)))
        val f = fontsOf(context)
        val isChart = view.has("chart")
        fun paint(dark: Boolean): NxDrawn {
            val theme = NxTheme(dark)
            return if (isChart) NxChartCard(f, theme).draw(view, wDp, hDp, scale) else NxCardPainter(f, theme).draw(view, wDp, hDp, scale)
        }
        val light = paint(false)
        val dark = paint(true)
        val v = RemoteViews(context.packageName, R.layout.nx_canvas)
        v.setImageViewBitmap(R.id.nx_img_light, light.bitmap)
        v.setImageViewBitmap(R.id.nx_img_dark, dark.bitmap)
        v.setOnClickPendingIntent(R.id.nx_root, linkIntent(context, section, rootLink, widgetId, base))
        val hots = light.hots.filter { it.link.isNotBlank() }.take(HOTS.size)
        val wPx = wDp * density
        val hPx = hDp * density
        for (i in HOTS.indices) {
            val h = hots.getOrNull(i)
            if (h == null) {
                v.setViewVisibility(HOTS[i], View.GONE)
                continue
            }
            val r = h.rect
            v.setViewVisibility(HOTS[i], View.VISIBLE)
            v.setViewPadding(
                HOTS[i],
                (r.left * density).roundToInt().coerceIn(0, wPx.toInt()),
                (r.top * density).roundToInt().coerceIn(0, hPx.toInt()),
                (wPx - r.right * density).roundToInt().coerceAtLeast(0),
                (hPx - r.bottom * density).roundToInt().coerceAtLeast(0),
            )
            v.setOnClickPendingIntent(TAPS[i], linkIntent(context, section, h.link, widgetId, base + 2 + i))
        }
        return v
    }

    /**
     * No data yet: "loading" while the first refresh is on its way, or — after a failed one — why
     * it failed, and a tap tries again (before, a failure left "loading" on the widget for good).
     */
    private fun noData(context: Context, store: NxWidgetStore, card: (String) -> JSONObject): Pair<JSONObject, String> {
        val err = store.lastError ?: return card(context.getString(R.string.nx_widget_loading)) to "/main"
        val why = if (err.code == 0) context.getString(R.string.nx_widget_offline) else context.getString(R.string.nx_widget_failed_code, err.code)
        return card(context.getString(R.string.nx_widget_failed, why)) to LINK_REFRESH
    }

    private const val LINK_REFRESH = "refresh"

    /** "punch:in|out" → one-tap clock, "configure" → chart picker, "refresh" → load again, anything else = an app route. */
    private fun linkIntent(context: Context, section: String, link: String, widgetId: Int, requestCode: Int): PendingIntent = when {
        link == LINK_REFRESH -> NxWidgets.refreshIntent(context, NxWidgets.providerOf(section) ?: NxChartWidget::class.java, requestCode)
        link.startsWith("punch:") -> NxWidgets.punchIntent(context, link.removePrefix("punch:"), requestCode)
        link.startsWith("range:") -> NxWidgets.rangeIntent(context, section, widgetId, link.removePrefix("range:"), requestCode)
            ?: NxWidgets.openApp(context, "/main", requestCode)
        link == "configure" -> NxCharts.configureIntent(context, widgetId, requestCode)
        else -> NxWidgets.openApp(context, link.ifBlank { "/main" }, requestCode)
    }

    private fun sectionView(context: Context, store: NxWidgetStore, section: String, widgetId: Int, th: Boolean): Pair<JSONObject, String> {
        val title = titleOf(context, section)
        if (!store.signedIn) return stateView(section, title, context.getString(R.string.nx_widget_sign_in)) to "/main"
        val w = store.payload(section) ?: return noData(context, store) { stateView(section, title, it) }
        if (w.optBoolean("locked") || w.optBoolean("error") || w.optJSONObject("view") == null) {
            return stateView(section, w.optString("title", title), w.optString("empty_text", context.getString(R.string.nx_widget_loading))) to w.optString("deeplink", "/main")
        }
        // the range this widget's chips are on (งานของฉัน), else the server's default view
        val chosen = store.range(widgetId)?.let { w.optJSONObject("views")?.optJSONObject(it) }
        val view = JSONObject((chosen ?: w.optJSONObject("view")!!).toString())
        if (section == "recent") fillRecent(view, store)
        return view to view.optString("link", w.optString("deeplink", "/main"))
    }

    /** "เปิดล่าสุด": the cards come from the phone (records opened in the app), the frame from the server. */
    private fun fillRecent(view: JSONObject, store: NxWidgetStore) {
        val rows = store.recentRows
        val blocks = view.optJSONArray("blocks") ?: return
        for (i in 0 until blocks.length()) {
            val b = blocks.optJSONObject(i) ?: continue
            if (b.optString("t") != "recent") continue
            if (rows.length() > 0) b.put("rows", rows)
            else blocks.put(i, JSONObject().put("t", "empty").put("text", view.optString("empty")))
        }
    }

    private fun chartView(context: Context, store: NxWidgetStore, widgetId: Int, th: Boolean): Pair<JSONObject, String> {
        val key = store.chartKey(widgetId)
        val meta = key?.let { NxCharts.find(it.substringBefore(":")) }
        val (icon, color) = NxCharts.look(meta?.id)
        fun state(title: String, text: String) = JSONObject()
            .put("chart", "empty").put("icon", icon).put("color", color).put("title", title)
            .put("pill", key?.let { k -> meta?.takeIf { it.periods.isNotEmpty() }?.let { NxCharts.periodLabel(k.substringAfter(":"), th) } } ?: "")
            .put("caret", meta != null && meta.periods.size > 1)
            .put("data", JSONObject().put("text", text))
        if (key == null || meta == null) return state(context.getString(R.string.nx_chart_label), context.getString(R.string.nx_chart_tap_to_pick)) to "configure"
        val title = NxCharts.title(meta, th)
        if (!store.signedIn) return state(title, context.getString(R.string.nx_widget_sign_in)) to "/main"
        val w = store.payload(key) ?: return noData(context, store) { state(title, it) }
        val view = w.optJSONObject("view")
        if (w.optBoolean("locked") || w.optBoolean("error") || view == null) return state(w.optString("title", title), w.optString("empty_text")) to w.optString("deeplink", "/main")
        val out = JSONObject(view.toString())
        return out to out.optString("link", w.optString("deeplink", "/main"))
    }

    /** A card with the section header and one line of text (sign in / loading / locked / error). */
    private fun stateView(section: String, title: String, text: String): JSONObject {
        val (icon, color) = LOOK[section] ?: ("sparkle" to "primary")
        return JSONObject()
            .put("frame", "card")
            .put("pad", JSONArray(listOf(16, 16, 16, 12)))
            .put(
                "blocks",
                JSONArray()
                    .put(JSONObject().put("t", "header").put("icon", icon).put("title", title).put("color", color))
                    .put(JSONObject().put("t", "gap").put("h", 10))
                    .put(JSONObject().put("t", "empty").put("text", text)),
            )
    }

    private fun titleOf(context: Context, section: String): String {
        val res = context.resources.getIdentifier("nx_widget_${section}_label", "string", context.packageName)
        return if (res != 0) context.getString(res) else "NEXTX"
    }
}
