package com.taildroid.companion

import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.Button
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch

class ShareHandoffActivity : AppCompatActivity() {

    private lateinit var statusText: TextView
    private lateinit var urlText: TextView
    private lateinit var progressBar: ProgressBar
    private lateinit var openSettingsButton: Button
    private lateinit var closeButton: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_share_handoff)

        statusText = findViewById(R.id.handoffStatusText)
        urlText = findViewById(R.id.handoffUrlText)
        progressBar = findViewById(R.id.handoffProgress)
        openSettingsButton = findViewById(R.id.openSettingsButton)
        closeButton = findViewById(R.id.closeHandoffButton)

        openSettingsButton.setOnClickListener {
            startActivity(Intent(this, MainActivity::class.java))
            finish()
        }
        closeButton.setOnClickListener { finish() }

        handleShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND || intent.type != "text/plain") {
            showError(getString(R.string.error_unsupported_share))
            return
        }

        val rawText = intent.getStringExtra(Intent.EXTRA_TEXT)
        val title = intent.getStringExtra(Intent.EXTRA_SUBJECT)
        val validUrl = HandoffClient.extractValidHttpUrl(rawText)
        if (validUrl == null) {
            urlText.text = rawText.orEmpty()
            showError(getString(R.string.error_invalid_url))
            return
        }

        urlText.text = validUrl

        val settings = CompanionConfig.load(this)
        if (!settings.isConfigured) {
            openSettingsButton.visibility = View.VISIBLE
            showError(getString(R.string.error_unconfigured))
            return
        }

        openSettingsButton.visibility = View.GONE
        progressBar.visibility = View.VISIBLE
        statusText.text = getString(R.string.sending_handoff)

        lifecycleScope.launch {
            val result = HandoffClient.sendHandoff(
                macTailscaleIp = settings.macTailscaleIp,
                sharedSecret = settings.sharedSecret,
                urlString = validUrl,
                title = title,
                sourceApp = referrer?.host
            )

            progressBar.visibility = View.GONE
            result.onSuccess {
                statusText.text = getString(R.string.handoff_success, settings.macTailscaleIp)
                Toast.makeText(
                    this@ShareHandoffActivity,
                    R.string.handoff_success_toast,
                    Toast.LENGTH_SHORT
                ).show()
            }.onFailure { err ->
                showError(err.message ?: getString(R.string.handoff_failed))
            }
        }
    }

    private fun showError(message: String) {
        progressBar.visibility = View.GONE
        statusText.text = message
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()
    }
}
