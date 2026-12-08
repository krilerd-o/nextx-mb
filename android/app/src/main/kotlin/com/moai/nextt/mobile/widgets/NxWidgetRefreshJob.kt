package com.moai.nextt.mobile.widgets

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.PowerManager
import org.json.JSONArray
import java.util.concurrent.Executors

/**
 * Refreshes the placed widgets (JobScheduler, built into Android — no extra library):
 *  - every 15 min, only with a network and not on low battery; skipped while battery saver is on
 *    (a punch waiting for the network is still sent),
 *  - right away after a widget is added / the ⟳ button / a punch / the app writes data.
 * One GET /api/widgets/data for every placed section (ETag → 304 when nothing changed).
 * Also sends punches that were made without a network.
 */
class NxWidgetRefreshJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        IO.execute {
            try {
                run(applicationContext, periodic = params.jobId == JOB_PERIODIC)
            } catch (e: Exception) {
                // no connection, DNS, TLS, timeout …: the widget says so instead of "loading" forever
                android.util.Log.w(TAG, "refresh failed: ${e.javaClass.simpleName} ${e.message}")
                NxWidgetStore(applicationContext).recordError(0, e.javaClass.simpleName)
                NxWidgets.redrawAll(applicationContext)
            } finally {
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true

    companion object {
        private const val TAG = "NxWidgets"
        private const val JOB_PERIODIC = 7301
        private const val JOB_NOW = 7302
        private val IO = Executors.newSingleThreadExecutor()

        private fun scheduler(context: Context) = context.getSystemService(JobScheduler::class.java)

        /** Periodic refresh (kept while widgets are placed). */
        fun schedule(context: Context) {
            val js = scheduler(context) ?: return
            if (js.getPendingJob(JOB_PERIODIC) != null) return
            js.schedule(
                JobInfo.Builder(JOB_PERIODIC, ComponentName(context, NxWidgetRefreshJob::class.java))
                    .setPeriodic(15 * 60_000L, 5 * 60_000L)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setRequiresBatteryNotLow(true)
                    .build()
            )
        }

        /** As soon as there is a network. */
        fun refreshNow(context: Context) {
            val js = scheduler(context) ?: return
            js.schedule(
                JobInfo.Builder(JOB_NOW, ComponentName(context, NxWidgetRefreshJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setOverrideDeadline(10 * 60_000L)
                    .build()
            )
        }

        fun cancel(context: Context) {
            scheduler(context)?.apply {
                cancel(JOB_PERIODIC)
                cancel(JOB_NOW)
            }
        }

        /** Battery saver on → the background refresh waits (a tap, a punch or the app still refresh). */
        fun skipForBatterySaver(context: Context, periodic: Boolean): Boolean =
            periodic && context.getSystemService(PowerManager::class.java)?.isPowerSaveMode == true

        /** The refresh itself (worker thread). */
        fun run(context: Context, periodic: Boolean = false) {
            val store = NxWidgetStore(context)
            if (!store.signedIn) {
                NxWidgets.redrawAll(context)
                return
            }
            sendPendingPunches(store)
            if (skipForBatterySaver(context, periodic)) return
            val ids = NxWidgets.placedSections(context)
            if (ids.isEmpty()) return
            val key = ids.joinToString(",")
            val etag = if (store.lastIds == key) store.etag else null
            val r = NxWidgetApi.fetchData(store, ids, etag)
            when {
                r.code == 200 -> {
                    val list = r.body?.optJSONObject("data")?.optJSONArray("list") ?: JSONArray()
                    store.savePayloads(list)
                    store.etag = r.etag
                    store.lastIds = key
                }
                r.code == 304 -> store.clearError()
                r.code == 401 -> store.clear() // token revoked (logout elsewhere / account closed)
                else -> {
                    // 403 / 429 / 5xx: kept for the widget and the app to show (was silent → "loading" forever)
                    android.util.Log.w(TAG, "refresh HTTP ${r.code}: ${NxWidgetApi.message(r)}")
                    store.recordError(r.code, NxWidgetApi.message(r))
                }
            }
            NxWidgets.redrawAll(context)
        }

        /** Offline punches, oldest first; a business answer (4xx) drops it, a network error keeps it. */
        private fun sendPendingPunches(store: NxWidgetStore) {
            val pending = store.pendingPunches
            if (pending.length() == 0) return
            val left = JSONArray()
            for (i in 0 until pending.length()) {
                val p = pending.optJSONObject(i) ?: continue
                try {
                    val r = NxWidgetApi.punch(store, p)
                    if (r.code >= 500 || r.code == 429) left.put(p)
                } catch (_: Exception) {
                    left.put(p)
                }
            }
            store.pendingPunches = left
        }
    }
}
