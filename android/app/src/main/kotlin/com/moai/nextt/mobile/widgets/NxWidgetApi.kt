package com.moai.nextt.mobile.widgets

import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** Small HTTP client for /api/widgets/… (no extra library; called off the main thread only). */
object NxWidgetApi {
    class Reply(val code: Int, val body: JSONObject?, val etag: String?)

    private fun open(store: NxWidgetStore, path: String, method: String): HttpURLConnection {
        val base = store.baseUrl ?: throw IOException("no server")
        val c = URL(base + path).openConnection() as HttpURLConnection
        c.requestMethod = method
        c.connectTimeout = 8000
        c.readTimeout = 10000
        c.setRequestProperty("Authorization", "Widget ${store.token}")
        c.setRequestProperty("Accept", "application/json")
        c.setRequestProperty("X-Nextx-Client", "mobile")
        c.setRequestProperty("Accept-Language", store.lang)
        return c
    }

    private fun read(c: HttpURLConnection): Reply {
        val code = c.responseCode
        val stream = if (code >= 400) c.errorStream else if (code == 304) null else c.inputStream
        val text = stream?.bufferedReader()?.use { it.readText() }
        val json = try { if (text.isNullOrBlank()) null else JSONObject(text) } catch (_: Exception) { null }
        val etag = c.getHeaderField("ETag")
        c.disconnect()
        return Reply(code, json, etag)
    }

    /** GET /api/widgets/data — 304 when nothing changed since [etag]. */
    fun fetchData(store: NxWidgetStore, ids: List<String>, etag: String?): Reply {
        val q = "ids=" + URLEncoder.encode(ids.joinToString(","), "UTF-8") + "&lang=" + store.lang
        val c = open(store, "/api/widgets/data?$q", "GET")
        if (!etag.isNullOrBlank()) c.setRequestProperty("If-None-Match", etag)
        return read(c)
    }

    /** POST /api/widgets/punch (the server answers a repeated request_id with the first answer). */
    fun punch(store: NxWidgetStore, body: JSONObject): Reply {
        val c = open(store, "/api/widgets/punch", "POST")
        c.doOutput = true
        c.setRequestProperty("Content-Type", "application/json; charset=utf-8")
        c.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
        return read(c)
    }

    /** Server error text from an envelope. */
    fun message(r: Reply): String? = r.body?.optString("message")?.takeIf { it.isNotBlank() }
        ?: r.body?.optJSONObject("data")?.optString("message")?.takeIf { it.isNotBlank() }
}
