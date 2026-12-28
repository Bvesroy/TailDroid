package com.taildroid.companion

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.provider.Settings
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume

object AdbBeaconSender {

    private const val ADB_TLS_SERVICE_TYPE = "_adb-tls-connect._tcp."
    private const val DEFAULT_ADB_PORT = 5555
    private const val NSD_TIMEOUT_MS = 2000L

    fun hasWriteSecureSettings(context: Context): Boolean =
        ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.WRITE_SECURE_SETTINGS
        ) == PackageManager.PERMISSION_GRANTED

    fun isWirelessDebuggingEnabled(context: Context): Boolean =
        runCatching {
            Settings.Global.getInt(context.contentResolver, "adb_wifi_enabled", 0) == 1
        }.getOrDefault(false)

    fun enableWirelessDebugging(context: Context, enable: Boolean = true): Boolean {
        if (!hasWriteSecureSettings(context)) {
            return false
        }
        return try {
            Settings.Global.putInt(
                context.contentResolver,
                "adb_wifi_enabled",
                if (enable) 1 else 0
            )
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    suspend fun discoverAdbTlsPort(context: Context): Int? = withContext(Dispatchers.IO) {
        val localIps = collectLocalIpv4Addresses().toSet()
        val nsdPort = withTimeoutOrNull(NSD_TIMEOUT_MS) {
            discoverPortViaNsd(context, localIps)
        }
        if (nsdPort != null && nsdPort > 0) {
            return@withContext nsdPort
        }

        val settingsPort = runCatching {
            Settings.Global.getInt(context.contentResolver, "adb_wifi_port", -1)
        }.getOrNull()?.takeIf { it > 0 }

        settingsPort ?: DEFAULT_ADB_PORT
    }

    suspend fun sendBeaconToMac(
        context: Context,
        macHost: String,
        adbPortOverride: Int? = null
    ): Boolean = withContext(Dispatchers.IO) {
        val adbPort = adbPortOverride ?: discoverAdbTlsPort(context) ?: DEFAULT_ADB_PORT
        val (localIp, tailscaleIp) = resolveDeviceIps()
        val payload = JSONObject().apply {
            put("deviceName", Build.DEVICE)
            put("model", Build.MODEL)
            put("localIP", localIp ?: JSONObject.NULL)
            put("tailscaleIP", tailscaleIp ?: JSONObject.NULL)
            put("adbPort", adbPort)
            put("timestamp", DateTimeFormatter.ISO_INSTANT.format(Instant.now()))
        }.toString()

        val bytes = payload.toByteArray(Charsets.UTF_8)
        var anySent = false

        DatagramSocket().use { socket ->
            socket.soTimeout = 1500

            val trimmedHost = macHost.trim()
            if (trimmedHost.isNotEmpty()) {
                runCatching {
                    val target = InetAddress.getByName(trimmedHost)
                    val packet = DatagramPacket(
                        bytes,
                        bytes.size,
                        target,
                        CompanionConfig.ADB_BEACON_UDP_PORT
                    )
                    socket.send(packet)
                    anySent = true
                }
            }

            if (isOnLan(context) || localIp != null) {
                runCatching {
                    socket.broadcast = true
                    val broadcastAddr = InetAddress.getByName("255.255.255.255")
                    val packet = DatagramPacket(
                        bytes,
                        bytes.size,
                        broadcastAddr,
                        CompanionConfig.ADB_BEACON_UDP_PORT
                    )
                    socket.send(packet)
                    anySent = true
                }
            }
        }

        anySent
    }

    @Suppress("DEPRECATION")
    private suspend fun discoverPortViaNsd(
        context: Context,
        localIps: Set<String>
    ): Int? = suspendCancellableCoroutine { cont ->
        val nsdManager = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
        if (nsdManager == null) {
            if (cont.isActive) cont.resume(null)
            return@suspendCancellableCoroutine
        }

        val stopped = AtomicBoolean(false)
        val resumed = AtomicBoolean(false)
        var discoveryListener: NsdManager.DiscoveryListener? = null

        fun stopDiscovery() {
            if (stopped.compareAndSet(false, true)) {
                discoveryListener?.let { listener ->
                    runCatching { nsdManager.stopServiceDiscovery(listener) }
                }
            }
        }

        fun finish(port: Int?) {
            if (resumed.compareAndSet(false, true)) {
                stopDiscovery()
                if (cont.isActive) {
                    cont.resume(port)
                }
            }
        }

        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) = Unit

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (resumed.get()) return
                nsdManager.resolveService(
                    serviceInfo,
                    object : NsdManager.ResolveListener {
                        override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) = Unit

                        override fun onServiceResolved(resolved: NsdServiceInfo) {
                            if (resumed.get()) return
                            val port = resolved.port
                            val hostAddress = resolved.host?.hostAddress
                            val matchesLocal = localIps.isEmpty() ||
                                (hostAddress != null && localIps.contains(hostAddress))
                            if (port > 0 && matchesLocal) {
                                finish(port)
                            }
                        }
                    }
                )
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) = Unit

            override fun onDiscoveryStopped(serviceType: String) = Unit

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                finish(null)
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopped.set(true)
            }
        }

        discoveryListener = listener
        cont.invokeOnCancellation { stopDiscovery() }

        try {
            nsdManager.discoverServices(
                ADB_TLS_SERVICE_TYPE,
                NsdManager.PROTOCOL_DNS_SD,
                listener
            )
        } catch (_: Exception) {
            finish(null)
        }
    }

    private fun isOnLan(context: Context): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        val active = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(active) ?: return false
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    private fun collectLocalIpv4Addresses(): List<String> {
        val result = mutableListOf<String>()
        runCatching {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return@runCatching
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                val addrs = iface.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        addr.hostAddress?.let { result.add(it) }
                    }
                }
            }
        }
        return result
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
}
