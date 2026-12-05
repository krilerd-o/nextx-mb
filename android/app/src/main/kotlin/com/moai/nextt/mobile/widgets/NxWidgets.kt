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
        if (intent.action == NxWidgets.ACTION_REFRESH) NxWidgetRefreshJob.refreshNow(context)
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
        val base = widgetId * 40
        val (view, rootLink) = if (chart) chartView(context, store, widgetId, th) else sectionView(context, store, section, th)
        // portrait size of the widget in dp (the launcher reports min width × max height for portrait)
        val wDp = (options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 0) ?: 0).takeIf { it > 0 }?.toFloat() ?: 250f
        val hDp = (options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 0) ?: 0).takeIf { it > 0 }?.toFloat() ?: 180f
        val density = context.resources.displayMetrics.density
        val scale = minOf(density, sqrt(MAX_PIXELS / (wDp * hDp)))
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
        v.setOnClickPendingIntent(R.id.nx_root, linkIntent(context, rootLink, widgetId, base))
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
            v.setOnClickPendingIntent(TAPS[i], linkIntent(context, h.link, widgetId, base + 2 + i))
        }
        return v
    }

    /** "punch:in|out" → one-tap clock, "configure" → chart picker, anything else = an app route. */
    private fun linkIntent(context: Context, link: String, widgetId: Int, requestCode: Int): PendingIntent = when {
        link.startsWith("punch:") -> NxWidgets.punchIntent(context, link.removePrefix("punch:"), requestCode)
        link == "configure" -> NxCharts.configureIntent(context, widgetId, requestCode)
        else -> NxWidgets.openApp(context, link.ifBlank { "/main" }, requestCode)
    }

    private fun sectionView(context: Context, store: NxWidgetStore, section: String, th: Boolean): Pair<JSONObject, String> {
        val title = titleOf(context, section)
        if (!store.signedIn) return stateView(section, title, context.getString(R.string.nx_widget_sign_in)) to "/main"
        val w = store.payload(section) ?: return stateView(section, title, context.getString(R.string.nx_widget_loading)) to "/main"
        if (w.optBoolean("locked") || w.optBoolean("error") || w.optJSONObject("view") == null) {
            return stateView(section, w.optString("title", title), w.optString("empty_text", context.getString(R.string.nx_widget_loading))) to w.optString("deeplink", "/main")
        }
        val view = JSONObject(w.optJSONObject("view")!!.toString())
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
        val w = store.payload(key) ?: return state(title, context.getString(R.string.nx_widget_loading)) to "/main"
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
