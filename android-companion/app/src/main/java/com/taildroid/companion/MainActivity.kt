package com.taildroid.companion

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.widget.SwitchCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : AppCompatActivity() {

    private lateinit var macIpInput: EditText
    private lateinit var secretInput: EditText
    private lateinit var lensGroup: RadioGroup
    private lateinit var lensRearRadio: RadioButton
    private lateinit var lensFrontRadio: RadioButton
    private lateinit var profileGroup: RadioGroup
    private lateinit var profile720Radio: RadioButton
    private lateinit var profile1080Radio: RadioButton
    private lateinit var saveButton: Button
    private lateinit var toggleWebcamButton: Button
    private lateinit var refreshHotspotButton: Button
    private lateinit var hotspotStatusText: TextView
    private lateinit var streamStatusText: TextView
    private lateinit var batteryTempText: TextView
    private lateinit var writeSecureSettingsStatusText: TextView
    private lateinit var autoEnableWirelessAdbSwitch: SwitchCompat
    private lateinit var reconnectAdbButton: Button
    private lateinit var bridgeStatusText: TextView
    private lateinit var toggleBridgeButton: Button
    private lateinit var sendClipboardButton: Button
    private lateinit var checkUpdateButton: Button
    private lateinit var updateStatusText: TextView

    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { results ->
        val cameraGranted = results[Manifest.permission.CAMERA] == true ||
            hasCameraPermission()
        if (cameraGranted) {
            startWebcamService()
        } else {
            Toast.makeText(this, R.string.camera_permission_required, Toast.LENGTH_LONG).show()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        configureSystemBars()

        bindViews()
        loadSavedSettings()
        refreshHotspotStatus()
        refreshWriteSecureSettingsStatus()
        observeStreamStatus()
        observeBridgeStatus()

        if (intent?.getBooleanExtra("auto_start_bridge", false) == true) {
            ContextCompat.startForegroundService(
                this,
                CompanionKeepAliveService.startIntent(this)
            )
        }

        autoEnableWirelessAdbSwitch.setOnCheckedChangeListener { _, _ ->
            saveCurrentSettings()
        }

        reconnectAdbButton.setOnClickListener {
            reconnectAdbAndPingMac()
        }

        toggleBridgeButton.setOnClickListener {
            if (BridgeStatusRepository.state.value.isRunning) {
                startService(CompanionKeepAliveService.stopIntent(this))
            } else {
                saveCurrentSettings()
                ContextCompat.startForegroundService(
                    this,
                    CompanionKeepAliveService.startIntent(this)
                )
            }
        }

        sendClipboardButton.setOnClickListener {
            saveCurrentSettings()
            CompanionKeepAliveService.sendClipboardToMac(this)
            Toast.makeText(this, R.string.clipboard_sent_to_mac, Toast.LENGTH_SHORT).show()
        }

        checkUpdateButton.setOnClickListener {
            checkForAppUpdate()
        }

        saveButton.setOnClickListener {
            saveCurrentSettings()
            Toast.makeText(this, R.string.settings_saved, Toast.LENGTH_SHORT).show()
        }

        toggleWebcamButton.setOnClickListener {
            if (StreamStatusRepository.state.value.isStreaming) {
                startService(CameraStreamService.stopIntent(this))
            } else {
                saveCurrentSettings()
                val settings = CompanionConfig.load(this)
                if (!settings.isConfigured) {
                    Toast.makeText(this, R.string.error_unconfigured, Toast.LENGTH_LONG).show()
                    return@setOnClickListener
                }
                requestPermissionsAndStartWebcam()
            }
        }

        refreshHotspotButton.setOnClickListener {
            refreshHotspotStatus()
        }
    }

    private fun bindViews() {
        macIpInput = findViewById(R.id.macTailscaleIpInput)
        secretInput = findViewById(R.id.sharedSecretInput)
        lensGroup = findViewById(R.id.lensRadioGroup)
        lensRearRadio = findViewById(R.id.lensRearRadio)
        lensFrontRadio = findViewById(R.id.lensFrontRadio)
        profileGroup = findViewById(R.id.profileRadioGroup)
        profile720Radio = findViewById(R.id.profile720Radio)
        profile1080Radio = findViewById(R.id.profile1080Radio)
        saveButton = findViewById(R.id.saveConfigButton)
        toggleWebcamButton = findViewById(R.id.toggleWebcamButton)
        refreshHotspotButton = findViewById(R.id.refreshHotspotButton)
        hotspotStatusText = findViewById(R.id.hotspotStatusText)
        streamStatusText = findViewById(R.id.streamStatusText)
        batteryTempText = findViewById(R.id.batteryTempText)
        writeSecureSettingsStatusText = findViewById(R.id.writeSecureSettingsStatusText)
        autoEnableWirelessAdbSwitch = findViewById(R.id.autoEnableWirelessAdbSwitch)
        reconnectAdbButton = findViewById(R.id.reconnectAdbButton)
        bridgeStatusText = findViewById(R.id.bridgeStatusText)
        toggleBridgeButton = findViewById(R.id.toggleBridgeButton)
        sendClipboardButton = findViewById(R.id.sendClipboardButton)
        checkUpdateButton = findViewById(R.id.checkUpdateButton)
        updateStatusText = findViewById(R.id.updateStatusText)
    }

    override fun onResume() {
        super.onResume()
        refreshWriteSecureSettingsStatus()
    }

    private fun loadSavedSettings() {
        val settings = CompanionConfig.load(this)
        macIpInput.setText(settings.macTailscaleIp)
        secretInput.setText(settings.sharedSecret)
        if (settings.cameraLens == CameraLens.FRONT) {
            lensFrontRadio.isChecked = true
        } else {
            lensRearRadio.isChecked = true
        }
        if (settings.cameraProfile == CameraProfile.P1080_30) {
            profile1080Radio.isChecked = true
        } else {
            profile720Radio.isChecked = true
        }
        autoEnableWirelessAdbSwitch.isChecked = settings.autoEnableWirelessAdb
    }

    private fun saveCurrentSettings() {
        val lens = if (lensGroup.checkedRadioButtonId == R.id.lensFrontRadio) {
            CameraLens.FRONT
        } else {
            CameraLens.REAR
        }
        val profile = if (profileGroup.checkedRadioButtonId == R.id.profile1080Radio) {
            CameraProfile.P1080_30
        } else {
            CameraProfile.P720_30
        }
        CompanionConfig.save(
            this,
            CompanionSettings(
                macTailscaleIp = macIpInput.text.toString().trim(),
                sharedSecret = secretInput.text.toString().trim(),
                cameraLens = lens,
                cameraProfile = profile,
                autoEnableWirelessAdb = autoEnableWirelessAdbSwitch.isChecked
            )
        )
    }

    private fun requestPermissionsAndStartWebcam() {
        val missing = mutableListOf<String>()
        if (!hasCameraPermission()) {
            missing.add(Manifest.permission.CAMERA)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            missing.add(Manifest.permission.POST_NOTIFICATIONS)
        }

        if (missing.isEmpty()) {
            startWebcamService()
        } else {
            permissionLauncher.launch(missing.toTypedArray())
        }
    }

    private fun hasCameraPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED

    private fun startWebcamService() {
        ContextCompat.startForegroundService(this, CameraStreamService.startIntent(this))
    }

    private fun observeStreamStatus() {
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                StreamStatusRepository.state.collect { state ->
                    toggleWebcamButton.setText(
                        if (state.isStreaming) R.string.stop_webcam else R.string.start_webcam
                    )
                    val summary = buildString {
                        append(state.statusMessage)
                        if (state.isStreaming) {
                            append(" (frames: ").append(state.framesSent).append(")")
                        }
                        if (!state.errorMessage.isNullOrBlank()) {
                            append("\n").append(state.errorMessage)
                        }
                    }
                    streamStatusText.text = summary
                    updateStatusTextColor(streamStatusText, state.isStreaming)
                    batteryTempText.text = state.batteryTempC?.let {
                        getString(R.string.battery_temp_format, it)
                    } ?: getString(R.string.battery_temp_unknown)
                }
            }
        }
    }

    private fun observeBridgeStatus() {
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                BridgeStatusRepository.state.collect { state ->
                    toggleBridgeButton.setText(
                        if (state.isRunning) R.string.stop_bridge else R.string.start_persistent_bridge
                    )
                    bridgeStatusText.text = state.statusMessage
                    updateStatusTextColor(bridgeStatusText, state.isRunning)
                }
            }
        }
    }

    private fun refreshHotspotStatus() {
        val status = queryHotspotStatus()
        hotspotStatusText.text = status
    }

    private fun refreshWriteSecureSettingsStatus() {
        val granted = AdbBeaconSender.hasWriteSecureSettings(this)
        writeSecureSettingsStatusText.setText(
            if (granted) R.string.write_secure_settings_granted
            else R.string.write_secure_settings_denied
        )
    }

    private fun reconnectAdbAndPingMac() {
        saveCurrentSettings()
        val settings = CompanionConfig.load(this)
        val hasPermission = AdbBeaconSender.hasWriteSecureSettings(this)
        val wasEnabled = AdbBeaconSender.isWirelessDebuggingEnabled(this)

        if (hasPermission) {
            AdbBeaconSender.enableWirelessDebugging(this, true)
        } else {
            Toast.makeText(this, R.string.adb_open_dev_options, Toast.LENGTH_LONG).show()
            runCatching {
                startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))
            }
            if (!wasEnabled) {
                return
            }
        }

        lifecycleScope.launch {
            if (hasPermission && !wasEnabled) {
                delay(800L)
            }
            val port = AdbBeaconSender.discoverAdbTlsPort(this@MainActivity) ?: 5555
            val sent = AdbBeaconSender.sendBeaconToMac(
                this@MainActivity,
                settings.macHost,
                port
            )
            Toast.makeText(
                this@MainActivity,
                if (sent) getString(R.string.adb_beacon_sent, port)
                else getString(R.string.adb_beacon_failed),
                Toast.LENGTH_SHORT
            ).show()
        }
    }

    private fun checkForAppUpdate() {
        checkUpdateButton.isEnabled = false
        updateStatusText.visibility = View.VISIBLE
        updateStatusText.setText(R.string.update_checking)

        lifecycleScope.launch {
            val result = UpdateChecker.checkForUpdate(this@MainActivity)
            checkUpdateButton.isEnabled = true
            when (result) {
                is UpdateCheckResult.UpToDate -> {
                    updateStatusText.setText(R.string.update_up_to_date)
                    Toast.makeText(this@MainActivity, R.string.update_up_to_date, Toast.LENGTH_SHORT).show()
                }
                is UpdateCheckResult.UpdateAvailable -> {
                    updateStatusText.text = getString(R.string.update_available, result.versionName)
                    runCatching {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(result.apkUrl)))
                    }.onFailure {
                        Toast.makeText(
                            this@MainActivity,
                            R.string.update_open_browser_failed,
                            Toast.LENGTH_SHORT
                        ).show()
                    }
                }
                is UpdateCheckResult.Error -> {
                    updateStatusText.text = getString(R.string.update_error, result.message)
                }
            }
        }
    }

    private fun queryHotspotStatus(): String {
        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val apEnabled = runCatching {
            val method = wifiManager?.javaClass?.getDeclaredMethod("isWifiApEnabled")
            method?.isAccessible = true
            method?.invoke(wifiManager) as? Boolean
        }.getOrNull()

        if (apEnabled == true) {
            return getString(R.string.hotspot_enabled)
        }

        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val activeNetwork = cm?.activeNetwork
        val caps = activeNetwork?.let { cm.getNetworkCapabilities(it) }
        val transport = when {
            caps == null -> "No active network"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "Tailscale / VPN active"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi active"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "Cellular active"
            else -> "Connected"
        }

        return if (apEnabled == false) {
            getString(R.string.hotspot_disabled_with_net, transport)
        } else {
            getString(R.string.hotspot_unknown_with_net, transport)
        }
    }

    private fun configureSystemBars() {
        val barColor = Color.parseColor("#0B0D11")
        @Suppress("DEPRECATION")
        window.statusBarColor = barColor
        @Suppress("DEPRECATION")
        window.navigationBarColor = barColor
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
    }

    private fun updateStatusTextColor(target: TextView, isActive: Boolean) {
        target.setTextColor(Color.parseColor(if (isActive) "#2DD4BF" else "#94A3B8"))
    }
}
