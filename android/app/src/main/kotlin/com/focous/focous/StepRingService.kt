package com.focous.focous

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.IBinder
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

class StepRingService : Service() {
    private val active = linkedMapOf<String, StepEvent>()
    private var player: MediaPlayer? = null
    private val handler = Handler(Looper.getMainLooper())
    private val checkControls = object : Runnable {
        override fun run() {
            val current = active.values.firstOrNull() ?: return
            if (!StepAlarms.controlsEnabled(this@StepRingService)) return stopWithFallback()
            // A reminder can fire while the screen is off. The popup checks
            // keyguard state and ignores repeats of an already visible prompt.
            StepPopup.show(this@StepRingService, current, ringing = true)
            handler.postDelayed(this, 2000)
        }
    }
    private val vibrator: Vibrator by lazy {
        if (Build.VERSION.SDK_INT >= 31) {
            getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Vibrator::class.java)
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val event = intent?.getStringExtra("stepId")?.let { StepAlarms.event(this, it) }
        if (event == null || !event.hard || intent.getLongExtra("at", -1L) != event.at) {
            if (active.isEmpty()) stopSelf()
            return START_NOT_STICKY
        }
        active[event.id] = event
        present()
        return START_NOT_STICKY
    }

    private fun present() {
        val current = active.values.first()
        // Access can change between the broadcast and the service starting.
        if (!StepAlarms.controlsEnabled(this)) return stopWithFallback()
        try {
            val note = StepAlarms.notification(this, current, StepPhase.FINAL, ringing = true)
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(notificationId, note, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(notificationId, note)
            }
        } catch (_: RuntimeException) {
            return stopWithFallback()
        }
        StepPopup.show(this, current, ringing = true)
        if (player == null) startSound()
        handler.removeCallbacks(checkControls)
        handler.postDelayed(checkControls, 2000)
    }

    private fun stopWithFallback() {
        handler.removeCallbacks(checkControls)
        silence()
        val pending = active.values.toList()
        active.clear()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        for (event in pending) {
            StepPopup.hide(event.id)
            StepAlarms.fallback(this, event)
        }
    }

    internal fun dismissIfCurrent(id: String, at: Long) {
        val current = active.values.firstOrNull() ?: return
        if (current.id == id && current.at == at) StepAlarms.clear(this, id)
    }

    internal fun stopStep(id: String) {
        if (active.remove(id) == null) return
        if (active.isEmpty()) {
            silence()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        } else present()
    }

    private fun startSound() {
        val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
        val tone = RingtoneManager.getActualDefaultRingtoneUri(this, RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
        val sound = MediaPlayer()
        runCatching {
            sound.setAudioAttributes(attributes)
            sound.setWakeMode(this, PowerManager.PARTIAL_WAKE_LOCK)
            sound.setDataSource(this, tone)
            sound.isLooping = true
            sound.setOnPreparedListener { if (player == it) it.start() }
            player = sound
            sound.prepareAsync()
        }.onFailure {
            player = null
            sound.release()
        }
        runCatching {
            val pulses = longArrayOf(0L, 650L, 650L)
            if (Build.VERSION.SDK_INT >= 26) {
                vibrator.vibrate(VibrationEffect.createWaveform(pulses, 0), attributes)
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pulses, 0)
            }
        }
    }

    private fun silence() {
        player?.release()
        player = null
        vibrator.cancel()
    }

    override fun onDestroy() {
        handler.removeCallbacks(checkControls)
        for (id in active.keys) StepPopup.hide(id)
        silence()
        instance = null
        super.onDestroy()
    }

    companion object {
        private const val notificationId = 245
        internal var instance: StepRingService? = null
            private set
    }
}
