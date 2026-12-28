package com.taildroid.companion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.UserManager
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class BootReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action !in SUPPORTED_ACTIONS) return

        val userManager = context.getSystemService(UserManager::class.java)
        if (userManager != null && !userManager.isUserUnlocked) {
            return
        }

        val pendingResult = goAsync()
        val appContext = context.applicationContext

        if (action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            runCatching {
                val serviceIntent = CompanionKeepAliveService.startIntent(appContext)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    ContextCompat.startForegroundService(appContext, serviceIntent)
                } else {
                    appContext.startService(serviceIntent)
                }
            }
        }

        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            try {
                val settings = CompanionConfig.load(appContext)
                if (!settings.autoEnableWirelessAdb) {
                    return@launch
                }

                waitForNetwork(appContext)

                val enabled = AdbBeaconSender.enableWirelessDebugging(appContext, true)
                if (enabled) {
                    // Give adbd a moment to start mDNS advertisement after enabling.
                    delay(1000L)
                }

                val port = AdbBeaconSender.discoverAdbTlsPort(appContext) ?: 5555
                AdbBeaconSender.sendBeaconToMac(appContext, settings.macHost, port)
            } finally {
                pendingResult.finish()
            }
        }
    }

    private suspend fun waitForNetwork(context: Context) {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return
        repeat(10) {
            val active = cm.activeNetwork
            val caps = active?.let { cm.getNetworkCapabilities(it) }
            if (caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                return
            }
            delay(500L)
        }
    }

    companion object {
        private val SUPPORTED_ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_LOCKED_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED
        )
    }
}
