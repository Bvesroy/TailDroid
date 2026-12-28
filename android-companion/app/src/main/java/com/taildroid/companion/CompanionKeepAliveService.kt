package com.taildroid.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

data class BridgeUiState(
    val isRunning: Boolean = false,
    val isConnected: Boolean = false,
    val activeMacHost: String? = null,
    val statusMessage: String = "Bridge: Stopped"
)

object BridgeStatusRepository {
    private val _state = MutableStateFlow(BridgeUiState())
    val state: StateFlow<BridgeUiState> = _state.asStateFlow()

    fun update(transform: (BridgeUiState) -> BridgeUiState) {
        _state.value = transform(_state.value)
    }

    fun reset() {
        _state.value = BridgeUiState()
    }
}

class CompanionKeepAliveService : Service() {

    companion object {
        const val ACTION_START = "com.taildroid.companion.action.START_BRIDGE"
        const val ACTION_STOP = "com.taildroid.companion.action.STOP_BRIDGE"
        const val ACTION_SEND_CLIPBOARD = "com.taildroid.companion.action.SEND_CLIPBOARD"

        const val BRIDGE_TCP_PORT = 28768
        private const val TAILDROID_NSD_SERVICE_TYPE = "_taildroid._tcp."
        private const val CHANNEL_ID = "taildroid_bridge_channel"
        private const val NOTIFICATION_ID = 1002
        private const val CONNECT_TIMEOUT_MS = 5_000
        private const val HEARTBEAT_INTERVAL_MS = 15_000L
        private const val MIN_BACKOFF_MS = 2_000L
        private const val MAX_BACKOFF_MS = 30_000L
        private const val MAX_CLIPBOARD_BYTES = 64 * 1024

        fun startIntent(context: Context): Intent =
            Intent(context, CompanionKeepAliveService::class.java).apply { action = ACTION_START }

        fun stopIntent(context: Context): Intent =
            Intent(context, CompanionKeepAliveService::class.java).apply { action = ACTION_STOP }

        fun sendClipboardToMac(context: Context) {
            val intent = Intent(context, CompanionKeepAliveService::class.java).apply {
                action = ACTION_SEND_CLIPBOARD
            }
            context.startService(intent)
        }
    }

    private val isRunning = AtomicBoolean(false)
    private val discoveredMacHost = AtomicReference<String?>(null)
    private val discoveredServiceName = AtomicReference<String?>(null)
    private val activeWriter = AtomicReference<BufferedWriter?>(null)
    private val lastRemoteClipboard = AtomicReference<String?>(null)
    private val writeMutex = Mutex()

    private var serviceScope: CoroutineScope? = null
    private var bridgeJob: Job? = null
    private var nsdManager: NsdManager? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var activeSocket: Socket? = null
    private var clipboardManager: ClipboardManager? = null

    private val clipboardListener = ClipboardManager.OnPrimaryClipChangedListener {
        val text = readPrimaryClipText() ?: return@OnPrimaryClipChangedListener
        if (text == lastRemoteClipboard.get()) {
            return@OnPrimaryClipChangedListener
        }
        lastRemoteClipboard.set(null)
        sendClipboardText(text)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> stopBridgeAndSelf()
            ACTION_SEND_CLIPBOARD -> handleSendClipboardAction()
            ACTION_START, null -> startBridge()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        cleanupResources()
        super.onDestroy()
    }

    private fun startBridge() {
        if (!isRunning.compareAndSet(false, true)) {
            return
        }

        createNotificationChannel()
        ServiceCompat.startForeground(
            this,
            NOTIFICATION_ID,
            buildNotification(),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        )

        BridgeStatusRepository.update {
            it.copy(
                isRunning = true,
                isConnected = false,
                statusMessage = "Bridge: Discovering Mac..."
            )
        }

        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        serviceScope = scope

        registerClipboardListener()
        startNsdDiscovery()

        bridgeJob = scope.launch {
            runBridgeLoop(scope)
        }
    }

    private fun stopBridgeAndSelf() {
        cleanupResources()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun cleanupResources() {
        isRunning.set(false)
        unregisterClipboardListener()
        stopNsdDiscovery()
        activeWriter.set(null)
        runCatching { activeSocket?.close() }
        activeSocket = null
        bridgeJob?.cancel()
        bridgeJob = null
        serviceScope?.cancel()
        serviceScope = null
        BridgeStatusRepository.reset()
    }

    private suspend fun runBridgeLoop(scope: CoroutineScope) {
        var backoffMs = MIN_BACKOFF_MS

        while (scope.isActive && isRunning.get()) {
            val targetHost = resolveTargetHost()
            if (targetHost.isBlank()) {
                BridgeStatusRepository.update {
                    it.copy(
                        isRunning = true,
                        isConnected = false,
                        activeMacHost = null,
                        statusMessage = "Bridge: Waiting for Mac IP or Bonjour"
                    )
                }
                delay(backoffMs)
                backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
                continue
            }

            BridgeStatusRepository.update {
                it.copy(
                    isRunning = true,
                    isConnected = false,
                    activeMacHost = targetHost,
                    statusMessage = "Bridge: Connecting to $targetHost:$BRIDGE_TCP_PORT..."
                )
            }

            var socket: Socket? = null
            try {
                socket = Socket().apply {
                    tcpNoDelay = true
                    keepAlive = true
                    connect(InetSocketAddress(targetHost, BRIDGE_TCP_PORT), CONNECT_TIMEOUT_MS)
                }
                activeSocket = socket
                backoffMs = MIN_BACKOFF_MS

                BridgeStatusRepository.update {
                    it.copy(
                        isRunning = true,
                        isConnected = true,
                        activeMacHost = targetHost,
                        statusMessage = "Bridge: Connected ($targetHost)"
                    )
                }

                val writer = BufferedWriter(
                    OutputStreamWriter(socket.getOutputStream(), Charsets.UTF_8)
                )
                activeWriter.set(writer)
                val reader = BufferedReader(
                    InputStreamReader(socket.getInputStream(), Charsets.UTF_8)
                )

                // Send initial status immediately on connect.
                sendStatusLine(writer, "adbPortUpdate")

                val heartbeatJob = scope.launch {
                    while (isActive && isRunning.get() && !socket.isClosed) {
                        delay(HEARTBEAT_INTERVAL_MS)
                        sendStatusLine(writer, "heartbeat")
                    }
                }

                try {
                    while (scope.isActive && isRunning.get()) {
                        val line = reader.readLine() ?: break
                        if (line.isBlank()) continue
                        handleIncomingLine(line, writer)
                    }
                } finally {
                    heartbeatJob.cancel()
                    activeWriter.compareAndSet(writer, null)
                }
            } catch (_: Exception) {
                // Connection failed or dropped; retry with exponential backoff.
            } finally {
                runCatching { socket?.close() }
                if (activeSocket === socket) {
                    activeSocket = null
                }
            }

            if (!scope.isActive || !isRunning.get()) {
                break
            }

            BridgeStatusRepository.update {
                it.copy(
                    isRunning = true,
                    isConnected = false,
                    statusMessage = "Bridge: Reconnecting in ${backoffMs / 1000}s..."
                )
            }
            delay(backoffMs)
            backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
        }
    }

    private fun resolveTargetHost(): String {
        val bonjourHost = discoveredMacHost.get()?.trim().orEmpty()
        if (bonjourHost.isNotEmpty()) {
            return bonjourHost
        }
        return CompanionConfig.load(this).macHost.trim()
    }

    private suspend fun sendStatusLine(writer: BufferedWriter, type: String) {
        val adbPort = AdbBeaconSender.discoverAdbTlsPort(this) ?: 5555
        val (localIp, tailscaleIp) = resolveDeviceIps()
        val payload = JSONObject().apply {
            put("type", type)
            put("deviceName", Build.DEVICE)
            put("model", Build.MODEL)
            put("localIP", localIp ?: JSONObject.NULL)
            put("tailscaleIP", tailscaleIp ?: JSONObject.NULL)
            put("adbPort", adbPort)
            put("timestamp", DateTimeFormatter.ISO_INSTANT.format(Instant.now()))
        }.toString()

        writeMutex.withLock {
            writer.write(payload)
            writer.newLine()
            writer.flush()
        }
    }

    private suspend fun handleIncomingLine(line: String, writer: BufferedWriter) {
        val json = runCatching { JSONObject(line) }.getOrNull() ?: return
        when (json.optString("type", "")) {
            "enableWirelessADB" -> {
                val enabled = AdbBeaconSender.enableWirelessDebugging(this, true)
                if (enabled) {
                    delay(800L)
                }
                sendStatusLine(writer, "adbPortUpdate")
            }

            "urlHandoff" -> {
                val url = json.optString("url", "").trim()
                if (isValidHttpUrl(url)) {
                    val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    runCatching { startActivity(viewIntent) }
                }
            }

            "clipboardSync" -> {
                val text = when {
                    json.has("payload") -> json.optString("payload", "")
                    json.has("text") -> json.optString("text", "")
                    else -> json.optString("content", "")
                }
                if (text.isNotEmpty()) {
                    lastRemoteClipboard.set(text)
                    withContext(Dispatchers.Main) {
                        runCatching {
                            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                            clipboard?.setPrimaryClip(ClipData.newPlainText("TailDroid", text))
                        }
                    }
                }
            }
        }
    }

    private fun registerClipboardListener() {
        if (clipboardManager != null) return
        val manager = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
        clipboardManager = manager
        runCatching { manager.addPrimaryClipChangedListener(clipboardListener) }
    }

    private fun unregisterClipboardListener() {
        val manager = clipboardManager ?: return
        runCatching { manager.removePrimaryClipChangedListener(clipboardListener) }
        clipboardManager = null
    }

    private fun readPrimaryClipText(): String? {
        val manager = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return null
        val clip = manager.primaryClip ?: return null
        if (clip.itemCount <= 0) return null
        val text = clip.getItemAt(0).coerceToText(this)?.toString() ?: return null
        if (text.isBlank()) return null
        if (text.toByteArray(Charsets.UTF_8).size > MAX_CLIPBOARD_BYTES) return null
        return text
    }

    private fun handleSendClipboardAction() {
        val text = readPrimaryClipText()
        if (text == null) {
            if (!isRunning.get()) {
                stopSelf()
            }
            return
        }
        sendClipboardText(text, stopWhenDoneIfNotRunning = true)
    }

    private fun sendClipboardText(text: String, stopWhenDoneIfNotRunning: Boolean = false) {
        val payload = JSONObject().apply {
            put("type", "clipboardSync")
            put("deviceName", Build.DEVICE)
            put("model", Build.MODEL)
            put("payload", text)
            put("timestamp", DateTimeFormatter.ISO_INSTANT.format(Instant.now()))
        }.toString()

        val existingScope = serviceScope
        if (existingScope != null && isRunning.get()) {
            existingScope.launch {
                val writer = activeWriter.get()
                if (writer != null) {
                    runCatching {
                        writeMutex.withLock {
                            writer.write(payload)
                            writer.newLine()
                            writer.flush()
                        }
                    }
                } else {
                    sendOneShotTcpLine(payload)
                }
            }
        } else {
            CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
                try {
                    sendOneShotTcpLine(payload)
                } finally {
                    if (stopWhenDoneIfNotRunning && !isRunning.get()) {
                        stopSelf()
                    }
                }
            }
        }
    }

    private fun sendOneShotTcpLine(payload: String) {
        val targetHost = resolveTargetHost()
        if (targetHost.isBlank()) return
        runCatching {
            Socket().use { socket ->
                socket.tcpNoDelay = true
                socket.connect(InetSocketAddress(targetHost, BRIDGE_TCP_PORT), CONNECT_TIMEOUT_MS)
                val writer = BufferedWriter(
                    OutputStreamWriter(socket.getOutputStream(), Charsets.UTF_8)
                )
                writer.write(payload)
                writer.newLine()
                writer.flush()
            }
        }
    }

    private fun isValidHttpUrl(url: String): Boolean {
        if (url.isBlank()) return false
        val uri = runCatching { Uri.parse(url) }.getOrNull() ?: return false
        val scheme = uri.scheme?.lowercase() ?: return false
        return (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank()
    }

    @Suppress("DEPRECATION")
    private fun startNsdDiscovery() {
        val manager = applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        nsdManager = manager

        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) = Unit

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                runCatching {
                    manager.resolveService(
                        serviceInfo,
                        object : NsdManager.ResolveListener {
                            override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) = Unit

                            override fun onServiceResolved(resolved: NsdServiceInfo) {
                                val host = resolved.host?.hostAddress?.trim()
                                if (!host.isNullOrEmpty()) {
                                    discoveredMacHost.set(host)
                                    discoveredServiceName.set(resolved.serviceName)
                                }
                            }
                        }
                    )
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                val lostName = serviceInfo.serviceName
                if (!lostName.isNullOrEmpty() && lostName == discoveredServiceName.get()) {
                    discoveredMacHost.set(null)
                    discoveredServiceName.set(null)
                }
            }

            override fun onDiscoveryStopped(serviceType: String) = Unit

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) = Unit

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
        }

        discoveryListener = listener
        runCatching {
            manager.discoverServices(
                TAILDROID_NSD_SERVICE_TYPE,
                NsdManager.PROTOCOL_DNS_SD,
                listener
            )
        }
    }

    private fun stopNsdDiscovery() {
        val manager = nsdManager
        val listener = discoveryListener
        if (manager != null && listener != null) {
            runCatching { manager.stopServiceDiscovery(listener) }
        }
        discoveryListener = null
        nsdManager = null
    }

    private fun resolveDeviceIps(): Pair<String?, String?> {
        var localIp: String? = null
        var tailscaleIp: String? = null

        runCatching {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return@runCatching
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                val ifaceName = iface.name.orEmpty().lowercase()
                val addrs = iface.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr !is Inet4Address || addr.isLoopbackAddress) continue
                    val host = addr.hostAddress ?: continue
                    if (isTailscaleAddress(addr, ifaceName)) {
                        if (tailscaleIp == null) tailscaleIp = host
                    } else if (addr.isSiteLocalAddress && !ifaceName.startsWith("tun")) {
                        if (localIp == null) localIp = host
                    }
                }
            }
        }
        return localIp to tailscaleIp
    }

    private fun isTailscaleAddress(addr: Inet4Address, ifaceName: String): Boolean {
        val bytes = addr.address
        val first = bytes[0].toInt() and 0xFF
        val second = bytes[1].toInt() and 0xFF
        val isCgnat = first == 100 && second in 64..127
        return isCgnat || ifaceName.contains("tailscale")
    }

    private fun createNotificationChannel() {
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.bridge_channel_name),
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = getString(R.string.bridge_channel_desc)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(getString(R.string.bridge_notification_title))
            .setContentIntent(openAppIntent)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()
    }
}
