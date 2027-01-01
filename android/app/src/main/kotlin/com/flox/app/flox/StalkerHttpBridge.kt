package com.flox.app.flox

import android.app.Activity
import android.util.Log
import android.webkit.CookieManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.Executors

object StalkerHttpBridge {
    private const val CHANNEL_NAME = "com.omiatv/stalker_http"
    private const val MAX_REDIRECTS = 5
    private val executor = Executors.newCachedThreadPool()

    fun attach(activity: Activity, flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                if (call.method != "get") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.argument<String>("url")?.trim().orEmpty()
                if (url.isEmpty()) {
                    result.error("INVALID_URL", "Empty URL", null)
                    return@setMethodCallHandler
                }
                val rawHeaders = call.argument<Map<String, Any?>>("headers") ?: emptyMap()
                val headers = LinkedHashMap<String, String>()
                for ((k, v) in rawHeaders) {
                    val valStr = v?.toString()?.trim().orEmpty()
                    if (k.isNotBlank() && valStr.isNotEmpty()) {
                        headers[k.trim()] = valStr
                    }
                }
                val connectTimeoutMs =
                    (call.argument<Number>("connectTimeoutMs")?.toInt() ?: 15000)
                        .coerceIn(1000, 60000)
                val readTimeoutMs =
                    (call.argument<Number>("readTimeoutMs")?.toInt() ?: 20000)
                        .coerceIn(1000, 60000)

                executor.execute {
                    try {
                        val payload = executeGetWithRedirects(
                            initialUrl = url,
                            initialHeaders = headers,
                            connectTimeoutMs = connectTimeoutMs,
                            readTimeoutMs = readTimeoutMs,
                        )
                        activity.runOnUiThread { result.success(payload) }
                    } catch (e: SocketTimeoutException) {
                        activity.runOnUiThread {
                            result.error("TIMEOUT", e.message ?: "Request timed out", null)
                        }
                    } catch (e: Exception) {
                        activity.runOnUiThread {
                            result.error("HTTP_ERROR", e.message ?: "Native HTTP error", null)
                        }
                    }
                }
            }
    }

    private fun executeGetWithRedirects(
        initialUrl: String,
        initialHeaders: Map<String, String>,
        connectTimeoutMs: Int,
        readTimeoutMs: Int,
    ): Map<String, Any> {
        var currentUri = URI(initialUrl)
        val currentHeaders = LinkedHashMap<String, String>(initialHeaders)
        val cookieMap = parseCookieHeader(currentHeaders["Cookie"] ?: currentHeaders["cookie"])

        for (hop in 0..MAX_REDIRECTS) {
            try {
                val webCookies = CookieManager.getInstance().getCookie(currentUri.toString())
                if (!webCookies.isNullOrBlank()) {
                    for ((k, v) in parseCookieHeader(webCookies)) {
                        if (!cookieMap.containsKey(k)) {
                            cookieMap[k] = v
                        }
                    }
                }
            } catch (_: Exception) {
                // Ignore CookieManager errors on devices without WebView provider
            }
            if (cookieMap.isNotEmpty()) {
                currentHeaders["Cookie"] = cookieMap.entries.joinToString("; ") { "${it.key}=${it.value}" }
            }
            val conn = (currentUri.toURL().openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                instanceFollowRedirects = false
                connectTimeout = connectTimeoutMs
                readTimeout = readTimeoutMs
                useCaches = false
                for ((k, v) in currentHeaders) {
                    setRequestProperty(k, v)
                }
            }

            try {
                val statusCode = conn.responseCode
                val respHeaders = LinkedHashMap<String, String>()
                var locationHeader = ""

                for ((key, values) in conn.headerFields) {
                    if (key == null || values.isNullOrEmpty()) continue
                    val lowerKey = key.lowercase()
                    if (lowerKey == "set-cookie") {
                        for (rawCookie in values) {
                            val firstSeg = rawCookie.split(';').firstOrNull()?.trim().orEmpty()
                            val eqIdx = firstSeg.indexOf('=')
                            if (eqIdx > 0) {
                                val cName = firstSeg.substring(0, eqIdx).trim()
                                val cVal = firstSeg.substring(eqIdx + 1).trim()
                                if (cName.isNotEmpty() && cVal.isNotEmpty()) {
                                    cookieMap[cName] = cVal
                                }
                            }
                        }
                    }
                    val joined = values.joinToString(", ")
                    respHeaders[lowerKey] = joined
                    if (lowerKey == "location") {
                        locationHeader = values.first().trim()
                    }
                }

                val isRedirect = statusCode == 301 ||
                    statusCode == 302 ||
                    statusCode == 303 ||
                    statusCode == 307 ||
                    statusCode == 308

                if (isRedirect && locationHeader.isNotEmpty() && hop < MAX_REDIRECTS) {
                    currentUri = currentUri.resolve(locationHeader)
                    continue
                }

                val stream = if (statusCode >= 400) conn.errorStream else conn.inputStream
                val bytes = stream?.use { it.readBytes() } ?: ByteArray(0)
                val bodyStr = String(bytes, Charsets.UTF_8)
                val finalUrl = conn.url?.toString() ?: currentUri.toString()
                if (statusCode == 403) {
                    val snippet = bodyStr.replace(Regex("\\s+"), " ").trim().take(200)
                    Log.w(
                        "StalkerHttpBridge",
                        "HTTP $statusCode finalUrl=$finalUrl body[0..200]=$snippet",
                    )
                }
                return mapOf(
                    "statusCode" to statusCode,
                    "finalUrl" to finalUrl,
                    "body" to bodyStr,
                    "headers" to respHeaders,
                )
            } finally {
                conn.disconnect()
            }
        }

        throw SocketTimeoutException("Too many redirects from $initialUrl")
    }

    private fun parseCookieHeader(raw: String?): LinkedHashMap<String, String> {
        val map = LinkedHashMap<String, String>()
        if (raw.isNullOrBlank()) return map
        for (part in raw.split(';')) {
            val trimmed = part.trim()
            val eqIdx = trimmed.indexOf('=')
            if (eqIdx <= 0) continue
            val name = trimmed.substring(0, eqIdx).trim()
            val value = trimmed.substring(eqIdx + 1).trim()
            if (name.isNotEmpty() && value.isNotEmpty()) {
                map[name] = value
            }
        }
        return map
    }
}
