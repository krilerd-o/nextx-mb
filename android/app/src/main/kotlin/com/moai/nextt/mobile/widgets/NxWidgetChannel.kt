package com.moai.nextt.mobile.widgets

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import java.util.concurrent.Executors

/**
 * Dart ↔ widgets ("nx/device_widgets"):
 *   configure {token, baseUrl, lang} · clear · placed → [section ids] · hasToken · setLang {lang} · saveData {list: json}
 *   saveRecent {rows: json} · canPin · pin {id | "chart_x:period"} · refresh · setCharts {allowed: [chart ids]}
 *   status → {signedIn, fetchedAt, errorCode?, errorMessage?, errorAt?}
 */
class NxWidgetChannel(private val context: Context, messenger: BinaryMessenger) {
    private val io = Executors.newSingleThreadExecutor()

    init {
        MethodChannel(messenger, "nx/device_widgets").setMethodCallHandler { call, result ->
            val store = NxWidgetStore(context)
            try {
                when (call.method) {
                    "configure" -> {
                        val token = call.argument<String>("token") ?: ""
                        val base = call.argument<String>("baseUrl") ?: ""
                        if (token.isBlank() || base.isBlank()) return@setMethodCallHandler result.error("args", "token and baseUrl are required", null)
                        store.configure(token, base.trimEnd('/'), call.argument<String>("lang") ?: "th")
                        if (NxWidgets.placedSections(context).isNotEmpty()) {
                            NxWidgetRefreshJob.schedule(context)
                            NxWidgetRefreshJob.refreshNow(context)
                        }
                        result.success(true)
                    }
                    "clear" -> {
                        store.clear()
                        NxWidgets.redrawAll(context)
                        result.success(true)
                    }
                    "placed" -> result.success(NxWidgets.placedSections(context))
                    "hasToken" -> result.success(store.signedIn)
                    // for the app's "วิดเจ็ตบนหน้าจอโทรศัพท์" screen: connected? last update, last failure
                    "status" -> {
                        val err = store.lastError
                        result.success(
                            mapOf(
                                "signedIn" to store.signedIn,
                                "fetchedAt" to store.fetchedAt,
                                "errorCode" to err?.code,
                                "errorMessage" to err?.message,
                                "errorAt" to err?.at,
                            )
                        )
                    }
                    "setLang" -> {
                        store.setLang(call.argument<String>("lang") ?: "th")
                        result.success(true)
                    }
                    "saveData" -> {
                        val list = JSONArray(call.argument<String>("list") ?: "[]")
                        io.execute {
                            store.savePayloads(list)
                            NxWidgets.redrawAll(context)
                        }
                        result.success(true)
                    }
                    "saveRecent" -> {
                        store.recentRows = JSONArray(call.argument<String>("rows") ?: "[]")
                        io.execute { NxWidgets.redrawAll(context) }
                        result.success(true)
                    }
                    "refresh" -> {
                        NxWidgetRefreshJob.refreshNow(context)
                        result.success(true)
                    }
                    "canPin" -> result.success(AppWidgetManager.getInstance(context).isRequestPinAppWidgetSupported)
                    "setCharts" -> {
                        store.allowedCharts = (call.argument<List<String>>("allowed") ?: emptyList()).toSet()
                        result.success(true)
                    }
                    "pin" -> {
                        val id = call.argument<String>("id") ?: ""
                        if (id.startsWith("chart_")) return@setMethodCallHandler result.success(NxCharts.pin(context, id))
                        val cls = NxWidgets.providerOf(call.argument<String>("id") ?: "")
                        val m = AppWidgetManager.getInstance(context)
                        result.success(cls != null && m.isRequestPinAppWidgetSupported && m.requestPinAppWidget(ComponentName(context, cls), null, null))
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("widgets", e.message, null)
            }
        }
    }
}
