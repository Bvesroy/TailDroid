package com.taildroid.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.util.Size
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

class CameraStreamService : LifecycleService() {

    companion object {
        const val ACTION_START = "com.taildroid.companion.action.START_CAMERA"
        const val ACTION_STOP = "com.taildroid.companion.action.STOP_CAMERA"

        private const val CHANNEL_ID = "taildroid_camera_channel"
        private const val NOTIFICATION_ID = 1001
        private const val HEADER_SIZE_BYTES = 17
        private const val MAX_UDP_PAYLOAD_BYTES = 64_000
        private const val HIGH_TEMP_THRESHOLD_C = 48.0

        fun startIntent(context: Context): Intent =
            Intent(context, CameraStreamService::class.java).apply { action = ACTION_START }

        fun stopIntent(context: Context): Intent =
            Intent(context, CameraStreamService::class.java).apply { action = ACTION_STOP }
    }

    private val isStreaming = AtomicBoolean(false)
    private val sequenceNumber = AtomicLong(0L)

    private var serviceScope: CoroutineScope? = null
    private var drainJob: Job? = null
    private var cameraExecutor: ExecutorService? = null
    private var cameraProvider: ProcessCameraProvider? = null
    private var mediaCodec: MediaCodec? = null
    private var udpSocket: DatagramSocket? = null
    private var targetAddress: InetAddress? = null
    private var activeSettings: CompanionSettings = CompanionSettings()
    private var codecConfigBytes: ByteArray? = null
    private var batteryReceiverRegistered = false

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != Intent.ACTION_BATTERY_CHANGED) return
            val tempTenths = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
            if (tempTenths == Int.MIN_VALUE) return

            val tempC = tempTenths / 10.0
            StreamStatusRepository.update {
                it.copy(
                    batteryTempC = tempC,
                    errorMessage = if (tempC >= HIGH_TEMP_THRESHOLD_C) {
                        "High battery temperature (${"%.1f".format(tempC)} °C)"
                    } else {
                        it.errorMessage
                    }
                )
            }
            if (isStreaming.get()) {
                updateNotification(tempC)
            }
        }
    }

    override fun onBind(intent: Intent): IBinder? {
        super.onBind(intent)
        return null
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        when (intent?.action) {
            ACTION_STOP -> stopStreamingAndSelf()
            ACTION_START, null -> startStreaming()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        cleanupResources()
        super.onDestroy()
    }

    private fun startStreaming() {
        if (isStreaming.get()) return

        val settings = CompanionConfig.load(this)
        if (!settings.isConfigured) {
            StreamStatusRepository.update {
                it.copy(
                    isStreaming = false,
                    statusMessage = "Unconfigured",
                    errorMessage = "Configure Mac Tailscale IP and shared secret first."
                )
            }
            stopSelf()
            return
        }

        activeSettings = settings
        createNotificationChannel()
        val notification = buildNotification(batteryTempC = null)
        ServiceCompat.startForeground(
            this,
            NOTIFICATION_ID,
            notification,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
        )

        registerBatteryMonitor()
        sequenceNumber.set(0L)
        codecConfigBytes = null
        isStreaming.set(true)

        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        serviceScope = scope
        cameraExecutor = Executors.newSingleThreadExecutor()

        StreamStatusRepository.update {
            it.copy(
                isStreaming = true,
                framesSent = 0L,
                statusMessage = "Starting ${settings.cameraProfile.label} (${settings.cameraLens.label})...",
                errorMessage = null
            )
        }

        scope.launch {
            runCatching {
                targetAddress = InetAddress.getByName(settings.macTailscaleIp)
                udpSocket = DatagramSocket()
                val encoder = createAndStartEncoder(settings.cameraProfile)
                mediaCodec = encoder
                startOutputDrainLoop(encoder, scope)
                ContextCompat.getMainExecutor(this@CameraStreamService).execute {
                    bindCameraX(settings, encoder)
                }
            }.onFailure { err ->
                StreamStatusRepository.update {
                    it.copy(
                        isStreaming = false,
                        statusMessage = "Failed to start",
                        errorMessage = err.message ?: "Camera stream initialization error"
                    )
                }
                stopStreamingAndSelf()
            }
        }
    }

    private fun createAndStartEncoder(profile: CameraProfile): MediaCodec {
        val format = MediaFormat.createVideoFormat(
            MediaFormat.MIMETYPE_VIDEO_AVC,
            profile.width,
            profile.height
        ).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible
            )
            setInteger(MediaFormat.KEY_BIT_RATE, profile.bitrateBps)
            setInteger(MediaFormat.KEY_FRAME_RATE, profile.fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            setInteger(
                MediaFormat.KEY_BITRATE_MODE,
                MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                setInteger(MediaFormat.KEY_LATENCY, 0)
            }
        }

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        try {
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        } catch (_: Exception) {
            // Fallback to default VBR bitrate mode if CBR is unsupported on this hardware encoder.
            format.setInteger(
                MediaFormat.KEY_BITRATE_MODE,
                MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_VBR
            )
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        }
        codec.start()
        return codec
    }

    private fun bindCameraX(settings: CompanionSettings, encoder: MediaCodec) {
        if (!isStreaming.get()) return
        val providerFuture = ProcessCameraProvider.getInstance(this)
        providerFuture.addListener({
            if (!isStreaming.get()) return@addListener
            runCatching {
                val provider = providerFuture.get()
                cameraProvider = provider
                provider.unbindAll()

                val profile = settings.cameraProfile
                val resolutionSelector = ResolutionSelector.Builder()
                    .setResolutionStrategy(
                        ResolutionStrategy(
                            Size(profile.width, profile.height),
                            ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER
                        )
                    )
                    .build()

                val imageAnalysis = ImageAnalysis.Builder()
                    .setResolutionSelector(resolutionSelector)
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
                    .build()

                val executor = cameraExecutor ?: return@runCatching
                imageAnalysis.setAnalyzer(executor) { imageProxy ->
                    try {
                        if (isStreaming.get()) {
                            feedFrameToEncoder(imageProxy, encoder)
                        }
                    } finally {
                        imageProxy.close()
                    }
                }

                val selector = when (settings.cameraLens) {
                    CameraLens.FRONT -> CameraSelector.DEFAULT_FRONT_CAMERA
                    CameraLens.REAR -> CameraSelector.DEFAULT_BACK_CAMERA
                }

                provider.bindToLifecycle(this, selector, imageAnalysis)
                StreamStatusRepository.update {
                    it.copy(
                        isStreaming = true,
                        statusMessage = "Streaming ${profile.label} (${settings.cameraLens.label}) -> ${settings.macTailscaleIp}:${CompanionConfig.CAMERA_UDP_PORT}"
                    )
                }
            }.onFailure { err ->
                StreamStatusRepository.update {
                    it.copy(
                        isStreaming = false,
                        statusMessage = "CameraX error",
                        errorMessage = err.message ?: "Unable to bind camera"
                    )
                }
                stopStreamingAndSelf()
            }
        }, ContextCompat.getMainExecutor(this))
    }

    private fun feedFrameToEncoder(imageProxy: ImageProxy, encoder: MediaCodec) {
        val inputIndex = try {
            encoder.dequeueInputBuffer(0L)
        } catch (_: IllegalStateException) {
            return
        }
        if (inputIndex < 0) return

        val inputImage = try {
            encoder.getInputImage(inputIndex)
        } catch (_: IllegalStateException) {
            null
        }

        val bytesWritten = if (inputImage != null) {
            copyYuvToInputImage(imageProxy, inputImage)
        } else {
            val inputBuffer = encoder.getInputBuffer(inputIndex) ?: return
            copyYuvToByteBuffer(imageProxy, inputBuffer)
        }

        val ptsUs = imageProxy.imageInfo.timestamp / 1_000L
        try {
            encoder.queueInputBuffer(inputIndex, 0, bytesWritten, ptsUs, 0)
        } catch (_: IllegalStateException) {
            // Encoder stopped while frame was in flight.
        }
    }

    private fun copyYuvToInputImage(src: ImageProxy, dst: Image): Int {
        val width = minOf(src.width, dst.width)
        val height = minOf(src.height, dst.height)
        var totalBytes = 0

        for (planeIndex in 0..2) {
            val srcPlane = src.planes[planeIndex]
            val dstPlane = dst.planes[planeIndex]
            val planeWidth = if (planeIndex == 0) width else width / 2
            val planeHeight = if (planeIndex == 0) height else height / 2

            val srcBuf = srcPlane.buffer
            val dstBuf = dstPlane.buffer
            srcBuf.rewind()
            dstBuf.rewind()

            val srcRowStride = srcPlane.rowStride
            val srcPixelStride = srcPlane.pixelStride
            val dstRowStride = dstPlane.rowStride
            val dstPixelStride = dstPlane.pixelStride

            for (row in 0 until planeHeight) {
                val srcRowOffset = row * srcRowStride
                val dstRowOffset = row * dstRowStride
                if (srcPixelStride == 1 && dstPixelStride == 1) {
                    srcBuf.position(srcRowOffset)
                    val rowBytes = ByteArray(planeWidth)
                    srcBuf.get(rowBytes, 0, planeWidth)
                    dstBuf.position(dstRowOffset)
                    dstBuf.put(rowBytes, 0, planeWidth)
                } else {
                    for (col in 0 until planeWidth) {
                        dstBuf.put(
                            dstRowOffset + col * dstPixelStride,
                            srcBuf.get(srcRowOffset + col * srcPixelStride)
                        )
                    }
                }
            }
            totalBytes += dstBuf.capacity()
        }
        return totalBytes
    }

    private fun copyYuvToByteBuffer(src: ImageProxy, dst: ByteBuffer): Int {
        dst.clear()
        val width = src.width
        val height = src.height
        val ySize = width * height
        val uvSize = ySize / 2
        if (dst.remaining() < ySize + uvSize) return 0

        // Copy Y plane
        val yPlane = src.planes[0]
        val yBuf = yPlane.buffer
        val yRow = ByteArray(width)
        for (row in 0 until height) {
            yBuf.position(row * yPlane.rowStride)
            yBuf.get(yRow, 0, width)
            dst.put(yRow)
        }

        // Copy U and V planes as planar I420
        for (planeIndex in 1..2) {
            val plane = src.planes[planeIndex]
            val buf = plane.buffer
            val chromaWidth = width / 2
            val chromaHeight = height / 2
            for (row in 0 until chromaHeight) {
                val rowStart = row * plane.rowStride
                for (col in 0 until chromaWidth) {
                    dst.put(buf.get(rowStart + col * plane.pixelStride))
                }
            }
        }
        return ySize + uvSize
    }

    private fun startOutputDrainLoop(encoder: MediaCodec, scope: CoroutineScope) {
        drainJob = scope.launch {
            val bufferInfo = MediaCodec.BufferInfo()
            while (isActive && isStreaming.get()) {
                val outputIndex = try {
                    encoder.dequeueOutputBuffer(bufferInfo, 10_000L)
                } catch (_: IllegalStateException) {
                    break
                }

                if (outputIndex >= 0) {
                    try {
                        val outBuf = encoder.getOutputBuffer(outputIndex)
                        if (outBuf != null && bufferInfo.size > 0) {
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            val chunk = ByteArray(bufferInfo.size)
                            outBuf.get(chunk)

                            val isConfig = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                            if (isConfig) {
                                codecConfigBytes = chunk
                            } else {
                                val isKeyframe = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                val payload = if (isKeyframe && codecConfigBytes != null) {
                                    codecConfigBytes!! + chunk
                                } else {
                                    chunk
                                }
                                sendUdpFrame(
                                    payload = payload,
                                    timestampUs = bufferInfo.presentationTimeUs,
                                    isKeyframe = isKeyframe
                                )
                            }
                        }
                    } finally {
                        try {
                            encoder.releaseOutputBuffer(outputIndex, false)
                        } catch (_: IllegalStateException) {
                            break
                        }
                    }
                }
            }
        }
    }

    private fun sendUdpFrame(payload: ByteArray, timestampUs: Long, isKeyframe: Boolean) {
        val socket = udpSocket ?: return
        val address = targetAddress ?: return
        if (payload.size > MAX_UDP_PAYLOAD_BYTES) return

        val seq = sequenceNumber.getAndIncrement()
        val packetBytes = ByteBuffer.allocate(HEADER_SIZE_BYTES + payload.size)
            .order(ByteOrder.BIG_ENDIAN)
            .putInt(seq.toInt())
            .putLong(timestampUs)
            .put(if (isKeyframe) 1.toByte() else 0.toByte())
            .putInt(payload.size)
            .put(payload)
            .array()

        runCatching {
            val packet = DatagramPacket(
                packetBytes,
                packetBytes.size,
                address,
                CompanionConfig.CAMERA_UDP_PORT
            )
            socket.send(packet)
            StreamStatusRepository.update { it.copy(framesSent = seq + 1) }
        }
    }

    private fun registerBatteryMonitor() {
        if (batteryReceiverRegistered) return
        ContextCompat.registerReceiver(
            this,
            batteryReceiver,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED),
            ContextCompat.RECEIVER_NOT_EXPORTED
        )
        batteryReceiverRegistered = true
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                getString(R.string.notification_channel_name),
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = getString(R.string.notification_channel_desc)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(batteryTempC: Double?): Notification {
        val openAppIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent(this),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val detail = buildString {
            append(activeSettings.cameraProfile.label)
            append(" • ")
            append(activeSettings.cameraLens.label)
            if (batteryTempC != null) {
                append(" • ")
                append("%.1f °C".format(batteryTempC))
            }
        }

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(getString(R.string.notification_title_camera_active))
            .setContentText(detail)
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setOngoing(true)
            .setContentIntent(openAppIntent)
            .addAction(
                android.R.drawable.ic_media_pause,
                getString(R.string.stop_webcam),
                stopPendingIntent
            )
            .build()
    }

    private fun updateNotification(batteryTempC: Double?) {
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification(batteryTempC))
    }

    private fun stopStreamingAndSelf() {
        cleanupResources()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun cleanupResources() {
        isStreaming.set(false)

        drainJob?.cancel()
        drainJob = null
        serviceScope?.cancel()
        serviceScope = null

        runCatching { cameraProvider?.unbindAll() }
        cameraProvider = null

        cameraExecutor?.shutdownNow()
        cameraExecutor = null

        runCatching {
            mediaCodec?.stop()
        }
        runCatching {
            mediaCodec?.release()
        }
        mediaCodec = null

        runCatching { udpSocket?.close() }
        udpSocket = null
        targetAddress = null
        codecConfigBytes = null

        if (batteryReceiverRegistered) {
            runCatching { unregisterReceiver(batteryReceiver) }
            batteryReceiverRegistered = false
        }

        StreamStatusRepository.update {
            it.copy(
                isStreaming = false,
                statusMessage = "Stopped"
            )
        }
    }
}
