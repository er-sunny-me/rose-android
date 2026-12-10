package com.gema.gema_agent

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

class AgentForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "gema_agent_live_channel"
        const val DIGEST_CHANNEL_ID = "gema_digest_channel"
        const val NOTIFICATION_ID = 4201
        const val DIGEST_NOTIFICATION_ID = 4202
        const val ACTION_START = "com.gema.gema_agent.START"
        const val ACTION_UPDATE = "com.gema.gema_agent.UPDATE"
        const val ACTION_STANDBY = "com.gema.gema_agent.STANDBY"
        const val ACTION_TOGGLE_PANEL = "com.gema.gema_agent.TOGGLE_PANEL"
        const val ACTION_STOP = "com.gema.gema_agent.STOP"
        const val EXTRA_STATUS_TEXT = "statusText"
        const val EXTRA_STATE = "state"
        const val EXTRA_SHOW_OVERLAY = "showOverlay"
        const val EXTRA_MODE = "mode" // "live" or "standby"

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var keepAliveStandby: Boolean = false

        @Volatile
        var standbyOverlayEnabled: Boolean = true

        @Volatile
        var wakeWordEnabled: Boolean = false

        @Volatile
        var wakeWordThreshold: Float = 0.40f

        @Volatile
        var cameraActive: Boolean = false

        @Volatile
        var onStopSignal: (() -> Unit)? = null

        @Volatile
        var onQuickPromptSignal: ((String) -> Unit)? = null

        @Volatile
        var onWakeWordDetected: ((Float) -> Unit)? = null

        @Volatile
        var onScreenOffWhileLive: (() -> Unit)? = null

        @Volatile
        private var activeInstance: AgentForegroundService? = null

        @Volatile
        private var currentModeGlobal: String = "standby"

        @Volatile
        private var liveScreenKeepOn: Boolean = false

        @Volatile
        private var externalScreenKeepOn: Boolean = false

        @Volatile
        private var activeWorkScreenLock: PowerManager.WakeLock? = null

        private fun syncScreenKeepLock(appCtx: Context) {
            val shouldKeep = liveScreenKeepOn || externalScreenKeepOn
            synchronized(this) {
                if (shouldKeep) {
                    try {
                        @Suppress("DEPRECATION")
                        if (activeWorkScreenLock == null) {
                            val pm = appCtx.getSystemService(Context.POWER_SERVICE) as PowerManager
                            activeWorkScreenLock = pm.newWakeLock(
                                PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                                    PowerManager.ACQUIRE_CAUSES_WAKEUP or
                                    PowerManager.ON_AFTER_RELEASE,
                                "gema:ActiveTaskScreenLock"
                            ).apply {
                                setReferenceCounted(false)
                            }
                        }
                        activeWorkScreenLock?.acquire(20 * 60 * 1000L)
                    } catch (_: Throwable) {
                    }
                } else {
                    try {
                        if (activeWorkScreenLock?.isHeld == true) {
                            activeWorkScreenLock?.release()
                        }
                    } catch (_: Throwable) {
                    }
                }
            }
        }

        fun setScreenKeepOn(context: Context, keepOn: Boolean) {
            externalScreenKeepOn = keepOn
            syncScreenKeepLock(context.applicationContext)
        }

        private const val PREFS_WAKE = "gema_wakeword_prefs"
        private const val KEY_WAKE_ENABLED = "wake_enabled"
        private const val KEY_WAKE_THRESHOLD = "wake_threshold"

        fun setWakeWordConfig(context: Context, enabled: Boolean, threshold: Float) {
            wakeWordEnabled = enabled
            wakeWordThreshold = threshold.coerceIn(0.20f, 0.90f)
            context.applicationContext
                .getSharedPreferences(PREFS_WAKE, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_WAKE_ENABLED, wakeWordEnabled)
                .putFloat(KEY_WAKE_THRESHOLD, wakeWordThreshold)
                .apply()

            val inst = activeInstance
            if (inst != null) {
                inst.syncWakeWordState()
            } else if (enabled && keepAliveStandby) {
                startStandby(context)
            }
        }

        fun pauseWakeWord() {
            activeInstance?.wakeWordEngine?.stop()
        }

        fun resumeWakeWordIfEnabled() {
            activeInstance?.syncWakeWordState()
        }

        fun showOverlayResult(text: String) {
            activeInstance?.overlayHud?.showResult(text)
        }

        fun toggleQuickPanel(context: Context) {
            val inst = activeInstance
            if (inst != null) {
                inst.overlayHud?.openQuickPanel()
            } else {
                val intent = Intent(context, AgentForegroundService::class.java).apply {
                    action = ACTION_TOGGLE_PANEL
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(intent)
                    } else {
                        context.startService(intent)
                    }
                } catch (_: Throwable) {
                }
            }
        }

        fun showDigestNotification(context: Context, title: String, body: String) {
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val ch = NotificationChannel(
                        DIGEST_CHANNEL_ID,
                        "Rose Daily Digest",
                        NotificationManager.IMPORTANCE_DEFAULT
                    ).apply {
                        description = "Daily briefings, screen time & important summaries"
                    }
                    nm.createNotificationChannel(ch)
                }
                val openIntent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val pi = PendingIntent.getActivity(
                    context,
                    4202,
                    openIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                val notif = NotificationCompat.Builder(context, DIGEST_CHANNEL_ID)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                    .setSmallIcon(android.R.drawable.ic_dialog_info)
                    .setAutoCancel(true)
                    .setContentIntent(pi)
                    .build()
                nm.notify(DIGEST_NOTIFICATION_ID, notif)
            } catch (_: Throwable) {
            }
        }

        fun startOrUpdate(
            context: Context,
            statusText: String,
            state: String,
            showOverlay: Boolean,
            mode: String = "live"
        ) {
            val intent = Intent(context, AgentForegroundService::class.java).apply {
                action = if (isRunning) ACTION_UPDATE else ACTION_START
                putExtra(EXTRA_STATUS_TEXT, statusText)
                putExtra(EXTRA_STATE, state)
                putExtra(EXTRA_SHOW_OVERLAY, showOverlay)
                putExtra(EXTRA_MODE, mode)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: Throwable) {
            }
        }

        fun startStandby(context: Context, showOverlay: Boolean? = null) {
            keepAliveStandby = true
            val overlay = showOverlay ?: standbyOverlayEnabled
            standbyOverlayEnabled = overlay
            startOrUpdate(
                context = context,
                statusText = "Rose Ready • Quick AI",
                state = "idle",
                showOverlay = overlay,
                mode = "standby"
            )
        }

        fun stop(context: Context) {
            keepAliveStandby = false
            val intent = Intent(context, AgentForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            try {
                context.startService(intent)
            } catch (_: Throwable) {
            }
        }
    }

    private var overlayHud: OverlayHudController? = null
    private var routineMonitor: SmartRoutineMonitor? = null
    private var wakeWordEngine: HeyRoseWakeWordEngine? = null
    private var cpuWakeLock: PowerManager.WakeLock? = null
    private var currentMode: String = "standby"
    private val cronHandler = Handler(Looper.getMainLooper())
    private var usageTickCount = 0

    private val userPresentReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_USER_PRESENT -> PendingUnlockQueue.flushAndExecute(context)
                Intent.ACTION_SCREEN_OFF -> {
                    syncCpuWakeLock()
                    if (currentMode == "standby" && isRunning && wakeWordEnabled) {
                        cronHandler.postDelayed({
                            if (currentMode == "standby" && isRunning && wakeWordEnabled) {
                                syncCpuWakeLock()
                                wakeWordEngine?.ensureActiveOrRestart()
                            }
                        }, 750L)
                    } else if (currentMode == "live") {
                        cronHandler.postDelayed({
                            if (currentMode == "live") {
                                syncCpuWakeLock()
                                onScreenOffWhileLive?.invoke()
                            }
                        }, 750L)
                    }
                }
                Intent.ACTION_SCREEN_ON -> {
                    syncCpuWakeLock()
                    if (currentMode == "standby" && isRunning && wakeWordEnabled) {
                        cronHandler.postDelayed({
                            if (currentMode == "standby" && isRunning && wakeWordEnabled) {
                                wakeWordEngine?.ensureActiveOrRestart()
                            }
                        }, 300L)
                    }
                }
            }
        }
    }

    private val cronTicker = object : Runnable {
        override fun run() {
            if (isRunning) {
                try {
                    ReminderReceiver.processDueJobs(applicationContext)
                } catch (_: Throwable) {
                }
                usageTickCount++
                if (usageTickCount >= 15) {
                    usageTickCount = 0
                    try {
                        routineMonitor?.checkUsageLimits()
                    } catch (_: Throwable) {
                    }
                }
                cronHandler.postDelayed(this, 2000L)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        createNotificationChannel()
        overlayHud = OverlayHudController(
            context = this,
            onStopRequested = {
                onStopSignal?.invoke()
                if (keepAliveStandby) {
                    startStandby(applicationContext)
                } else {
                    stopSelfClean()
                }
            },
            onQuickPrompt = { prompt ->
                onQuickPromptSignal?.invoke(prompt)
            }
        )
        try {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_USER_PRESENT)
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
            }
            registerReceiver(userPresentReceiver, filter)
        } catch (_: Throwable) {
        }
        routineMonitor = SmartRoutineMonitor(applicationContext).also { it.start() }
        val wp = getSharedPreferences(PREFS_WAKE, Context.MODE_PRIVATE)
        wakeWordEnabled = wp.getBoolean(KEY_WAKE_ENABLED, false)
        wakeWordThreshold = wp.getFloat(KEY_WAKE_THRESHOLD, 0.40f)
        wakeWordEngine = HeyRoseWakeWordEngine(applicationContext) { score ->
            handleWakeWordTriggered(score)
        }
        cronHandler.postDelayed(cronTicker, 2000L)
    }

    private fun handleWakeWordTriggered(score: Float) {
        val wasScreenOn = ScreenWakeHelper.isScreenOn(applicationContext)
        wakeWordEngine?.stop()
        WakeSoundHelper.playWakeChimeAsync(applicationContext)
        ScreenWakeHelper.wakeScreen(applicationContext, 20000L)
        currentMode = "live"
        liveScreenKeepOn = true
        syncScreenKeepLock(applicationContext)
        syncCpuWakeLock()
        try {
            val notif = buildNotification("Rose • Listening...", "live")
            startForegroundTyped(notif, "live")
            isRunning = true
            cronHandler.post {
                try {
                    if (standbyOverlayEnabled) {
                        overlayHud?.show("Rose • Waking up...", "listening")
                        overlayHud?.update("Rose • Listening...", "listening")
                    }
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }

        val cb = onWakeWordDetected
        val locked = ScreenWakeHelper.isDeviceLocked(applicationContext)
        if (cb != null && !locked && wasScreenOn) {
            cb.invoke(score)
            return
        }
        val wakeIntent = Intent(applicationContext, MainActivity::class.java).apply {
            action = MainActivity.ACTION_ASSIST_WAKE
            putExtra(MainActivity.EXTRA_ASSIST_WAKE, true)
            putExtra(MainActivity.EXTRA_SKIP_CHIME, true)
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
            )
        }
        try {
            startActivity(wakeIntent)
        } catch (_: Throwable) {
            cb?.invoke(score)
        }
    }

    private fun syncWakeWordState() {
        cronHandler.post {
            val eng = wakeWordEngine ?: return@post
            eng.threshold = wakeWordThreshold
            if (currentMode == "live" || !wakeWordEnabled) {
                eng.stop()
            } else if (isRunning) {
                startForegroundTyped(buildNotification("Rose Ready • Say 'Hey Rose'", "standby"), "standby")
                eng.start()
            }
            syncCpuWakeLock()
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                keepAliveStandby = false
                onStopSignal?.invoke()
                stopSelfClean()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_PANEL -> {
                currentMode = "standby"
                val notification = buildNotification("Rose Ready • Quick AI", "standby")
                if (!isRunning) {
                    startForegroundTyped(notification, "standby")
                    isRunning = true
                }
                overlayHud?.openQuickPanel()
                return START_STICKY
            }
            ACTION_START, ACTION_UPDATE, ACTION_STANDBY, null -> {
                val statusText = intent?.getStringExtra(EXTRA_STATUS_TEXT) ?: "Rose Agent Active"
                val state = intent?.getStringExtra(EXTRA_STATE) ?: "listening"
                val showOverlay = intent?.getBooleanExtra(EXTRA_SHOW_OVERLAY, true) ?: true
                val mode = intent?.getStringExtra(EXTRA_MODE) ?: "live"
                currentMode = mode

                val notification = buildNotification(statusText, mode)
                if (!isRunning || mode == "live") {
                    startForegroundTyped(notification, mode)
                    isRunning = true
                } else {
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.notify(NOTIFICATION_ID, notification)
                }

                if (mode == "live") {
                    wakeWordEngine?.stop()
                    liveScreenKeepOn = true
                    syncScreenKeepLock(applicationContext)
                    syncCpuWakeLock()
                } else {
                    liveScreenKeepOn = false
                    syncScreenKeepLock(applicationContext)
                    syncWakeWordState()
                    syncCpuWakeLock()
                }

                if (showOverlay) {
                    overlayHud?.show(statusText, state)
                    overlayHud?.update(statusText, state)
                } else {
                    overlayHud?.hide()
                }
            }
        }
        return START_STICKY
    }

    private fun startForegroundTyped(notification: Notification, mode: String) {
        val hasMicPerm = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        val hasCamPerm = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.CAMERA
        ) == PackageManager.PERMISSION_GRANTED
        val needsMic = ((mode == "live") || wakeWordEnabled) && hasMicPerm

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            var fgsType = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            if (mode == "live") {
                fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                if (hasMicPerm) {
                    fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                }
                if (cameraActive && hasCamPerm) {
                    fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                }
            } else if (needsMic) {
                fgsType = fgsType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            try {
                startForeground(NOTIFICATION_ID, notification, fgsType)
            } catch (_: SecurityException) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val fgsType = if (needsMic) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            } else {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            }
            try {
                startForeground(NOTIFICATION_ID, notification, fgsType)
            } catch (_: SecurityException) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun syncCpuWakeLock() {
        val shouldHold = isRunning && (currentMode == "live" || wakeWordEnabled)
        if (shouldHold) {
            acquireCpuWakeLock()
        } else {
            releaseCpuWakeLock()
        }
    }

    private fun acquireCpuWakeLock() {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            if (cpuWakeLock == null) {
                cpuWakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "gema:AgentCpuWakeLock").apply {
                    setReferenceCounted(false)
                }
            }
            if (cpuWakeLock?.isHeld != true) {
                cpuWakeLock?.acquire(12 * 60 * 60 * 1000L) // keep CPU awake for live or Always-On wake word
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseCpuWakeLock() {
        try {
            if (cpuWakeLock?.isHeld == true) {
                cpuWakeLock?.release()
            }
        } catch (_: Throwable) {
        }
        cpuWakeLock = null
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        if (keepAliveStandby || currentMode == "live") {
            ReminderReceiver.scheduleNextAlarm(applicationContext)
            startStandby(applicationContext)
        }
    }

    private fun stopSelfClean() {
        isRunning = false
        wakeWordEngine?.stop()
        releaseCpuWakeLock()
        liveScreenKeepOn = false
        externalScreenKeepOn = false
        syncScreenKeepLock(applicationContext)
        overlayHud?.hide()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (activeInstance === this) {
            activeInstance = null
        }
        isRunning = false
        wakeWordEngine?.release()
        wakeWordEngine = null
        releaseCpuWakeLock()
        setScreenKeepOn(applicationContext, false)
        cronHandler.removeCallbacks(cronTicker)
        routineMonitor?.stop()
        routineMonitor = null
        try {
            unregisterReceiver(userPresentReceiver)
        } catch (_: Throwable) {
        }
        overlayHud?.hide()
        overlayHud = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Rose Live Voice Agent",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps Rose voice-to-voice device control active in background"
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(statusText: String, mode: String): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, AgentForegroundService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(if (mode == "live") "Rose Live Agent" else "Rose Background Engine")
            .setContentText(statusText)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setContentIntent(openPending)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop", stopPending)

        return builder.build()
    }
}
