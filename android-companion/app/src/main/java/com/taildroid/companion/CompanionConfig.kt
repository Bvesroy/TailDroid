package com.taildroid.companion

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

enum class CameraLens(val key: String, val label: String) {
    REAR("rear", "Rear"),
    FRONT("front", "Front");

    companion object {
        fun fromKey(key: String?): CameraLens =
            entries.firstOrNull { it.key == key } ?: REAR
    }
}

enum class CameraProfile(
    val key: String,
    val label: String,
    val width: Int,
    val height: Int,
    val fps: Int,
    val bitrateBps: Int
) {
    P720_30("p720x30", "720p 30fps", 1280, 720, 30, 2_500_000),
    P1080_30("p1080x30", "1080p 30fps", 1920, 1080, 30, 5_000_000);

    companion object {
        fun fromKey(key: String?): CameraProfile =
            entries.firstOrNull { it.key == key } ?: P720_30
    }
}

data class CompanionSettings(
    val macTailscaleIp: String = "",
    val sharedSecret: String = "",
    val cameraLens: CameraLens = CameraLens.REAR,
    val cameraProfile: CameraProfile = CameraProfile.P720_30,
    val autoEnableWirelessAdb: Boolean = true
) {
    val isConfigured: Boolean
        get() = macTailscaleIp.isNotBlank() && sharedSecret.isNotBlank()

    val macHost: String
        get() = macTailscaleIp
}

object CompanionConfig {
    private const val PREFS_NAME = "taildroid_companion_prefs"
    private const val KEY_MAC_IP = "mac_tailscale_ip"
    private const val KEY_SHARED_SECRET = "shared_secret"
    private const val KEY_CAMERA_LENS = "camera_lens"
    private const val KEY_CAMERA_PROFILE = "camera_profile"
    private const val KEY_AUTO_ENABLE_WIRELESS_ADB = "auto_enable_wireless_adb"

    const val HANDOFF_TCP_PORT = 28766
    const val CAMERA_UDP_PORT = 28767
    const val ADB_BEACON_UDP_PORT = 28767

    fun load(context: Context): CompanionSettings {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return CompanionSettings(
            macTailscaleIp = prefs.getString(KEY_MAC_IP, "")?.trim().orEmpty(),
            sharedSecret = prefs.getString(KEY_SHARED_SECRET, "")?.trim().orEmpty(),
            cameraLens = CameraLens.fromKey(prefs.getString(KEY_CAMERA_LENS, null)),
            cameraProfile = CameraProfile.fromKey(prefs.getString(KEY_CAMERA_PROFILE, null)),
            autoEnableWirelessAdb = prefs.getBoolean(KEY_AUTO_ENABLE_WIRELESS_ADB, true)
        )
    }

    fun save(context: Context, settings: CompanionSettings) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_MAC_IP, settings.macTailscaleIp.trim())
            .putString(KEY_SHARED_SECRET, settings.sharedSecret.trim())
            .putString(KEY_CAMERA_LENS, settings.cameraLens.key)
            .putString(KEY_CAMERA_PROFILE, settings.cameraProfile.key)
            .putBoolean(KEY_AUTO_ENABLE_WIRELESS_ADB, settings.autoEnableWirelessAdb)
            .apply()
    }
}

data class CameraStreamUiState(
    val isStreaming: Boolean = false,
    val framesSent: Long = 0L,
    val batteryTempC: Double? = null,
    val statusMessage: String = "Idle",
    val errorMessage: String? = null
)

object StreamStatusRepository {
    private val _state = MutableStateFlow(CameraStreamUiState())
    val state: StateFlow<CameraStreamUiState> = _state.asStateFlow()

    fun update(transform: (CameraStreamUiState) -> CameraStreamUiState) {
        _state.value = transform(_state.value)
    }

    fun reset() {
        _state.value = CameraStreamUiState()
    }
}
