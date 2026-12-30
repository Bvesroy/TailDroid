package com.taildroid.companion

import android.content.Context
import androidx.core.content.pm.PackageInfoCompat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

sealed class UpdateCheckResult {
    object UpToDate : UpdateCheckResult()
    data class UpdateAvailable(val versionName: String, val apkUrl: String) : UpdateCheckResult()
    data class Error(val message: String) : UpdateCheckResult()
}

object UpdateChecker {
    const val DEFAULT_MANIFEST_URL = "https://vercel-hub-beryl.vercel.app/api/manifest"

    private const val PREFS_NAME = "taildroid_companion_prefs"
    private const val KEY_MANIFEST_URL = "ota_manifest_url"
    private const val CONNECT_TIMEOUT_MS = 8_000
    private const val READ_TIMEOUT_MS = 8_000

    fun getManifestUrl(context: Context): String {
        val override = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_MANIFEST_URL, null)
            ?.trim()
        return if (!override.isNullOrEmpty()) override else DEFAULT_MANIFEST_URL
    }

    fun setManifestUrl(context: Context, url: String?) {
        val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
        val trimmed = url?.trim()
        if (trimmed.isNullOrEmpty()) {
            editor.remove(KEY_MANIFEST_URL)
        } else {
            editor.putString(KEY_MANIFEST_URL, trimmed)
        }
        editor.apply()
    }

    suspend fun checkForUpdate(context: Context): UpdateCheckResult =
        checkForUpdate(context, getManifestUrl(context))

    suspend fun checkForUpdate(
        context: Context,
        manifestUrl: String
    ): UpdateCheckResult = withContext(Dispatchers.IO) {
        var connection: HttpURLConnection? = null
        try {
            val url = URL(manifestUrl)
            connection = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = CONNECT_TIMEOUT_MS
                readTimeout = READ_TIMEOUT_MS
                setRequestProperty("Accept", "application/json")
            }

            val responseCode = connection.responseCode
            if (responseCode !in 200..299) {
                return@withContext UpdateCheckResult.Error("HTTP $responseCode")
            }

            val body = connection.inputStream.bufferedReader().use { it.readText() }
            val json = JSONObject(body)

            val remoteVersionCode = json.optLong("companionVersionCode", -1L)
            if (remoteVersionCode < 0L) {
                return@withContext UpdateCheckResult.Error("Invalid manifest: missing companionVersionCode")
            }

            val remoteVersionName = json.optString("companionVersionName", "").trim()
            val apkUrl = json.optString("apkUrl", "").trim()

            val packageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            val currentVersionCode = PackageInfoCompat.getLongVersionCode(packageInfo)

            if (remoteVersionCode > currentVersionCode) {
                if (!apkUrl.startsWith("https://") && !apkUrl.startsWith("http://")) {
                    return@withContext UpdateCheckResult.Error("Invalid APK URL in manifest")
                }
                val displayVersion = remoteVersionName.ifBlank { remoteVersionCode.toString() }
                UpdateCheckResult.UpdateAvailable(displayVersion, apkUrl)
            } else {
                UpdateCheckResult.UpToDate
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            UpdateCheckResult.Error(e.message ?: "Update check failed")
        } finally {
            connection?.disconnect()
        }
    }
}
