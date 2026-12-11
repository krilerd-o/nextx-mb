package com.moai.nextt.mobile.widgets

import android.graphics.fonts.Font
import com.moai.nextt.mobile.widgets.paint.NxFonts
import org.json.JSONObject
import java.io.File

/** Test helpers: the app's own fonts from the repo, and widget views the backend resolvers produced. */
object NxTestKit {
    private val root: File = File(System.getProperty("nx.repoRoot") ?: "../..")

    /** Same font files the APK ships: Google Sans + IBM Plex Sans Thai (assets/fonts), Lucide (bundled for iOS too). */
    val fonts: NxFonts by lazy {
        NxFonts { path ->
            val f = when {
                path.startsWith("packages/lucide_icons_flutter/") -> File(root, "ios/NextxWidgets/Fonts/" + path.substringAfterLast('/'))
                else -> File(root, path)
            }
            Font.Builder(f)
        }
    }

    fun view(name: String): JSONObject =
        JSONObject(NxTestKit::class.java.classLoader!!.getResource("widget_views/$name.json")!!.readText())

    val SECTIONS = listOf("s_today", "s_work", "s_pending", "s_quick", "s_recent", "s_sales", "s_cases", "s_stats", "s_birthdays", "s_upcoming")
    val CHARTS = listOf(
        "chart_won", "chart_winrate", "chart_sales_trend", "chart_pipeline", "chart_closing", "chart_quote", "chart_lead_source",
        "chart_lead_conv", "chart_case_status", "chart_case_sla", "chart_activity", "chart_work", "chart_leave",
    )
}
