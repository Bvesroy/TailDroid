package com.taildroid.companion

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class WirelessAdbTileService : TileService() {

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        if (!AdbBeaconSender.hasWriteSecureSettings(this)) {
            openDeveloperOptions()
            return
        }

        val targetEnabled = !AdbBeaconSender.isWirelessDebuggingEnabled(this)
        AdbBeaconSender.enableWirelessDebugging(this, targetEnabled)
        refreshTile()

        if (targetEnabled) {
            val appContext = applicationContext
            serviceScope.launch {
                delay(800L)
                val settings = CompanionConfig.load(appContext)
                val port = AdbBeaconSender.discoverAdbTlsPort(appContext) ?: 5555
                AdbBeaconSender.sendBeaconToMac(appContext, settings.macHost, port)
            }
        }
    }

    override fun onDestroy() {
        serviceScope.cancel()
        super.onDestroy()
    }

    private fun refreshTile() {
        val tile = qsTile ?: return
        if (!AdbBeaconSender.hasWriteSecureSettings(this)) {
            tile.state = Tile.STATE_INACTIVE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                tile.subtitle = getString(R.string.tile_wireless_adb_setup)
            }
        } else {
            val enabled = AdbBeaconSender.isWirelessDebuggingEnabled(this)
            tile.state = if (enabled) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                tile.subtitle = getString(
                    if (enabled) R.string.tile_wireless_adb_on else R.string.tile_wireless_adb_off
                )
            }
        }
        tile.updateTile()
    }

    @Suppress("DEPRECATION")
    private fun openDeveloperOptions() {
        val intent = Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            startActivityAndCollapse(intent)
        }
    }
}
