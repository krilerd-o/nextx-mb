package com.moai.nextt.mobile.widgets

import android.app.Activity
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Typeface
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.ScrollView
import android.widget.TextView
import com.moai.nextt.mobile.R

/**
 * "กราฟ NEXTX": one picker entry for the 13 Home charts. The chart + period are chosen in
 * [NxChartConfigActivity] (when added, or later via the period chip / long-press → reconfigure),
 * or come with a pin request from the app. Each placed chart is stored as "chart_x:period".
 */
class NxChartWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, NxWidgetRenderer.render(context, NxCharts.SECTION, id, manager.getAppWidgetOptions(id)))
        NxWidgetRefreshJob.schedule(context)
        if (System.currentTimeMillis() - NxWidgetStore(context).fetchedAt > 10 * 60_000L) NxWidgetRefreshJob.refreshNow(context)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        manager.updateAppWidget(id, NxWidgetRenderer.render(context, NxCharts.SECTION, id, options))
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        NxWidgetStore(context).removeCharts(ids)
    }

    override fun onDisabled(context: Context) {
        if (NxWidgets.placedSections(context).isEmpty()) NxWidgetRefreshJob.cancel(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            NxWidgets.ACTION_REFRESH -> NxWidgetRefreshJob.refreshNow(context)
            NxCharts.ACTION_PINNED -> {
                // pin from the app: the system appends the new widget id to our callback
                val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
                val key = intent.getStringExtra(NxCharts.EXTRA_KEY)
                if (id != AppWidgetManager.INVALID_APPWIDGET_ID && key != null) NxCharts.apply(context, id, key)
            }
        }
    }
}

/** Chart catalog (same ids / periods as the app's HomeLayout charts) and helpers. */
object NxCharts {
    const val SECTION = "chart"
    const val ACTION_PINNED = "com.moai.nextt.mobile.widgets.CHART_PINNED"
    const val EXTRA_KEY = "nx_chart_key"

    class Chart(val id: String, val th: String, val en: String, val periods: List<String>, val def: String)

    private val WEEK_TO_YEAR = listOf("week", "month", "quarter", "year")
    val CATALOG = listOf(
        Chart("chart_won", "ยอดปิดการขาย", "Won amount", WEEK_TO_YEAR, "month"),
        Chart("chart_winrate", "Win rate", "Win rate", WEEK_TO_YEAR, "month"),
        Chart("chart_sales_trend", "ยอดขายรายเดือน", "Monthly sales", listOf("m6", "m12", "year"), "m6"),
        Chart("chart_pipeline", "Pipeline ตามขั้น", "Pipeline by stage", WEEK_TO_YEAR, "year"),
        Chart("chart_closing", "ดีลใกล้ปิด", "Closing soon", emptyList(), "year"),
        Chart("chart_quote", "ใบเสนอราคาตามสถานะ", "Quotes by status", WEEK_TO_YEAR, "month"),
        Chart("chart_lead_source", "Lead ตามแหล่งที่มา", "Leads by source", WEEK_TO_YEAR, "month"),
        Chart("chart_lead_conv", "Conversion rate", "Conversion rate", WEEK_TO_YEAR, "month"),
        Chart("chart_case_status", "เคสตามสถานะ", "Cases by status", WEEK_TO_YEAR, "month"),
        Chart("chart_case_sla", "SLA เคส", "Case SLA", listOf("d7", "d30", "d90"), "d30"),
        Chart("chart_activity", "กิจกรรม / เข้าพบลูกค้า", "Activities", listOf("week", "month"), "week"),
        Chart("chart_work", "งาน: สร้าง vs เคลียร์", "Work: created vs cleared", listOf("d30", "d90"), "d30"),
        Chart("chart_leave", "วันลาคงเหลือ", "Leave left", emptyList(), "year"),
    )

    private val PERIODS_TH = mapOf("week" to "สัปดาห์นี้", "month" to "เดือนนี้", "quarter" to "ไตรมาสนี้", "year" to "ปีนี้", "m6" to "6 เดือน", "m12" to "12 เดือน", "d7" to "7 วัน", "d30" to "30 วัน", "d90" to "90 วัน")
    private val PERIODS_EN = mapOf("week" to "This week", "month" to "This month", "quarter" to "This quarter", "year" to "This year", "m6" to "6 months", "m12" to "12 months", "d7" to "7 days", "d30" to "30 days", "d90" to "90 days")

    fun find(id: String): Chart? = CATALOG.firstOrNull { it.id == id }

    /** Header icon + colour of each chart card (same as the app's Home chart cards). */
    private val LOOK = mapOf(
        "chart_won" to ("trophy" to "#10B981"), "chart_winrate" to ("target" to "#2A78D6"), "chart_sales_trend" to ("chart_line" to "#10B981"),
        "chart_pipeline" to ("funnel" to "#6250D6"), "chart_closing" to ("calendar_clock" to "#EB6834"), "chart_quote" to ("receipt" to "#0EA5E9"),
        "chart_lead_source" to ("chart_pie" to "#E87BA4"), "chart_lead_conv" to ("gauge" to "#1BAF7A"), "chart_case_status" to ("headset" to "#F97316"),
        "chart_case_sla" to ("shield_check" to "#1BAF7A"), "chart_activity" to ("calendar_check" to "#14B8A6"), "chart_work" to ("kanban" to "#3B82F6"),
        "chart_leave" to ("calendar_blank" to "#8B5CF6"),
    )
    fun look(id: String?): Pair<String, String> = LOOK[id] ?: ("chart_bar" to "primary")
    fun periodLabel(p: String, th: Boolean) = (if (th) PERIODS_TH else PERIODS_EN)[p] ?: p
    fun title(c: Chart, th: Boolean) = if (th) c.th else c.en

    /** "chart_won:quarter" → valid key (unknown → null; bad period → default). */
    fun normalize(key: String): String? {
        val parts = key.split(":")
        val c = find(parts[0]) ?: return null
        val p = parts.getOrNull(1)?.takeIf { it in c.periods } ?: c.def
        return "${c.id}:$p"
    }

    fun component(context: Context) = ComponentName(context, NxChartWidget::class.java)

    fun widgetIds(context: Context): IntArray = AppWidgetManager.getInstance(context).getAppWidgetIds(component(context))

    /** Store the chart of widget [id], draw it now (cached data if any) and load fresh data. */
    fun apply(context: Context, id: Int, key: String) {
        val k = normalize(key) ?: return
        NxWidgetStore(context).setChartKey(id, k)
        val m = AppWidgetManager.getInstance(context)
        m.updateAppWidget(id, NxWidgetRenderer.render(context, SECTION, id, m.getAppWidgetOptions(id)))
        NxWidgetRefreshJob.schedule(context)
        NxWidgetRefreshJob.refreshNow(context)
    }

    fun configureIntent(context: Context, widgetId: Int, requestCode: Int): PendingIntent {
        val i = Intent(context, NxChartConfigActivity::class.java)
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        return PendingIntent.getActivity(context, requestCode, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Ask the launcher to place a chart widget already set to [key] (Android 8+ launchers that support it). */
    fun pin(context: Context, key: String): Boolean {
        val k = normalize(key) ?: return false
        val m = AppWidgetManager.getInstance(context)
        if (!m.isRequestPinAppWidgetSupported) return false
        val cb = Intent(context, NxChartWidget::class.java).setAction(ACTION_PINNED).putExtra(EXTRA_KEY, k)
        // MUTABLE: the system adds EXTRA_APPWIDGET_ID to this intent
        val pi = PendingIntent.getBroadcast(context, k.hashCode(), cb, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        return m.requestPinAppWidget(component(context), null, pi)
    }
}

/** Chart + period picker (plain views, no extra library). */
class NxChartConfigActivity : Activity() {
    private var widgetId = AppWidgetManager.INVALID_APPWIDGET_ID
    private var chartId = NxCharts.CATALOG.first().id
    private var period = NxCharts.CATALOG.first().def
    private lateinit var periodBox: LinearLayout
    private lateinit var periodGroup: RadioGroup

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        widgetId = intent?.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID) ?: AppWidgetManager.INVALID_APPWIDGET_ID
        if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID) return finish()
        val store = NxWidgetStore(this)
        val th = store.lang != "en"
        store.chartKey(widgetId)?.split(":")?.let { (id, p) ->
            chartId = id
            period = p
        }
        val allowed = store.allowedCharts
        val charts = NxCharts.CATALOG.filter { allowed == null || it.id in allowed }.ifEmpty { NxCharts.CATALOG }
        if (charts.none { it.id == chartId }) {
            chartId = charts.first().id
            period = charts.first().def
        }

        val dp = resources.displayMetrics.density
        fun px(v: Int) = (v * dp).toInt()
        val dark = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val accent = getColor(R.color.nx_widget_accent)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(px(20), px(18), px(20), px(12))
        }
        root.addView(TextView(this).apply {
            text = getString(R.string.nx_chart_pick)
            textSize = 18f
            setTypeface(typeface, Typeface.BOLD)
        })
        val list = RadioGroup(this).apply { orientation = RadioGroup.VERTICAL }
        for ((i, c) in charts.withIndex()) {
            list.addView(RadioButton(this).apply {
                id = View.generateViewId()
                tag = c.id
                text = NxCharts.title(c, th)
                textSize = 15f
                minHeight = px(44)
                isChecked = c.id == chartId
                buttonTintList = android.content.res.ColorStateList.valueOf(accent)
            })
            if (i == 0) list.setPadding(0, px(6), 0, 0)
        }
        list.setOnCheckedChangeListener { g, checked ->
            val c = NxCharts.find(g.findViewById<View>(checked)?.tag as? String ?: return@setOnCheckedChangeListener) ?: return@setOnCheckedChangeListener
            chartId = c.id
            period = c.def
            fillPeriods(th, accent, ::px)
        }
        root.addView(ScrollView(this).apply {
            addView(list)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
        })

        periodBox = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(0, px(8), 0, 0) }
        periodBox.addView(TextView(this).apply {
            text = getString(R.string.nx_chart_period)
            textSize = 13f
            alpha = 0.7f
        })
        periodGroup = RadioGroup(this).apply { orientation = RadioGroup.HORIZONTAL }
        periodBox.addView(HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false; addView(periodGroup) })
        root.addView(periodBox)
        fillPeriods(th, accent, ::px)

        val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.END; setPadding(0, px(10), 0, 0) }
        buttons.addView(Button(this, null, android.R.attr.borderlessButtonStyle).apply {
            text = getString(R.string.nx_chart_cancel)
            setOnClickListener { finish() }
        })
        buttons.addView(Button(this, null, android.R.attr.borderlessButtonStyle).apply {
            text = getString(R.string.nx_chart_add)
            setTextColor(accent)
            setTypeface(typeface, Typeface.BOLD)
            setOnClickListener {
                NxCharts.apply(this@NxChartConfigActivity, widgetId, "$chartId:$period")
                setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
                finish()
            }
        })
        root.addView(buttons)
        if (dark) root.setBackgroundColor(getColor(R.color.nx_widget_bg))
        setContentView(root, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (resources.displayMetrics.heightPixels * 0.78).toInt()))
    }

    private fun fillPeriods(th: Boolean, accent: Int, px: (Int) -> Int) {
        val c = NxCharts.find(chartId) ?: return
        periodGroup.setOnCheckedChangeListener(null)
        periodGroup.removeAllViews()
        periodBox.visibility = if (c.periods.isEmpty()) View.GONE else View.VISIBLE
        for (p in c.periods) {
            periodGroup.addView(RadioButton(this).apply {
                id = View.generateViewId()
                tag = p
                text = NxCharts.periodLabel(p, th)
                textSize = 14f
                setPadding(px(2), 0, px(12), 0)
                isChecked = p == period
                buttonTintList = android.content.res.ColorStateList.valueOf(accent)
            })
        }
        periodGroup.setOnCheckedChangeListener { g, checked -> (g.findViewById<View>(checked)?.tag as? String)?.let { period = it } }
    }
}
