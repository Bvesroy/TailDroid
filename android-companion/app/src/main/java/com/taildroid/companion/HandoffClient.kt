package com.taildroid.companion

import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.charset.StandardCharsets
import java.time.Instant
import java.util.UUID
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

object HandoffClient {
    private const val CONNECT_TIMEOUT_MS = 5_000
    private const val READ_TIMEOUT_MS = 5_000
    private val URL_REGEX = Regex("""https?://[^\s<>"']+""", RegexOption.IGNORE_CASE)

    /**
     * Extracts and validates an http or https URL from shared text.
     * Returns null if no valid http/https URL with a non-blank host is found.
     */
    fun extractValidHttpUrl(rawText: String?): String? {
        if (rawText.isNullOrBlank()) return null
        val trimmed = rawText.trim()
        val candidate = if (
            trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true)
        ) {
            trimmed.split(Regex("\\s+"), limit = 2).first()
        } else {
            URL_REGEX.find(trimmed)?.value ?: return null
        }

        val uri = runCatching { Uri.parse(candidate) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        if (scheme != "http" && scheme != "https") return null
        if (uri.host.isNullOrBlank()) return null
        return uri.toString()
    }

    fun buildPayloadJson(
        urlString: String,
        title: String? = null,
        sourceApp: String? = null
    ): String {
        return JSONObject().apply {
            put("id", UUID.randomUUID().toString())
            put("urlString", urlString)
            if (!title.isNullOrBlank()) put("title", title)
            put("direction", "androidToMac")
            if (!sourceApp.isNullOrBlank()) put("sourceApp", sourceApp)
            put("timestamp", Instant.now().toString())
        }.toString()
    }

    fun computeHmacSha256Hex(secret: String, payloadBytes: ByteArray): String {
        val mac = Mac.getInstance("HmacSHA256")
        val keySpec = SecretKeySpec(secret.toByteArray(StandardCharsets.UTF_8), "HmacSHA256")
        mac.init(keySpec)
        val digest = mac.doFinal(payloadBytes)
        return digest.joinToString("") { byte -> "%02x".format(byte) }
    }

    /**
     * Signs the JSON handoff payload with HMAC-SHA256 and POSTs it over TCP
     * to macTailscaleIp:28766.
     */
    suspend fun sendHandoff(
        macTailscaleIp: String,
        sharedSecret: String,
        urlString: String,
        title: String? = null,
        sourceApp: String? = null
    ): Result<Unit> = withContext(Dispatchers.IO) {
        runCatching {
            require(macTailscaleIp.isNotBlank()) { "Mac Tailscale IP is not configured." }
            require(sharedSecret.isNotBlank()) { "Pairing shared secret is not configured." }

            val json = buildPayloadJson(urlString = urlString, title = title, sourceApp = sourceApp)
            val bodyBytes = json.toByteArray(StandardCharsets.UTF_8)
            val signatureHex = computeHmacSha256Hex(sharedSecret, bodyBytes)

            Socket().use { socket ->
                socket.soTimeout = READ_TIMEOUT_MS
                socket.connect(
                    InetSocketAddress(macTailscaleIp, CompanionConfig.HANDOFF_TCP_PORT),
                    CONNECT_TIMEOUT_MS
                )

                val headers = buildString {
                    append("POST /handoff HTTP/1.1\r\n")
                    append("Host: ").append(macTailscaleIp).append(':').append(CompanionConfig.HANDOFF_TCP_PORT).append("\r\n")
                    append("Content-Type: application/json; charset=utf-8\r\n")
                    append("Content-Length: ").append(bodyBytes.size).append("\r\n")
                    append("X-TailDroid-Signature: sha256=").append(signatureHex).append("\r\n")
                    append("Connection: close\r\n")
                    append("\r\n")
                }.toByteArray(StandardCharsets.US_ASCII)

                val out = socket.getOutputStream()
                out.write(headers)
                out.write(bodyBytes)
                out.flush()

                val reader = BufferedReader(InputStreamReader(socket.getInputStream(), StandardCharsets.US_ASCII))
                val statusLine = reader.readLine()
                    ?: error("No response received from Mac handoff receiver.")
                val statusCode = statusLine.split(" ").getOrNull(1)?.toIntOrNull()
                    ?: error("Malformed HTTP response: $statusLine")
                if (statusCode !in 200..299) {
                    error("Mac handoff receiver returned HTTP $statusCode ($statusLine)")
                }
            }
        }
    }
}
