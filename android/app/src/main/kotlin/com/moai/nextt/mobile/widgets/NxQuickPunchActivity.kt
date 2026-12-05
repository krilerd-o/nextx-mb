package com.moai.nextt.mobile.widgets

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.widget.Button
import android.widget.ProgressBar
import android.widget.TextView
import com.moai.nextt.mobile.R
import org.json.JSONObject
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executors

/**
 * One-tap clock in / out from the ลงเวลา widget — a small native card over the home screen
 * (no Flutter engine, opens instantly):
 *   หาตำแหน่ง → POST /api/widgets/punch → ✓ "ลงเวลาเข้าสำเร็จ 08:52 · +5 คะแนน" → closes by itself.
 * Foreground while it works, so the app's normal "while using" location permission is enough.
 * No network: the punch is kept with its time and sent by NxWidgetRefreshJob when online.
 */
class NxQuickPunchActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val requestId = UUID.randomUUID().toString().replace("-", "")
    private var action = "in"
    private var finished = false
    private var locationCancel: CancellationSignal? = null

    private lateinit var title: TextView
    private lateinit var message: TextView
    private lateinit var check: TextView
    private lateinit var progress: ProgressBar
    private lateinit var openApp: Button
    private lateinit var close: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.nx_quick_punch)
        setFinishOnTouchOutside(false)
        action = if (intent.getStringExtra(EXTRA_ACTION) == "out") "out" else "in"
        title = findViewById(R.id.nx_qp_title)
        message = findViewById(R.id.nx_qp_message)
        check = findViewById(R.id.nx_qp_check)
        progress = findViewById(R.id.nx_qp_progress)
        openApp = findViewById(R.id.nx_qp_open)
        close = findViewById(R.id.nx_qp_close)
        close.setOnClickListener { done() }
        openApp.setOnClickListener {
            NxWidgets.openApp(this, "/hr/attendance", 9100).send()
            done()
        }
        title.setText(if (action == "in") R.string.nx_qp_title_in else R.string.nx_qp_title_out)
        start()
    }

    private fun start() {
        val store = NxWidgetStore(this)
        if (!store.signedIn) return fail(getString(R.string.nx_widget_sign_in), showOpen = true)
        val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!fine && !coarse) return fail(getString(R.string.nx_qp_no_permission), showOpen = true)
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        if (!lm.isLocationEnabled) return fail(getString(R.string.nx_qp_gps_off), showOpen = true)
        busy(getString(R.string.nx_qp_locating))
        findLocation(lm, fine) { loc -> punch(store, loc) }
    }

    /** Recent fix (< 2 min, ≤ 100 m) → at once; otherwise a fresh one with an 8 s limit; none → punch without. */
    @Suppress("MissingPermission")
    private fun findLocation(lm: LocationManager, fine: Boolean, cb: (Location?) -> Unit) {
        var delivered = false
        val deliver = { l: Location? ->
            if (!delivered) {
                delivered = true
                locationCancel?.cancel()
                cb(l)
            }
        }
        val providers = listOf(LocationManager.GPS_PROVIDER, "fused", LocationManager.NETWORK_PROVIDER).filter { lm.allProviders.contains(it) }
        val recent = providers.mapNotNull { p -> try { lm.getLastKnownLocation(p) } catch (_: Exception) { null } }
            .filter { SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos < 120_000_000_000L && it.accuracy <= 100f }
            .minByOrNull { it.accuracy }
        if (recent != null) return deliver(recent)
        val provider = when {
            fine && lm.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
            lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
            else -> providers.firstOrNull()
        } ?: return deliver(null)
        main.postDelayed({
            // GPS slow indoors: take the network fix / last known instead of waiting longer
            val fallback = providers.mapNotNull { p -> try { lm.getLastKnownLocation(p) } catch (_: Exception) { null } }.maxByOrNull { it.time }
            deliver(fallback)
        }, 8000)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                locationCancel = CancellationSignal()
                lm.getCurrentLocation(provider, locationCancel, mainExecutor) { deliver(it) }
            } else {
                @Suppress("DEPRECATION")
                lm.requestSingleUpdate(provider, { deliver(it) }, Looper.getMainLooper())
            }
        } catch (_: Exception) {
            deliver(null)
        }
    }

    private fun punch(store: NxWidgetStore, loc: Location?) {
        busy(getString(if (action == "in") R.string.nx_qp_sending_in else R.string.nx_qp_sending_out))
        val body = JSONObject()
            .put("action", action)
            .put("request_id", requestId)
            .put("work_mode", "office")
        if (loc != null) body.put("latitude", loc.latitude).put("longitude", loc.longitude).put("accuracy", loc.accuracy.toDouble())
        val tappedAt = Date()
        io.execute {
            var reply: NxWidgetApi.Reply? = null
            var offline = false
            for (attempt in 0..1) {
                try {
                    reply = NxWidgetApi.punch(store, body)
                    break
                } catch (_: IOException) {
                    offline = true
                    if (attempt == 0) SystemClock.sleep(800)
                }
            }
            val r = reply
            main.post {
                when {
                    r == null && offline -> queueOffline(store, body, tappedAt)
                    r == null -> fail(getString(R.string.nx_qp_failed), showOpen = true)
                    r.code in 200..299 -> success(store, r)
                    r.code == 401 -> fail(getString(R.string.nx_widget_sign_in), showOpen = true)
                    else -> fail(NxWidgetApi.message(r) ?: getString(R.string.nx_qp_failed), showOpen = r.code >= 500)
                }
            }
        }
    }

    private fun success(store: NxWidgetStore, r: NxWidgetApi.Reply) {
        val data = r.body?.optJSONObject("data")
        // the server stamps the punch now: the phone's clock is the time the user sees
        val time = SimpleDateFormat("HH:mm", Locale.US).format(Date())
        val parts = mutableListOf(time)
        val pts = data?.optJSONObject("points")?.optInt("total", 0) ?: 0
        if (pts > 0) parts.add(getString(R.string.nx_qp_points, pts))
        data?.optJSONObject("location_check")?.let { lc ->
            val place = lc.optJSONObject("place")?.optString("name")
            if (!place.isNullOrBlank()) parts.add(getString(if (lc.optBoolean("inside")) R.string.nx_qp_inside else R.string.nx_qp_outside, place))
        }
        store.markPunched(action)
        NxWidgets.redrawAll(this)
        NxWidgetRefreshJob.refreshNow(this)
        showResult(getString(if (action == "in") R.string.nx_qp_done_in else R.string.nx_qp_done_out), parts.joinToString(" · "), ok = true)
        main.postDelayed({ done() }, AUTO_CLOSE_MS)
    }

    private fun queueOffline(store: NxWidgetStore, body: JSONObject, tappedAt: Date) {
        val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(tappedAt)
        store.pendingPunches = store.pendingPunches.put(JSONObject(body.toString()).put("offline", true).put("client_time", iso))
        store.markPunched(action)
        NxWidgets.redrawAll(this)
        NxWidgetRefreshJob.refreshNow(this)
        showResult(getString(R.string.nx_qp_queued_title), getString(R.string.nx_qp_queued), ok = true)
        main.postDelayed({ done() }, AUTO_CLOSE_QUEUED_MS)
    }

    private fun busy(text: String) {
        progress.visibility = View.VISIBLE
        check.visibility = View.GONE
        message.text = text
        openApp.visibility = View.GONE
        close.visibility = View.GONE
    }

    private fun showResult(head: String, detail: String, ok: Boolean) {
        progress.visibility = View.GONE
        check.visibility = View.VISIBLE
        check.text = if (ok) "✓" else "!"
        check.setBackgroundResource(if (ok) R.drawable.nx_qp_ok else R.drawable.nx_qp_bad)
        title.text = head
        message.text = detail
    }

    private fun fail(text: String, showOpen: Boolean) {
        showResult(getString(R.string.nx_qp_failed_title), text, ok = false)
        openApp.visibility = if (showOpen) View.VISIBLE else View.GONE
        close.visibility = View.VISIBLE
    }

    private fun done() {
        if (finished) return
        finished = true
        locationCancel?.cancel()
        finishAndRemoveTask()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        io.shutdown()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_ACTION = "action"
        /** Same as the app's PunchSheetTiming. */
        const val AUTO_CLOSE_MS = 1100L
        const val AUTO_CLOSE_QUEUED_MS = 2200L
    }
}
