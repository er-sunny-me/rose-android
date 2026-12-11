package com.gema.gema_agent

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat

/**
 * Find-my-phone ringer (Update 7): loud alarm-stream ringtone +
 * vibration + flashlight blink for 30 seconds, with a Stop action on
 * the notification. Alarm stream is used deliberately — it is audible
 * through silent/DND on most phones, which is the whole point when
 * the phone is lost in the sofa. Volume is raised and restored.
 */
object FindMyPhone {
    const val ACTION_STOP = "com.gema.gema_agent.STOP_FIND_MY_PHONE"
    private const val CHANNEL_ID = "rose_find_my_phone"
    private const val NOTIFICATION_ID = 4307
    private const val RING_MS = 30_000L

    private val handler = Handler(Looper.getMainLooper())
    private var ringtone: Ringtone? = null
    private var blinkThread: Thread? = null
    @Volatile private var blinking = false
    private var savedAlarmVolume: Int? = null

    @Volatile var isRinging: Boolean = false
        private set

    private val autoStop = Runnable { stopInternal(null) }

    @Synchronized
    fun start(context: Context): Map<String, Any?> {
        val ctx = context.applicationContext
        return try {
            if (isRinging) {
                handler.removeCallbacks(autoStop)
                handler.postDelayed(autoStop, RING_MS)
                return mapOf("ok" to true, "ringing" to true, "extended" to true)
            }
            isRinging = true

            // Raise alarm-stream volume (restored on stop).
            try {
                val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                val max = am.getStreamMaxVolume(AudioManager.STREAM_ALARM)
                savedAlarmVolume = am.getStreamVolume(AudioManager.STREAM_ALARM)
                am.setStreamVolume(
                    AudioManager.STREAM_ALARM,
                    max,
                    0
                )
            } catch (_: Throwable) {
            }

            // Alarm ringtone (falls back to default ringtone).
            try {
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ringtone = RingtoneManager.getRingtone(ctx, uri)?.apply {
                    audioAttributes = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        isLooping = true
                    }
                    play()
                }
            } catch (_: Throwable) {
            }

            // Vibration pattern.
            try {
                val vibrator: Vibrator? =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE)
                            as VibratorManager).defaultVibrator
                    } else {
                        @Suppress("DEPRECATION")
                        ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                    }
                vibrator?.vibrate(
                    VibrationEffect.createWaveform(
                        longArrayOf(0, 600, 300, 600, 300),
                        0
                    )
                )
            } catch (_: Throwable) {
            }

            startFlashlightBlink(ctx)
            showNotification(ctx)
            handler.removeCallbacks(autoStop)
            handler.postDelayed(autoStop, RING_MS)
            mapOf("ok" to true, "ringing" to true)
        } catch (t: Throwable) {
            isRinging = false
            mapOf("ok" to false, "error" to (t.message ?: "ring failed"))
        }
    }

    @Synchronized
    fun stop(context: Context): Map<String, Any?> {
        stopInternal(context.applicationContext)
        return mapOf("ok" to true, "ringing" to false)
    }

    @Synchronized
    private fun stopInternal(context: Context?) {
        handler.removeCallbacks(autoStop)
        blinking = false
        blinkThread?.interrupt()
        blinkThread = null
        try {
            ringtone?.stop()
        } catch (_: Throwable) {
        }
        ringtone = null
        val ctx = context
        if (ctx != null) {
            try {
                val vibrator: Vibrator? =
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE)
                            as VibratorManager).defaultVibrator
                    } else {
                        @Suppress("DEPRECATION")
                        ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                    }
                vibrator?.cancel()
            } catch (_: Throwable) {
            }
            setTorch(ctx, false)
            try {
                val saved = savedAlarmVolume
                if (saved != null) {
                    val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    am.setStreamVolume(AudioManager.STREAM_ALARM, saved, 0)
                }
            } catch (_: Throwable) {
            }
            try {
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE)
                    as NotificationManager
                nm.cancel(NOTIFICATION_ID)
            } catch (_: Throwable) {
            }
        }
        savedAlarmVolume = null
        isRinging = false
    }

    private fun torchCameraId(ctx: Context): String? {
        return try {
            val cm = ctx.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            cm.cameraIdList.firstOrNull { id ->
                val chars = cm.getCameraCharacteristics(id)
                chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true &&
                    chars.get(CameraCharacteristics.LENS_FACING) ==
                    CameraCharacteristics.LENS_FACING_BACK
            } ?: cm.cameraIdList.firstOrNull { id ->
                cm.getCameraCharacteristics(id)
                    .get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun setTorch(ctx: Context, on: Boolean) {
        try {
            val id = torchCameraId(ctx) ?: return
            val cm = ctx.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            cm.setTorchMode(id, on)
        } catch (_: Throwable) {
        }
    }

    private fun startFlashlightBlink(ctx: Context) {
        blinking = true
        blinkThread = Thread {
            var on = false
            while (blinking && !Thread.currentThread().isInterrupted) {
                on = !on
                setTorch(ctx, on)
                try {
                    Thread.sleep(450)
                } catch (_: InterruptedException) {
                    break
                }
            }
            setTorch(ctx, false)
        }.apply {
            isDaemon = true
            start()
        }
    }

    private fun showNotification(ctx: Context) {
        try {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val ch = NotificationChannel(
                    CHANNEL_ID,
                    "Rose Find My Phone",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "PC se phone bajane par yahan se band karo"
                }
                nm.createNotificationChannel(ch)
            }
            val stopIntent = Intent(ctx, FindMyPhoneReceiver::class.java).apply {
                action = ACTION_STOP
            }
            val stopPi = PendingIntent.getBroadcast(
                ctx,
                4308,
                stopIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val openIntent = Intent(ctx, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPi = PendingIntent.getActivity(
                ctx,
                4309,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notif = NotificationCompat.Builder(ctx, CHANNEL_ID)
                .setContentTitle("Phone baj raha hai! 🔔")
                .setContentText("PC se find-my-phone chala hai. Band karne ke liye Stop dabao.")
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setOngoing(true)
                .setContentIntent(openPi)
                .addAction(android.R.drawable.ic_media_pause, "Stop", stopPi)
                .build()
            nm.notify(NOTIFICATION_ID, notif)
        } catch (_: Throwable) {
        }
    }
}

class FindMyPhoneReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == FindMyPhone.ACTION_STOP) {
            FindMyPhone.stop(context)
        }
    }
}
